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

        let rawEvent = ((event["hook_event_name"] as? String) ?? "").lowercased()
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

        let promptId = (event["prompt_id"] as? String) ?? (event["promptId"] as? String)
        let cwd = event["cwd"] as? String
        let prompt = AgentParsingHelpers.extractPromptText(from: event, keys: ["prompt", "user_prompt"])

        // Explicit SubagentStart / SubagentStop lifecycle events
        if rawEvent == "subagentstart" || rawEvent == "subagent_start" {
            let subType = ((event["agent_type"] as? String) ?? (event["subagent_type"] as? String) ?? "subagent")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let subId = ((event["agent_id"] as? String) ?? (event["subagent_id"] as? String) ?? subType)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let rawLabel = (event["description"] as? String)
                ?? (event["name"] as? String)
                ?? (event["task"] as? String)
                ?? subType
            let label = AgentParsingHelpers.shortText(rawLabel, limit: 40)
            return HookNormalizationResult(
                sessionId: sessionId,
                workspaceRoot: cwd,
                event: .subagentStarted(id: subId, agentType: subType, label: label, prompt: prompt)
            )
        }
        if rawEvent == "subagentstop" || rawEvent == "subagent_stop" || rawEvent == "subagentend" || rawEvent == "subagent_end" {
            let subType = ((event["agent_type"] as? String) ?? (event["subagent_type"] as? String))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let subId = ((event["agent_id"] as? String) ?? (event["subagent_id"] as? String) ?? subType ?? "subagent")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let summary = AgentParsingHelpers.extractCompletionSummary(from: event)
            return HookNormalizationResult(
                sessionId: sessionId,
                workspaceRoot: cwd,
                event: .subagentFinished(id: subId, agentType: subType, summary: summary, status: .succeeded)
            )
        }

        // Subagent-scoped tool/turn events carry agent_type / subagent_type.
        // Never allow subagent Stop/turn events to overwrite main session state;
        // translate subagent tool calls into `.subagentActivity` on the parent session.
        if let subTypeRaw = (event["agent_type"] as? String) ?? (event["subagent_type"] as? String),
           !subTypeRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let subType = subTypeRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            let subId = ((event["agent_id"] as? String) ?? (event["subagent_id"] as? String) ?? subType)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            switch rawEvent {
            case "pretooluse", "pre_tool_use":
                let name = (event["tool_name"] as? String) ?? "tool"
                let input = (event["tool_input"] as? [String: Any]) ?? [:]
                let (action, detail) = AgentParsingHelpers.extractRawToolInfo(name: name, input: input, event: event)
                return HookNormalizationResult(
                    sessionId: sessionId,
                    workspaceRoot: cwd,
                    event: .subagentActivity(id: subId, agentType: subType, label: nil, action: action, detail: detail, status: .running)
                )
            case "posttooluse", "post_tool_use":
                let name = (event["tool_name"] as? String) ?? "tool"
                let input = (event["tool_input"] as? [String: Any]) ?? [:]
                let (action, detail) = AgentParsingHelpers.extractRawToolInfo(name: name, input: input, event: event)
                return HookNormalizationResult(
                    sessionId: sessionId,
                    workspaceRoot: cwd,
                    event: .subagentActivity(id: subId, agentType: subType, label: nil, action: action, detail: detail, status: .running)
                )
            default:
                return .ignored()
            }
        }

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

        if let cwd = effectiveSession.cwd ?? context.cwd {
            if let transcript = Self.loadTranscriptTail(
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

            let diskSubagents = Self.loadSubagents(
                cwd: cwd,
                sessionId: effectiveSession.sessionId,
                homeDir: context.homeDir,
                sessionIsIdle: hostIdleAt != nil,
                now: context.now
            )
            if !diskSubagents.isEmpty {
                obs.subagents = Self.mergeSubagents(hookSubagents: obs.subagents, diskSubagents: diskSubagents)
                if obs.subagents.contains(where: { !$0.status.isTerminal }) && hostIdleAt == nil {
                    obs.isActivelyExecuting = true
                    obs.finishedAt = nil
                }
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
        var entries: [String] = []
        let fm = FileManager.default
        for url in urls where url.pathExtension == "json" {
            let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
            entries.append("\(url.lastPathComponent):\(Int(mtime * 10))")
            // Also stat the subagents directory of busy sessions (single stat, zero file reads).
            if let data = try? Data(contentsOf: url),
               let meta = try? JSONDecoder().decode(SessionMeta.self, from: data),
               !meta.isBackgroundWorker,
               meta.status?.lowercased() == "busy",
               let cwd = meta.cwd {
                let slug = cwd.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: "_", with: "-")
                let subDir = homeDir.appendingPathComponent(".claude/projects/\(slug)/\(meta.sessionId)/subagents")
                if let subFiles = try? fm.contentsOfDirectory(
                    at: subDir,
                    includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
                    options: [.skipsHiddenFiles]
                ) {
                    for f in subFiles where f.lastPathComponent.hasSuffix(".meta.json") || f.pathExtension == "jsonl" {
                        let rv = try? f.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                        let sm = rv?.contentModificationDate?.timeIntervalSince1970 ?? 0
                        let sz = rv?.fileSize ?? 0
                        entries.append("sub:\(f.lastPathComponent):\(Int(sm * 2)):\(sz)")
                    }
                }
            }
        }
        return entries.sorted()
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

    private struct SubagentMetaFile: Decodable {
        let agentType: String?
        let description: String?
        let name: String?
        let finished: Bool?
    }

    /// Reads `<sessionId>/subagents/agent-*.meta.json` and active JSONL tails to surface live Claude Code subagents.
    internal static func loadSubagents(
        cwd: String,
        sessionId: String,
        homeDir: URL,
        sessionIsIdle: Bool,
        now: Date
    ) -> [SubagentState] {
        let projectSlug = cwd.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "_", with: "-")
        let subDir = homeDir.appendingPathComponent(".claude/projects/\(projectSlug)/\(sessionId)/subagents")
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: subDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let metaFiles = files.filter { $0.lastPathComponent.hasSuffix(".meta.json") }
        guard !metaFiles.isEmpty else { return [] }

        var results: [SubagentState] = []
        for metaURL in metaFiles {
            guard let data = try? Data(contentsOf: metaURL),
                  let meta = try? JSONDecoder().decode(SubagentMetaFile.self, from: data) else {
                continue
            }
            let baseName = metaURL.lastPathComponent.replacingOccurrences(of: ".meta.json", with: "")
            let subId = baseName.hasPrefix("agent-") ? String(baseName.dropFirst("agent-".count)) : baseName
            let jsonlURL = subDir.appendingPathComponent("\(baseName).jsonl")
            let vals = try? (fm.fileExists(atPath: jsonlURL.path) ? jsonlURL : metaURL)
                .resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
            let mtime = vals?.contentModificationDate ?? now
            let ctime = vals?.creationDate ?? mtime

            let isExplicitlyFinished = meta.finished == true
            // Treat stale subagent files without an explicit `finished` flag as completed when the main session is idle
            // or the transcript hasn't written for > 30 minutes.
            let isFinished = isExplicitlyFinished
                || (sessionIsIdle && now.timeIntervalSince(mtime) > 15)
                || now.timeIntervalSince(mtime) > 1800

            // Skip ancient finished subagents (> 20 minutes old) to avoid resurrecting historical turns.
            if isFinished && now.timeIntervalSince(mtime) > 1200 {
                continue
            }

            let agentType = (meta.agentType?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? meta.agentType!.trimmingCharacters(in: .whitespacesAndNewlines)
                : "subagent"
            let rawLabel = [meta.description, meta.name, agentType]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first(where: { !$0.isEmpty }) ?? agentType
            let label = AgentParsingHelpers.shortText(rawLabel, limit: 38)

            let tail = Self.loadSubagentLastTool(jsonlURL: jsonlURL)
            let status: StepStatus = isFinished ? .succeeded : .running
            results.append(SubagentState(
                id: subId,
                agentType: agentType,
                label: label,
                status: status,
                currentAction: tail?.action,
                currentDetail: tail?.detail,
                startedAt: ctime,
                updatedAt: mtime,
                finishedAt: isFinished ? mtime : nil
            ))
        }

        // Running subagents first, then most recently updated
        results.sort { lhs, rhs in
            if lhs.status.isTerminal != rhs.status.isTerminal {
                return !lhs.status.isTerminal
            }
            return lhs.updatedAt > rhs.updatedAt
        }
        return Array(results.prefix(WorkflowState.maxSubagents))
    }

    private static func loadSubagentLastTool(jsonlURL: URL) -> (action: String?, detail: String?)? {
        guard let handle = try? FileHandle(forReadingFrom: jsonlURL) else { return nil }
        defer { try? handle.close() }
        let fileSize = (try? handle.seekToEnd()) ?? 0
        guard fileSize > 0 else { return nil }
        let readBytes: UInt64 = min(fileSize, 16 * 1024)
        let offset = fileSize - readBytes
        try? handle.seek(toOffset: offset)
        guard let data = try? handle.read(upToCount: Int(readBytes)),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        if offset > 0 && !lines.isEmpty { lines.removeFirst() }

        for line in lines.reversed() {
            guard let lineData = line.data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any],
                  let type = obj["type"] as? String else {
                continue
            }
            if type == "assistant",
               let message = obj["message"] as? [String: Any],
               let content = message["content"] as? [[String: Any]] {
                for block in content.reversed() {
                    if (block["type"] as? String) == "tool_use",
                       let name = block["name"] as? String {
                        let input = (block["input"] as? [String: Any]) ?? [:]
                        let detail = AgentParsingHelpers.extractTranscriptToolDetail(name: name, input: input)
                        return (AgentParsingHelpers.shortText(name, limit: 22), detail)
                    }
                }
            } else if type == "call-started", let name = obj["name"] as? String {
                let input = (obj["input"] as? [String: Any]) ?? [:]
                let detail = AgentParsingHelpers.extractTranscriptToolDetail(name: name, input: input)
                return (AgentParsingHelpers.shortText(name, limit: 22), detail)
            }
        }
        return nil
    }

    private static func mergeSubagents(
        hookSubagents: [SubagentState],
        diskSubagents: [SubagentState]
    ) -> [SubagentState] {
        var merged = hookSubagents
        for disk in diskSubagents {
            if let idx = merged.firstIndex(where: { $0.id == disk.id }) {
                if disk.updatedAt >= merged[idx].updatedAt || (disk.status.isTerminal && !merged[idx].status.isTerminal) {
                    merged[idx].status = disk.status
                    if !disk.label.isEmpty { merged[idx].label = disk.label }
                    if let act = disk.currentAction, !act.isEmpty { merged[idx].currentAction = act }
                    if let det = disk.currentDetail { merged[idx].currentDetail = det }
                    merged[idx].updatedAt = max(merged[idx].updatedAt, disk.updatedAt)
                    merged[idx].finishedAt = disk.finishedAt ?? merged[idx].finishedAt
                }
            } else {
                merged.append(disk)
            }
        }
        merged.sort { lhs, rhs in
            if lhs.status.isTerminal != rhs.status.isTerminal {
                return !lhs.status.isTerminal
            }
            return lhs.updatedAt > rhs.updatedAt
        }
        return Array(merged.prefix(WorkflowState.maxSubagents))
    }
}

extension ClaudeAdapter: NativeHookInstallable {
    public var integrationTarget: IntegrationTarget { .claude }

    public func hookConfigPath(in homeDir: URL) -> String {
        homeDir.appendingPathComponent(".claude/settings.json").path
    }

    public func checkIntegration(context: IntegrationInstallContext) -> IntegrationStatusItem {
        let fm = FileManager.default
        let dir = context.homeDir.appendingPathComponent(".claude").path
        let exe = IntegrationManager.findExecutable(names: ["claude", "claude-code"], homeDir: context.homeDir)
        let detectedPath = exe ?? (fm.fileExists(atPath: dir) ? dir : nil)
        let path = hookConfigPath(in: context.homeDir)

        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hooks = root["hooks"] as? [String: Any] else {
            return IntegrationStatusItem(
                target: .claude,
                detected: detectedPath != nil,
                installed: false,
                detail: "Not installed",
                detectedPath: detectedPath
            )
        }
        let serialized = (try? JSONSerialization.data(withJSONObject: hooks))
            .flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let hasPermissionHook = hooks["PermissionRequest"] != nil
            && hooks["Notification"] != nil
            && hooks["StopFailure"] != nil
            && hooks["SubagentStart"] != nil
            && hooks["SubagentStop"] != nil
        let installed = serialized.contains("hook-bridge claude") && hasPermissionHook
        return IntegrationStatusItem(
            target: .claude,
            detected: detectedPath != nil,
            installed: installed,
            detail: installed ? "~/.claude/settings.json" : "Not installed",
            detectedPath: detectedPath
        )
    }

    public func installIntegration(context: IntegrationInstallContext) throws -> String {
        let path = hookConfigPath(in: context.homeDir)
        try IntegrationManager.mergeCommandHooks(
            filePath: path,
            events: [
                "UserPromptSubmit",
                "PreToolUse",
                "PostToolUse",
                "PostToolUseFailure",
                "PermissionRequest",
                "Notification",
                "SubagentStart",
                "SubagentStop",
                "Stop",
                "StopFailure"
            ],
            commandString: "\(context.hookCommandPath) hook-bridge claude",
            matchToken: "hook-bridge claude"
        )
        return "Claude Code: merged hooks into ~/.claude/settings.json"
    }

    public func uninstallIntegration(context: IntegrationInstallContext) throws -> String {
        let path = hookConfigPath(in: context.homeDir)
        let removed = try IntegrationManager.removeCommandHooks(
            filePath: path,
            matchToken: "hook-bridge claude",
            deleteFileWhenEmpty: false
        )
        return removed
            ? "Claude Code: removed hooks from ~/.claude/settings.json"
            : "Claude Code: hook not found"
    }
}
