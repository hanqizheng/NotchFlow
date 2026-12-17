import Foundation

public struct ClaudeAdapter: AgentAdapter {
    public let brand: BrandKind = .claude

    public init() {}

    internal struct SessionMeta: Decodable {
        let pid: pid_t
        let sessionId: String
        let cwd: String?
        let startedAt: Double?
        let name: String?
        let kind: String?
        let spare: Bool?
        let unwatched: Bool?
        let jobId: String?
        let parkedJobId: String?
        let status: String?
        let statusUpdatedAt: Double?
        let updatedAt: Double?

        var isBackgroundWorker: Bool {
            kind?.lowercased() == "bg" || spare == true || unwatched == true
        }
    }

    internal static func isBackgroundSessionJSON(_ data: Data) -> Bool {
        guard let meta = try? JSONDecoder().decode(SessionMeta.self, from: data) else {
            return false
        }
        return meta.isBackgroundWorker
    }

    public func normalizeHook(event: [String: Any], context: HookBridgeContext) -> HookNormalizationResult {
        // Grok Build loads Claude's ~/.claude/settings.json hooks via harness compatibility.
        // Skip the Claude-tagged hook when invoked inside a Grok session so only the Grok brand card fires.
        let env = context.environment
        let isGrokRuntime = env["GROK_SESSION_ID"] != nil
            || env["GROK_HOME"] != nil
            || event["workspaceRoot"] != nil
            || event["hookEventName"] != nil
        if isGrokRuntime {
            return .ignored()
        }

        if let sub = (event["agent_type"] as? String) ?? (event["subagent_type"] as? String), !sub.isEmpty {
            return .ignored()
        }

        let rawSessionId = (event["session_id"] as? String) ?? (event["sessionId"] as? String) ?? "default"
        let sessionId: String
        switch Self.resolveSessionRouting(sessionId: rawSessionId, homeDir: context.homeDir) {
        case .skip:
            return .ignored()
        case .routeTo(let targetSessionId):
            sessionId = targetSessionId
        case .keep:
            sessionId = rawSessionId
        }

        let rawEvent = ((event["hook_event_name"] as? String) ?? "").lowercased()
        let promptId = (event["prompt_id"] as? String) ?? (event["promptId"] as? String)
        let cwd = event["cwd"] as? String
        let prompt = AgentParsingHelpers.extractPromptText(from: event, keys: ["prompt", "user_prompt"])

        let normalized: NormalizedHookEvent
        switch rawEvent {
        case "sessionstart", "session_start":
            normalized = .sessionStarted(prompt: prompt)

        case "userpromptsubmit", "user_prompt_submit":
            normalized = .turnStarted(prompt: prompt, promptId: promptId, onlyIfNotStarted: false)

        case "pretooluse", "pre_tool_use":
            let id = event["tool_use_id"] as? String
            let name = (event["tool_name"] as? String) ?? "tool"
            let input = (event["tool_input"] as? [String: Any]) ?? [:]
            if let attention = AgentParsingHelpers.detectInteractiveToolAttention(toolName: name, input: input, event: event) {
                normalized = .attentionRequested(
                    entryId: id,
                    action: attention.action,
                    detail: attention.detail,
                    kind: attention.kind,
                    prompt: prompt
                )
            } else {
                let (action, detail) = AgentParsingHelpers.extractRawToolInfo(name: name, input: input, event: event)
                normalized = .toolStarted(id: id, action: action, detail: detail, prompt: prompt)
            }

        case "permissionrequest", "permission_request":
            let id = event["tool_use_id"] as? String
            let name = (event["tool_name"] as? String) ?? "Permission"
            let input = (event["tool_input"] as? [String: Any]) ?? [:]
            let (rawAction, rawDetail) = AgentParsingHelpers.extractRawToolInfo(name: name, input: input, event: event)
            let msg = (event["message"] as? String).map { AgentParsingHelpers.shortText($0, limit: 64) }
            normalized = .attentionRequested(
                entryId: id,
                action: rawAction,
                detail: rawDetail ?? msg,
                kind: .permission,
                prompt: prompt
            )

        case "notification":
            normalized = AgentParsingHelpers.normalizeNotification(event: event)

        case "posttooluse", "post_tool_use":
            let id = event["tool_use_id"] as? String
            let name = (event["tool_name"] as? String) ?? "tool"
            let input = (event["tool_input"] as? [String: Any]) ?? [:]
            normalized = AgentParsingHelpers.normalizeToolFinished(id: id, name: name, input: input, event: event)

        case "posttoolusefailure", "post_tool_use_failure":
            let id = event["tool_use_id"] as? String
            let name = (event["tool_name"] as? String) ?? "tool"
            let input = (event["tool_input"] as? [String: Any]) ?? [:]
            normalized = AgentParsingHelpers.normalizeToolFailure(id: id, name: name, input: input, event: event)

        case "stop":
            normalized = .turnFinished(
                summary: AgentParsingHelpers.extractCompletionSummary(from: event),
                promptId: promptId
            )

        case "stopfailure", "stop_failure":
            normalized = .turnFailed(
                message: AgentParsingHelpers.formatFailureMessage(from: event),
                promptId: promptId
            )

        case "stopcancelled", "stop_cancelled", "interrupt":
            normalized = .turnCancelled(
                message: AgentParsingHelpers.formatCancellationMessage(from: event) ?? "Cancelled by user",
                promptId: promptId
            )

        default:
            normalized = .ignore
        }

        return HookNormalizationResult(sessionId: sessionId, workspaceRoot: cwd, event: normalized)
    }

    public func resolveNativeSessionTitle(sessionId: String, homeDir: URL) -> String? {
        let sessionsDir = homeDir.appendingPathComponent(".claude/sessions")
        guard let files = try? FileManager.default.contentsOfDirectory(at: sessionsDir, includingPropertiesForKeys: nil) else {
            return nil
        }
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let meta = try? JSONDecoder().decode(SessionMeta.self, from: data),
                  meta.sessionId == sessionId,
                  let name = meta.name?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty else {
                continue
            }
            return name
        }
        return nil
    }

    public func knownSessionPids(homeDir: URL) -> Set<pid_t> {
        Set(Self.loadSessionsByPid(homeDir: homeDir).keys)
    }

    public func isBackgroundWorker(pid: pid_t, homeDir: URL) -> Bool {
        Self.loadSessionsByPid(homeDir: homeDir)[pid]?.isBackgroundWorker ?? false
    }

    public func observeTab(context: AgentProcessObservationContext) -> AgentTabObservation {
        var obs = AgentTabObservation()
        let sessionsByPid = Self.loadSessionsByPid(homeDir: context.homeDir)
        guard let session = sessionsByPid[context.pid] else {
            return obs
        }

        obs.workflowId = "claude-\(String(session.sessionId.prefix(16)))"
        if let name = session.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            obs.title = name
        }

        // Mirror parked background job onto its interactive parent tab
        let effectiveSession: SessionMeta
        if let parked = session.parkedJobId,
           !parked.isEmpty,
           let linkedBg = sessionsByPid.values.first(where: { $0.jobId == parked }) {
            effectiveSession = linkedBg
        } else {
            effectiveSession = session
        }

        let claudeStatus = effectiveSession.status?.lowercased()
        let claudeStatusDate: Date? = (effectiveSession.statusUpdatedAt ?? effectiveSession.updatedAt).map {
            Date(timeIntervalSince1970: $0 > 10_000_000_000 ? $0 / 1000.0 : $0)
        }
        var hostIdleAt: Date?
        if claudeStatus == "idle" || claudeStatus == "shell" {
            let idleDate = claudeStatusDate ?? context.now
            hostIdleAt = idleDate
            obs.liveSignal = .idle(since: idleDate)
        }

        let hookState = AgentParsingHelpers.loadHookSessionState(
            brand: .claude,
            sessionId: effectiveSession.sessionId,
            in: context.stateDir
        ) ?? AgentParsingHelpers.loadHookSessionState(
            brand: .claude,
            sessionId: session.sessionId,
            in: context.stateDir
        )

        if let hookState {
            obs.applyHookState(hookState, now: context.now)
            if obs.isActivelyExecuting,
               let idleAt = hostIdleAt,
               let startedAt = obs.startedAt,
               idleAt >= startedAt {
                obs.isActivelyExecuting = false
                obs.finishedAt = idleAt
            }
        }

        if let cwd = effectiveSession.cwd ?? context.cwd,
           let transcript = Self.loadTranscriptTail(
               cwd: cwd,
               sessionId: effectiveSession.sessionId,
               homeDir: context.homeDir
           ) {
            if obs.activities.isEmpty && !transcript.activities.isEmpty {
                obs.activities = transcript.activities
            }
            if !obs.isActivelyExecuting, let summary = transcript.summary, !summary.isEmpty {
                if obs.statusMessage == nil {
                    obs.statusMessage = summary
                }
                obs.summary = summary
                obs.detail = nil
            } else if obs.summary == nil, let lastAct = transcript.activities.last {
                obs.summary = lastAct.label
                obs.detail = lastAct.detail
            }
        }
        return obs
    }

    public func matchesProcessComm(_ commLower: String) -> Bool {
        commLower.contains("claude") || commLower == "node" || Self.looksLikeSemverComm(commLower)
    }

    /// Claude Code native binary sometimes exposes its version (e.g. `2.1.351`) as `p_comm`.
    private static func looksLikeSemverComm(_ comm: String) -> Bool {
        guard let first = comm.first, first.isNumber else { return false }
        let parts = comm.split(separator: ".")
        return parts.count >= 2 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
    }

    public func watchFingerprint(homeDir: URL) -> [String] {
        let dir = homeDir.appendingPathComponent(".claude/sessions")
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return urls
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { url in
                let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
                return "\(url.lastPathComponent):\(Int(mtime * 10))"
            }
    }

    // MARK: - Private Claude Helpers

    private enum SessionRouting {
        case keep
        case skip
        case routeTo(String)
    }

    private static func resolveSessionRouting(sessionId: String, homeDir: URL) -> SessionRouting {
        let sessionsDir = homeDir.appendingPathComponent(".claude/sessions")
        guard let files = try? FileManager.default.contentsOfDirectory(at: sessionsDir, includingPropertiesForKeys: nil) else {
            return .keep
        }
        var sessions: [SessionMeta] = []
        var target: SessionMeta?
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let meta = try? JSONDecoder().decode(SessionMeta.self, from: data) else {
                continue
            }
            sessions.append(meta)
            if meta.sessionId == sessionId {
                target = meta
            }
        }
        guard let target, target.isBackgroundWorker else {
            return .keep
        }
        if target.spare != true, target.unwatched != true, let jobId = target.jobId, !jobId.isEmpty {
            if let parent = sessions.first(where: { $0.parkedJobId == jobId }), !parent.sessionId.isEmpty {
                return .routeTo(parent.sessionId)
            }
        }
        return .skip
    }

    private static func loadSessionsByPid(homeDir: URL) -> [pid_t: SessionMeta] {
        let dir = homeDir.appendingPathComponent(".claude/sessions")
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return [:]
        }
        var map: [pid_t: SessionMeta] = [:]
        for file in files where file.pathExtension == "json" {
            if let data = try? Data(contentsOf: file),
               let meta = try? JSONDecoder().decode(SessionMeta.self, from: data) {
                map[meta.pid] = meta
            }
        }
        return map
    }

    private static func loadTranscriptTail(
        cwd: String,
        sessionId: String,
        homeDir: URL
    ) -> (summary: String?, activities: [ActivityEntry])? {
        let projectSlug = cwd.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "_", with: "-")
        let url = homeDir.appendingPathComponent(".claude/projects/\(projectSlug)/\(sessionId).jsonl")
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }

        let fileSize = (try? handle.seekToEnd()) ?? 0
        guard fileSize > 0 else { return nil }
        let readBytes: UInt64 = min(fileSize, 64 * 1024)
        let offset = fileSize - readBytes
        try? handle.seek(toOffset: offset)
        guard let data = try? handle.read(upToCount: Int(readBytes)),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }

        var lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        if offset > 0 && !lines.isEmpty {
            lines.removeFirst()
        }

        var summary: String?
        var activities: [ActivityEntry] = []
        var seenToolIds: Set<String> = []
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        for line in lines {
            guard let lineData = line.data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any],
                  let type = obj["type"] as? String else {
                continue
            }

            let ts: Date = (obj["timestamp"] as? String).flatMap { iso.date(from: $0) } ?? Date()

            if type == "call-started", let name = obj["name"] as? String {
                let input = (obj["input"] as? [String: Any]) ?? [:]
                let detail = AgentParsingHelpers.extractTranscriptToolDetail(name: name, input: input)
                let id = (obj["toolUseId"] as? String) ?? "tr-\(activities.count)"
                if seenToolIds.insert(id).inserted {
                    activities.append(ActivityEntry(
                        id: id,
                        label: AgentParsingHelpers.shortText(name, limit: 22),
                        detail: detail,
                        status: .succeeded,
                        timestamp: ts
                    ))
                }
            } else if type == "assistant",
                      let message = obj["message"] as? [String: Any],
                      let content = message["content"] as? [[String: Any]] {
                for block in content {
                    guard let bType = block["type"] as? String else { continue }
                    if bType == "tool_use", let name = block["name"] as? String {
                        let input = (block["input"] as? [String: Any]) ?? [:]
                        let detail = AgentParsingHelpers.extractTranscriptToolDetail(name: name, input: input)
                        let id = (block["id"] as? String) ?? "tr-\(activities.count)"
                        if seenToolIds.insert(id).inserted {
                            activities.append(ActivityEntry(
                                id: id,
                                label: AgentParsingHelpers.shortText(name, limit: 22),
                                detail: detail,
                                status: .succeeded,
                                timestamp: ts
                            ))
                        }
                    } else if bType == "text", let rawText = block["text"] as? String {
                        if let firstLine = AgentParsingHelpers.extractMeaningfulSummaryLine(rawText), !firstLine.isEmpty {
                            summary = firstLine
                        }
                    }
                }
            } else if type == "user",
                      let message = obj["message"] as? [String: Any],
                      let content = message["content"] as? [[String: Any]] {
                for block in content where (block["type"] as? String) == "tool_result" {
                    if (block["is_error"] as? Bool) == true,
                       let toolId = block["tool_use_id"] as? String,
                       let idx = activities.firstIndex(where: { $0.id == toolId }) {
                        activities[idx].status = .failed
                    }
                }
            } else if type == "system",
                      (obj["subtype"] as? String) == "away_summary",
                      let raw = obj["content"] as? String {
                let cleaned = AgentParsingHelpers.shortText(raw, limit: 76)
                if !cleaned.isEmpty {
                    summary = cleaned
                }
            }
        }

        if activities.count > 6 {
            activities = Array(activities.suffix(6))
        }
        guard summary != nil || !activities.isEmpty else { return nil }
        return (summary, activities)
    }
}
