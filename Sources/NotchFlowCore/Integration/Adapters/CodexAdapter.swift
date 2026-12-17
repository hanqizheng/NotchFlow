import Foundation

public struct CodexAdapter: AgentAdapter {
    public let brand: BrandKind = .codex

    public init() {}

    public func normalizeHook(event: [String: Any], context: HookBridgeContext) -> HookNormalizationResult {
        if let sub = (event["agent_type"] as? String) ?? (event["subagent_type"] as? String), !sub.isEmpty {
            return .ignored()
        }

        let rawEvent = ((event["hook_event_name"] as? String) ?? "").lowercased()
        let sessionId = (event["thread_id"] as? String)
            ?? (event["session_id"] as? String)
            ?? "default"
        let turnId = (event["turn_id"] as? String) ?? (event["turnId"] as? String)
        let cwd = event["cwd"] as? String
        let prompt = AgentParsingHelpers.extractPromptText(from: event, keys: ["prompt", "user_prompt"])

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
