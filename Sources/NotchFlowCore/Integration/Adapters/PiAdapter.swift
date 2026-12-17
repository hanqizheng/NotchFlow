import Foundation

public struct PiAdapter: AgentAdapter {
    public let brand: BrandKind = .pi

    public init() {}

    public func normalizeHook(event: [String: Any], context: HookBridgeContext) -> HookNormalizationResult {
        let rawEvent = ((event["hook_event_name"] as? String) ?? "").lowercased()
        let sessionId = (event["session_id"] as? String) ?? "default"
        let cwd = event["cwd"] as? String

        let normalized: NormalizedHookEvent
        switch rawEvent {
        case "userpromptsubmit", "user_prompt_submit":
            let prompt = AgentParsingHelpers.extractPromptText(from: event, keys: ["prompt"])
            normalized = .turnStarted(prompt: prompt, promptId: nil, onlyIfNotStarted: false)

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
                    prompt: nil
                )
            } else {
                let (action, detail) = AgentParsingHelpers.extractRawToolInfo(name: name, input: input, event: event)
                normalized = .toolStarted(id: id, action: action, detail: detail, prompt: nil)
            }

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

        case "uipromptstart", "ui_prompt_start":
            let rawKind = ((event["kind"] as? String) ?? "custom").lowercased()
            let (action, kind) = Self.uiPromptMeta(rawKind: rawKind)
            let title = (event["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = (title?.isEmpty == false) ? AgentParsingHelpers.shortText(title!, limit: 64) : nil
            normalized = .attentionRequested(entryId: nil, action: action, detail: detail, kind: kind, prompt: nil)

        case "uipromptend", "ui_prompt_end":
            let isIdle = (event["is_idle"] as? Bool) ?? (event["isIdle"] as? Bool) ?? false
            let rawKind = ((event["kind"] as? String) ?? "custom").lowercased()
            let (action, _) = Self.uiPromptMeta(rawKind: rawKind)
            let title = (event["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = (title?.isEmpty == false) ? AgentParsingHelpers.shortText(title!, limit: 64) : nil
            normalized = .attentionResolved(entryId: nil, action: action, detail: detail, isIdle: isIdle)

        case "stop":
            let summary = AgentParsingHelpers.extractCompletionSummary(from: event)
            normalized = .turnFinished(summary: summary, promptId: nil)

        case "stopfailure", "stop_failure":
            normalized = .turnFailed(message: AgentParsingHelpers.formatFailureMessage(from: event), promptId: nil)

        case "stopcancelled", "stop_cancelled", "interrupt":
            normalized = .turnCancelled(
                message: AgentParsingHelpers.formatCancellationMessage(from: event) ?? "Cancelled by user",
                promptId: nil
            )

        default:
            normalized = .ignore
        }

        return HookNormalizationResult(sessionId: sessionId, workspaceRoot: cwd, event: normalized)
    }

    public func observeTab(context: AgentProcessObservationContext) -> AgentTabObservation {
        var obs = AgentTabObservation(workflowId: "pi-pi-\(context.pid)")
        if let hookState = AgentParsingHelpers.loadHookSessionState(
            brand: .pi,
            sessionId: "pi-\(context.pid)",
            in: context.stateDir
        ) {
            obs.applyHookState(hookState, now: context.now)
        }

        if let cwd = context.cwd,
           let transcript = Self.loadTranscriptTail(
               cwd: cwd,
               processStartTime: context.startTime,
               homeDir: context.homeDir
           ) {
            if obs.title == nil, let prompt = transcript.title, !prompt.isEmpty {
                obs.title = prompt
            }
            if obs.activities.isEmpty && !transcript.activities.isEmpty {
                obs.activities = transcript.activities
            }
            if !obs.isActivelyExecuting, obs.statusMessage == nil, let summary = transcript.summary, !summary.isEmpty {
                obs.statusMessage = summary
                obs.summary = summary
                obs.detail = nil
            } else if obs.summary == nil, let lastAct = transcript.activities.last {
                obs.summary = lastAct.label
                obs.detail = lastAct.detail
            }
        }
        return obs
    }

    private static func uiPromptMeta(rawKind: String) -> (action: String, kind: AttentionKind) {
        switch rawKind {
        case "confirm": return ("Confirm", .permission)
        case "select": return ("Select", .question)
        case "input", "editor": return ("Input", .question)
        default: return ("Prompt", .confirmation)
        }
    }

    private static func loadTranscriptTail(
        cwd: String,
        processStartTime: Date,
        homeDir: URL
    ) -> (title: String?, summary: String?, activities: [ActivityEntry])? {
        let stripped = cwd.hasPrefix("/") ? String(cwd.dropFirst()) : cwd
        let slug = stripped
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let dir = homeDir.appendingPathComponent(".pi/agent/sessions/--\(slug)--")
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        let cutoff = processStartTime.addingTimeInterval(-10)
        let latest = urls
            .filter { $0.pathExtension == "jsonl" }
            .compactMap { url -> (URL, Date)? in
                let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return mtime >= cutoff ? (url, mtime) : nil
            }
            .max(by: { $0.1 < $1.1 })?.0
        guard let url = latest,
              let handle = try? FileHandle(forReadingFrom: url) else {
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
        return parseTranscriptText(text, dropLeadingPartialLine: offset > 0)
    }

    internal static func parseTranscriptText(
        _ text: String,
        dropLeadingPartialLine: Bool = false
    ) -> (title: String?, summary: String?, activities: [ActivityEntry])? {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        if dropLeadingPartialLine && !lines.isEmpty {
            lines.removeFirst()
        }

        var title: String?
        var summary: String?
        var activities: [ActivityEntry] = []
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        for line in lines {
            guard let lineData = line.data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any],
                  (obj["type"] as? String) == "message",
                  let message = obj["message"] as? [String: Any],
                  let role = message["role"] as? String else {
                continue
            }

            let ts: Date = (obj["timestamp"] as? String).flatMap { iso.date(from: $0) } ?? Date()

            if role == "user", title == nil, let content = message["content"] as? [[String: Any]] {
                for block in content where (block["type"] as? String) == "text" {
                    if let raw = block["text"] as? String {
                        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !cleaned.isEmpty {
                            title = AgentParsingHelpers.shortText(cleaned, limit: 36)
                            break
                        }
                    }
                }
            } else if role == "assistant", let content = message["content"] as? [[String: Any]] {
                for block in content {
                    guard let bType = block["type"] as? String else { continue }
                    if bType == "toolCall", let name = block["name"] as? String {
                        let args = (block["arguments"] as? [String: Any]) ?? [:]
                        let detail = AgentParsingHelpers.extractTranscriptToolDetail(name: name, input: args)
                        let id = (block["id"] as? String) ?? "pi-tr-\(activities.count)"
                        activities.append(ActivityEntry(
                            id: id,
                            label: AgentParsingHelpers.shortText(name, limit: 22),
                            detail: detail,
                            status: .succeeded,
                            timestamp: ts
                        ))
                    } else if bType == "text", let rawText = block["text"] as? String {
                        if let firstLine = AgentParsingHelpers.extractMeaningfulSummaryLine(rawText), !firstLine.isEmpty {
                            summary = firstLine
                        }
                    }
                }
            } else if role == "toolResult",
                      (message["isError"] as? Bool) == true,
                      let toolCallId = message["toolCallId"] as? String,
                      let idx = activities.firstIndex(where: { $0.id == toolCallId }) {
                activities[idx].status = .failed
            }
        }

        if activities.count > 6 {
            activities = Array(activities.suffix(6))
        }
        guard title != nil || summary != nil || !activities.isEmpty else { return nil }
        return (title, summary, activities)
    }
}
