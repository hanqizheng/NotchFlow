import Foundation

public struct CodexAdapter: AgentAdapter {
    public let brand: BrandKind = .codex

    public init() {}

    public func normalizeHook(event: [String: Any], context: HookBridgeContext) -> HookNormalizationResult {
        let rawEvent = ((event["hook_event_name"] as? String) ?? "").lowercased()
        let sessionId = (event["thread_id"] as? String)
            ?? (event["session_id"] as? String)
            ?? "default"
        let turnId = (event["turn_id"] as? String) ?? (event["turnId"] as? String)
        let cwd = event["cwd"] as? String
        let prompt = AgentParsingHelpers.extractPromptText(from: event, keys: ["prompt", "user_prompt"])

        if rawEvent == "subagentstart" || rawEvent == "subagent_start" {
            let subType = ((event["agent_type"] as? String) ?? (event["subagent_type"] as? String) ?? "subagent")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let subId = ((event["agent_id"] as? String) ?? (event["subagent_id"] as? String) ?? subType)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let rawLabel = (event["description"] as? String) ?? (event["task"] as? String) ?? subType
            return HookNormalizationResult(
                sessionId: sessionId,
                workspaceRoot: cwd,
                event: .subagentStarted(id: subId, agentType: subType, label: AgentParsingHelpers.shortText(rawLabel, limit: 40), prompt: prompt)
            )
        }
        if rawEvent == "subagentstop" || rawEvent == "subagent_stop" || rawEvent == "subagentend" || rawEvent == "subagent_end" {
            let subType = ((event["agent_type"] as? String) ?? (event["subagent_type"] as? String))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let subId = ((event["agent_id"] as? String) ?? (event["subagent_id"] as? String) ?? subType ?? "subagent")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return HookNormalizationResult(
                sessionId: sessionId,
                workspaceRoot: cwd,
                event: .subagentFinished(id: subId, agentType: subType, summary: AgentParsingHelpers.extractCompletionSummary(from: event), status: .succeeded)
            )
        }
        if let subTypeRaw = (event["agent_type"] as? String) ?? (event["subagent_type"] as? String),
           !subTypeRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let subType = subTypeRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            let subId = ((event["agent_id"] as? String) ?? (event["subagent_id"] as? String) ?? subType)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            switch rawEvent {
            case "pretooluse", "pre_tool_use", "posttooluse", "post_tool_use":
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
            normalized = .turnStarted(prompt: prompt, promptId: turnId, onlyIfNotStarted: false)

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
            let stopReason = (event["reason"] as? String)?.lowercased()
            if stopReason == "channel_closed" || stopReason == "shutdown" {
                normalized = .turnCancelled(
                    message: AgentParsingHelpers.formatCancellationMessage(from: event),
                    promptId: turnId
                )
            } else {
                normalized = .turnFinished(
                    summary: AgentParsingHelpers.extractCompletionSummary(from: event),
                    promptId: turnId
                )
            }

        case "stopfailure", "stop_failure":
            normalized = .turnFailed(
                message: AgentParsingHelpers.formatFailureMessage(from: event),
                promptId: turnId
            )

        case "interrupt", "stopcancelled", "stop_cancelled":
            normalized = .turnCancelled(
                message: AgentParsingHelpers.formatCancellationMessage(from: event) ?? "Cancelled by user",
                promptId: turnId
            )

        case "sessionend", "session_end":
            normalized = .turnCancelled(
                message: AgentParsingHelpers.formatCancellationMessage(from: event) ?? "Session ended",
                promptId: nil
            )

        default:
            normalized = .ignore
        }

        return HookNormalizationResult(sessionId: sessionId, workspaceRoot: cwd, event: normalized)
    }

    public func observeTab(context: AgentProcessObservationContext) -> AgentTabObservation {
        var obs = AgentTabObservation()
        if let match = AgentParsingHelpers.findMatchingHookSessionState(
            brand: .codex,
            cwd: context.cwd,
            processStartTime: context.startTime,
            in: context.stateDir
        ) {
            obs.workflowId = match.state.workflowId
            obs.applyHookState(match.state, now: context.now)
        }
        return obs
    }
}

extension CodexAdapter: NativeHookInstallable {
    public var integrationTarget: IntegrationTarget { .codex }

    public func hookConfigPath(in homeDir: URL) -> String {
        homeDir.appendingPathComponent(".codex/hooks.json").path
    }

    public func checkIntegration(context: IntegrationInstallContext) -> IntegrationStatusItem {
        let fm = FileManager.default
        let dir = context.homeDir.appendingPathComponent(".codex").path
        let exe = IntegrationManager.findExecutable(
            names: ["codex", "codex-cli"],
            extraPaths: [
                "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
            ],
            homeDir: context.homeDir
        )
        let detectedPath = exe ?? (fm.fileExists(atPath: dir) ? dir : nil)
        let path = hookConfigPath(in: context.homeDir)

        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hooks = root["hooks"] as? [String: Any] else {
            return IntegrationStatusItem(
                target: .codex,
                detected: detectedPath != nil,
                installed: false,
                detail: "Not installed",
                detectedPath: detectedPath
            )
        }
        let serialized = (try? JSONSerialization.data(withJSONObject: hooks))
            .flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let installed = serialized.contains("hook-bridge codex")
            && hooks["UserPromptSubmit"] != nil
            && hooks["PreToolUse"] != nil
            && hooks["PermissionRequest"] != nil
            && hooks["Stop"] != nil
            && hooks["Interrupt"] != nil
        return IntegrationStatusItem(
            target: .codex,
            detected: detectedPath != nil,
            installed: installed,
            detail: installed ? "~/.codex/hooks.json" : "Not installed",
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
                "PermissionRequest",
                "Stop",
                "Interrupt",
                "SessionEnd"
            ],
            commandString: "\(context.hookCommandPath) hook-bridge codex",
            matchToken: "hook-bridge codex"
        )
        return "Codex CLI: merged hooks into ~/.codex/hooks.json"
    }

    public func uninstallIntegration(context: IntegrationInstallContext) throws -> String {
        let path = hookConfigPath(in: context.homeDir)
        let removed = try IntegrationManager.removeCommandHooks(
            filePath: path,
            matchToken: "hook-bridge codex",
            deleteFileWhenEmpty: true
        )
        return removed
            ? "Codex CLI: removed hooks from ~/.codex/hooks.json"
            : "Codex CLI: hook not found"
    }
}
