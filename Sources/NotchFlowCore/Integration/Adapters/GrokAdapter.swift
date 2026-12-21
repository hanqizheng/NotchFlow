import Foundation

public struct GrokAdapter: AgentAdapter {
    public let brand: BrandKind = .grok

    public init() {}

    private struct ActiveSession: Decodable {
        let session_id: String
        let pid: pid_t
        let cwd: String?
        let opened_at: String?
    }

    private struct SessionMeta: Decodable {
        let title: String?
    }

    public func normalizeHook(event: [String: Any], context: HookBridgeContext) -> HookNormalizationResult {
        let rawEvent = ((event["hookEventName"] as? String) ?? (event["hook_event_name"] as? String) ?? "").lowercased()
        let sessionId = (event["parentConversationId"] as? String)
            ?? (event["parent_conversation_id"] as? String)
            ?? (event["sessionId"] as? String)
            ?? (event["session_id"] as? String)
            ?? context.environment["GROK_SESSION_ID"]
            ?? "default"
        let promptId = (event["promptId"] as? String) ?? (event["prompt_id"] as? String)
        let workspaceRoot = (event["workspaceRoot"] as? String) ?? (event["cwd"] as? String)
        let prompt = AgentParsingHelpers.extractPromptText(from: event, keys: ["prompt", "userPrompt"])

        // Explicit SubagentStart / SubagentStop lifecycle events
        if rawEvent == "subagentstart" || rawEvent == "subagent_start" {
            let subType = ((event["subagentType"] as? String) ?? (event["subagent_type"] as? String) ?? (event["agent_type"] as? String) ?? "subagent")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let subId = ((event["subagentId"] as? String) ?? (event["subagent_id"] as? String) ?? (event["agent_id"] as? String) ?? subType)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let rawLabel = (event["task"] as? String)
                ?? (event["description"] as? String)
                ?? (event["name"] as? String)
                ?? subType
            let label = AgentParsingHelpers.shortText(rawLabel, limit: 40)
            return HookNormalizationResult(
                sessionId: sessionId,
                workspaceRoot: workspaceRoot,
                event: .subagentStarted(id: subId, agentType: subType, label: label, prompt: prompt)
            )
        }
        if rawEvent == "subagentstop" || rawEvent == "subagent_stop" || rawEvent == "subagentend" || rawEvent == "subagent_end" {
            let subType = ((event["subagentType"] as? String) ?? (event["subagent_type"] as? String) ?? (event["agent_type"] as? String))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let subId = ((event["subagentId"] as? String) ?? (event["subagent_id"] as? String) ?? (event["agent_id"] as? String) ?? subType ?? "subagent")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let summary = AgentParsingHelpers.extractCompletionSummary(from: event)
            return HookNormalizationResult(
                sessionId: sessionId,
                workspaceRoot: workspaceRoot,
                event: .subagentFinished(id: subId, agentType: subType, summary: summary, status: .succeeded)
            )
        }

        // Subagent-scoped hooks carry `subagentType` — never overwrite parent session turn state,
        // only forward tool activity to the subagent row.
        if let subTypeRaw = (event["subagentType"] as? String) ?? (event["subagent_type"] as? String),
           !subTypeRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let subType = subTypeRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            let subId = ((event["subagentId"] as? String) ?? (event["subagent_id"] as? String) ?? (event["agent_id"] as? String) ?? subType)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            switch rawEvent {
            case "pretooluse", "pre_tool_use", "posttooluse", "post_tool_use":
                let name = (event["toolName"] as? String) ?? (event["tool_name"] as? String) ?? "tool"
                let input = (event["toolInput"] as? [String: Any]) ?? (event["tool_input"] as? [String: Any]) ?? [:]
                let (action, detail) = AgentParsingHelpers.extractRawToolInfo(name: name, input: input, event: event)
                return HookNormalizationResult(
                    sessionId: sessionId,
                    workspaceRoot: workspaceRoot,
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
            let id = (event["toolUseId"] as? String) ?? (event["tool_use_id"] as? String)
            let name = (event["toolName"] as? String) ?? (event["tool_name"] as? String) ?? "tool"
            let input = (event["toolInput"] as? [String: Any]) ?? (event["tool_input"] as? [String: Any]) ?? [:]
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

        case "posttooluse", "post_tool_use":
            let id = (event["toolUseId"] as? String) ?? (event["tool_use_id"] as? String)
            let name = (event["toolName"] as? String) ?? (event["tool_name"] as? String) ?? "tool"
            let input = (event["toolInput"] as? [String: Any]) ?? (event["tool_input"] as? [String: Any]) ?? [:]
            normalized = AgentParsingHelpers.normalizeToolFinished(id: id, name: name, input: input, event: event)

        case "posttoolusefailure", "post_tool_use_failure":
            let id = (event["toolUseId"] as? String) ?? (event["tool_use_id"] as? String)
            let name = (event["toolName"] as? String) ?? (event["tool_name"] as? String) ?? "tool"
            let input = (event["toolInput"] as? [String: Any]) ?? (event["tool_input"] as? [String: Any]) ?? [:]
            normalized = AgentParsingHelpers.normalizeToolFailure(id: id, name: name, input: input, event: event)

        case "notification":
            normalized = AgentParsingHelpers.normalizeNotification(event: event)

        case "permissiondenied", "permission_denied":
            let id = (event["toolUseId"] as? String) ?? (event["tool_use_id"] as? String)
            let name = (event["toolName"] as? String) ?? (event["tool_name"] as? String) ?? "Permission"
            let input = (event["toolInput"] as? [String: Any]) ?? (event["tool_input"] as? [String: Any]) ?? [:]
            let (rawAction, rawDetail) = AgentParsingHelpers.extractRawToolInfo(name: name, input: input, event: event)
            let reason = (event["reason"] as? String) ?? (event["message"] as? String)
            let detail = reason.map { AgentParsingHelpers.shortText($0, limit: 64) } ?? rawDetail
            normalized = .toolFinished(id: id, action: rawAction, detail: detail, failed: true)

        case "stop":
            let stopReason = (event["reason"] as? String)?.lowercased()
            if stopReason == "channel_closed" || stopReason == "shutdown" {
                normalized = .turnCancelled(
                    message: AgentParsingHelpers.formatCancellationMessage(from: event),
                    promptId: promptId
                )
            } else {
                normalized = .turnFinished(
                    summary: AgentParsingHelpers.extractCompletionSummary(from: event),
                    promptId: promptId
                )
            }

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

        return HookNormalizationResult(sessionId: sessionId, workspaceRoot: workspaceRoot, event: normalized)
    }

    public func resolveNativeSessionTitle(sessionId: String, homeDir: URL) -> String? {
        let metaURL = homeDir.appendingPathComponent(".grok/agent-host/sessions/\(sessionId)/meta.json")
        guard let data = try? Data(contentsOf: metaURL),
              let meta = try? JSONDecoder().decode(SessionMeta.self, from: data),
              let raw = meta.title?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }

    public func knownSessionPids(homeDir: URL) -> Set<pid_t> {
        Set(Self.loadSessionsByPid(homeDir: homeDir).keys)
    }

    public func observeTab(context: AgentProcessObservationContext) -> AgentTabObservation {
        var obs = AgentTabObservation()
        let sessionsByPid = Self.loadSessionsByPid(homeDir: context.homeDir)
        guard let session = sessionsByPid[context.pid] else {
            return obs
        }

        obs.workflowId = "grok-\(String(session.session_id.prefix(16)))"
        let meta = Self.loadTitleAndSummary(sessionId: session.session_id, homeDir: context.homeDir)
        obs.title = meta.title
        obs.summary = meta.summary

        if let hookState = AgentParsingHelpers.loadHookSessionState(
            brand: .grok,
            sessionId: session.session_id,
            in: context.stateDir
        ) {
            obs.applyHookState(hookState, now: context.now)
        }
        if !obs.isActivelyExecuting, let summary = meta.summary, !summary.isEmpty, obs.statusMessage == nil {
            obs.statusMessage = summary
            obs.summary = summary
        }
        return obs
    }

    private static func loadSessionsByPid(homeDir: URL) -> [pid_t: ActiveSession] {
        let url = homeDir.appendingPathComponent(".grok/active_sessions.json")
        guard let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([ActiveSession].self, from: data) else {
            return [:]
        }
        var map: [pid_t: ActiveSession] = [:]
        for item in list {
            if let existing = map[item.pid] {
                if (item.opened_at ?? "") >= (existing.opened_at ?? "") {
                    map[item.pid] = item
                }
            } else {
                map[item.pid] = item
            }
        }
        return map
    }

    private static func loadTitleAndSummary(sessionId: String, homeDir: URL) -> (title: String?, summary: String?) {
        let sessionDir = homeDir.appendingPathComponent(".grok/agent-host/sessions/\(sessionId)")
        var title: String?
        if let data = try? Data(contentsOf: sessionDir.appendingPathComponent("meta.json")),
           let meta = try? JSONDecoder().decode(SessionMeta.self, from: data),
           let raw = meta.title?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            title = raw
        }
        var summary: String?
        if let rawSummary = try? String(contentsOf: sessionDir.appendingPathComponent("grok-last-turn-summary"), encoding: .utf8) {
            let cleaned = rawSummary
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                summary = cleaned
            }
        }
        if summary == nil,
           let rawRecap = try? String(contentsOf: sessionDir.appendingPathComponent("grok-last-recap"), encoding: .utf8),
           let firstLine = AgentParsingHelpers.extractMeaningfulSummaryLine(rawRecap) {
            summary = firstLine
        }
        return (title, summary)
    }
}

extension GrokAdapter: NativeHookInstallable {
    public var integrationTarget: IntegrationTarget { .grok }

    public func hookConfigPath(in homeDir: URL) -> String {
        homeDir.appendingPathComponent(".grok/hooks/notchflow.json").path
    }

    public func checkIntegration(context: IntegrationInstallContext) -> IntegrationStatusItem {
        let fm = FileManager.default
        let dir = context.homeDir.appendingPathComponent(".grok").path
        let exe = IntegrationManager.findExecutable(names: ["grok", "grok-build"], homeDir: context.homeDir)
        let detectedPath = exe ?? (fm.fileExists(atPath: dir) ? dir : nil)
        let path = hookConfigPath(in: context.homeDir)
        let raw = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        let installed = fm.fileExists(atPath: path)
            && raw.contains("\"Notification\"")
            && raw.contains("\"SubagentStart\"")
        return IntegrationStatusItem(
            target: .grok,
            detected: detectedPath != nil,
            installed: installed,
            detail: installed ? "~/.grok/hooks/notchflow.json" : "Not installed",
            detectedPath: detectedPath
        )
    }

    public func installIntegration(context: IntegrationInstallContext) throws -> String {
        let fm = FileManager.default
        let path = hookConfigPath(in: context.homeDir)
        let hooksDir = URL(fileURLWithPath: path).deletingLastPathComponent()
        try fm.createDirectory(at: hooksDir, withIntermediateDirectories: true)

        let legacyPy = hooksDir.appendingPathComponent("notchflow-bridge.py").path
        if fm.fileExists(atPath: legacyPy) {
            try? fm.removeItem(atPath: legacyPy)
        }

        let events = [
            "UserPromptSubmit",
            "PreToolUse",
            "PostToolUse",
            "PostToolUseFailure",
            "Notification",
            "PermissionDenied",
            "SubagentStart",
            "SubagentStop",
            "Stop",
            "StopFailure",
            "StopCancelled"
        ]
        var hooksDict: [String: Any] = [:]
        for ev in events {
            hooksDict[ev] = [
                [
                    "hooks": [
                        [
                            "type": "command",
                            "command": context.hookCommandPath,
                            "args": ["hook-bridge", "grok"],
                            "timeout": 2
                        ]
                    ]
                ]
            ]
        }
        let payload: [String: Any] = ["hooks": hooksDict]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        return "Grok Build: installed ~/.grok/hooks/notchflow.json"
    }

    public func uninstallIntegration(context: IntegrationInstallContext) throws -> String {
        let fm = FileManager.default
        let path = hookConfigPath(in: context.homeDir)
        if fm.fileExists(atPath: path) {
            try fm.removeItem(atPath: path)
        }
        return "Grok Build: removed ~/.grok/hooks/notchflow.json"
    }
}
