import Foundation

/// Shared stateless parsing utilities reused across per-brand `AgentAdapter` implementations.
enum AgentParsingHelpers {
    static func promptId(in event: [String: Any]) -> String? {
        extractPromptText(from: event, keys: ["turn_id", "turnId", "prompt_id", "promptId"])
    }

    static func shortText(_ text: String, limit: Int) -> String {
        let collapsed = text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard collapsed.count > limit else { return collapsed }
        return String(collapsed.prefix(max(1, limit - 1))) + "…"
    }

    static func extractPromptText(from event: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let s = event[key] as? String {
                let cleaned = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty { return cleaned }
            }
        }
        return nil
    }

    static func extractMeaningfulSummaryLine(_ markdown: String) -> String? {
        var inCodeBlock = false
        for rawLine in markdown.split(whereSeparator: { $0.isNewline }) {
            let rawTrimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if rawTrimmed.hasPrefix("```") {
                inCodeBlock.toggle()
                continue
            }
            if inCodeBlock { continue }
            let trimmed = rawTrimmed
                .replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "`", with: "")
            guard !trimmed.isEmpty,
                  !trimmed.hasPrefix("|"),
                  !trimmed.hasPrefix("---") else {
                continue
            }
            let stripped = trimmed
                .drop(while: { $0 == "#" || $0 == "-" || $0 == "*" || $0 == ">" || $0 == " " })
            let candidate = String(stripped).trimmingCharacters(in: .whitespacesAndNewlines)
            if candidate.count >= 4 {
                return shortText(candidate, limit: 76)
            }
        }
        return nil
    }

    static func extractCompletionSummary(from event: [String: Any], keys: [String] = ["lastAssistantMessage", "last_assistant_message", "summary"]) -> String? {
        for key in keys {
            if let raw = event[key] as? String,
               let line = extractMeaningfulSummaryLine(raw) {
                return line
            }
        }
        return nil
    }

    static func detectInteractiveToolAttention(
        toolName: String,
        input: [String: Any],
        event: [String: Any] = [:]
    ) -> (action: String, detail: String?, kind: AttentionKind)? {
        let lower = toolName.lowercased()
        let isQuestionTool = lower == "askquestion"
            || lower == "askuserquestion"
            || lower == "ask_user_question"
            || lower == "ask_question"
            || lower == "request_user_input"
            || lower == "requestuserinput"
        let isConfirmationTool = lower == "switchmode"
            || lower == "switch_mode"
            || lower == "exitplanmode"
            || lower == "exit_plan_mode"
            || lower == "enterplanmode"
            || lower == "enter_plan_mode"
            || lower == "notify_user"

        guard isQuestionTool || isConfirmationTool else {
            return nil
        }

        let kind: AttentionKind = isQuestionTool ? .question : .confirmation
        let action = shortText(toolName, limit: 24)

        if let title = input["title"] as? String, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return (action, shortText(title, limit: 56), kind)
        }
        if let questions = input["questions"] as? [[String: Any]], let first = questions.first {
            let prompt = (first["prompt"] as? String)
                ?? (first["question"] as? String)
                ?? (first["header"] as? String)
            if let prompt, !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return (action, shortText(prompt, limit: 56), kind)
            }
        }
        if let explanation = input["explanation"] as? String, !explanation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return (action, shortText(explanation, limit: 56), kind)
        }
        if let targetMode = input["target_mode_id"] as? String, !targetMode.isEmpty {
            return (action, targetMode, kind)
        }
        let (_, fallbackDetail) = extractRawToolInfo(name: toolName, input: input, event: event)
        return (action, fallbackDetail, kind)
    }

    static func extractRawToolInfo(
        name: String,
        input: [String: Any],
        event: [String: Any] = [:]
    ) -> (String, String?) {
        let action = shortText(name, limit: 22)

        let pathKeys = [
            "path", "file_path", "target_file", "target_notebook",
            "target_directory", "directory", "dir", "file",
            "TargetFile", "AbsolutePath", "DirectoryPath", "SearchPath", "Path", "FilePath"
        ]
        let commandKeys = ["command", "CommandLine", "cmd", "script"]
        for cmdKey in commandKeys {
            if let cmd = input[cmdKey] as? String {
                let cleanCmd = cmd.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanCmd.isEmpty {
                    if let desc = (input["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !desc.isEmpty, cleanCmd.count > 44 {
                        return (action, shortText(desc, limit: 64))
                    }
                    return (action, shortText(cleanCmd, limit: 64))
                }
            }
        }

        for key in pathKeys {
            if let val = input[key] as? String {
                let cleaned = val.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    let filename = URL(fileURLWithPath: cleaned).lastPathComponent
                    if !filename.isEmpty {
                        let patternVal = (input["pattern"] as? String) ?? (input["Query"] as? String)
                        if let pattern = patternVal?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !pattern.isEmpty {
                            return (action, shortText("\(pattern) · \(filename)", limit: 64))
                        }
                        return (action, shortText(filename, limit: 64))
                    }
                }
            }
        }

        if let resolved = (event["resolvedPath"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !resolved.isEmpty {
            let filename = URL(fileURLWithPath: resolved).lastPathComponent
            if !filename.isEmpty {
                if let pattern = (input["pattern"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !pattern.isEmpty {
                    return (action, shortText("\(pattern) · \(filename)", limit: 64))
                }
                return (action, shortText(filename, limit: 64))
            }
        }

        let secondaryKeys = [
            "pattern", "glob_pattern", "glob", "query", "Query", "url", "Url",
            "description", "Description", "prompt", "objective", "title", "Message",
            "subagent_type", "skill", "server", "toolName", "tool_name"
        ]
        for key in secondaryKeys {
            if let val = input[key] as? String {
                let cleaned = val.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    return (action, shortText(cleaned, limit: 64))
                }
            }
        }
        return (action, nil)
    }

    static func extractTranscriptToolDetail(name: String, input: [String: Any]) -> String? {
        if let desc = input["description"] as? String {
            let cleaned = desc.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { return shortText(cleaned, limit: 64) }
        }
        for key in ["command", "file_path", "path", "target_file", "pattern", "glob_pattern", "query", "url", "prompt"] {
            if let val = input[key] as? String {
                let cleaned = val.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    if key == "file_path" || key == "path" || key == "target_file" {
                        return shortText(URL(fileURLWithPath: cleaned).lastPathComponent, limit: 64)
                    }
                    return shortText(cleaned, limit: 64)
                }
            }
        }
        return nil
    }

    static func extractTextFromToolResult(_ result: [String: Any]) -> String? {
        for key in ["error", "error_message", "message", "stderr", "output_for_prompt", "text"] {
            if let s = result[key] as? String {
                let cleaned = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty { return cleaned }
            }
        }
        if let content = result["content"] as? [[String: Any]] {
            for block in content {
                if let txt = block["text"] as? String {
                    let cleaned = txt.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleaned.isEmpty { return cleaned }
                }
            }
        }
        return nil
    }

    static func normalizeToolFinished(
        id: String?,
        name: String,
        input: [String: Any],
        event: [String: Any]
    ) -> NormalizedHookEvent {
        let (action, detail) = extractRawToolInfo(name: name, input: input, event: event)

        var failedExit: Int?
        var resultError: String?
        if let topErr = (event["error"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !topErr.isEmpty {
            resultError = shortText(topErr, limit: 72)
        }
        if let result = (event["toolResult"] as? [String: Any])
            ?? (event["tool_response"] as? [String: Any])
            ?? (event["result"] as? [String: Any]) {
            if let code = (result["exit_code"] as? Int) ?? (result["exitCode"] as? Int), code != 0 {
                failedExit = code
            }
            if resultError == nil,
               ((result["is_error"] as? Bool) == true || (result["isError"] as? Bool) == true),
               let errText = extractTextFromToolResult(result) {
                resultError = shortText(errText, limit: 72)
            }
        }
        if let code = failedExit {
            let failDetail = detail.map { "\($0) (exit \(code))" } ?? "exit \(code)"
            return .toolFinished(id: id, action: action, detail: shortText(failDetail, limit: 72), failed: true)
        }
        if let resultError {
            let failDetail: String
            if let detail, !detail.isEmpty, detail != resultError {
                failDetail = shortText("\(detail) · \(resultError)", limit: 72)
            } else {
                failDetail = resultError
            }
            return .toolFinished(id: id, action: action, detail: failDetail, failed: true)
        }
        return .toolFinished(id: id, action: action, detail: detail, failed: false)
    }

    static func normalizeToolFailure(
        id: String?,
        name: String,
        input: [String: Any],
        event: [String: Any]
    ) -> NormalizedHookEvent {
        let (action, inputDetail) = extractRawToolInfo(name: name, input: input, event: event)
        let err = ((event["error"] as? String) ?? (event["error_message"] as? String)).map { shortText($0, limit: 64) }
        let isInterrupt = (event["is_interrupt"] as? Bool) ?? (event["isInterrupt"] as? Bool) ?? false
        let lowerErr = (err ?? "").lowercased()
        let lowerTool = name.lowercased()
        let isDeclinedInteractive = isInterrupt
            || lowerErr.contains("declined")
            || lowerErr.contains("rejected")
            || lowerErr.contains("cancelled")
            || lowerErr.contains("canceled")
            || lowerErr.contains("interrupted")
            || lowerErr.contains("user doesn't want")
            || lowerErr.contains("denied by user")
        let isUserAbortError = isInterrupt
            || lowerErr.contains("user doesn't want")
            || lowerErr.contains("denied by user")
            || lowerTool.contains("ask")
            || lowerTool.contains("question")
            || lowerTool.contains("mode")
            || lowerTool.contains("plan")
        if isDeclinedInteractive && isUserAbortError {
            return .turnCancelled(message: err ?? "Cancelled by user", promptId: promptId(in: event))
        }
        let failDetail: String?
        if let err, let inputDetail, !err.isEmpty, err != inputDetail {
            failDetail = shortText("\(inputDetail) · \(err)", limit: 72)
        } else {
            failDetail = err ?? inputDetail
        }
        return .toolFinished(id: id, action: action, detail: failDetail, failed: true)
    }

    static func normalizeNotification(event: [String: Any]) -> NormalizedHookEvent {
        let notifType = ((event["notification_type"] as? String)
            ?? (event["notificationType"] as? String)
            ?? (event["type"] as? String)
            ?? "").lowercased()
        let title = (event["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = (event["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        if notifType == "permission_prompt" || notifType.contains("permission") || notifType.contains("approval") {
            let action = (title?.isEmpty == false) ? shortText(title!, limit: 28) : "Permission"
            let detail = (message?.isEmpty == false) ? shortText(message!, limit: 64) : nil
            return .attentionRequested(entryId: nil, action: action, detail: detail, kind: .permission, prompt: nil)
        }
        if notifType == "elicitation_dialog" || notifType.contains("question") || notifType.contains("elicitation") || notifType.contains("input") {
            let action = (title?.isEmpty == false) ? shortText(title!, limit: 28) : "Question"
            let detail = (message?.isEmpty == false) ? shortText(message!, limit: 64) : nil
            return .attentionRequested(entryId: nil, action: action, detail: detail, kind: .question, prompt: nil)
        }
        if notifType == "idle_prompt" {
            return .turnFinished(summary: extractCompletionSummary(from: event), promptId: promptId(in: event))
        }
        return .ignore
    }

    static func formatFailureMessage(from event: [String: Any]) -> String? {
        if let details = ((event["errorDetails"] as? String) ?? (event["error_details"] as? String))?.trimmingCharacters(in: .whitespacesAndNewlines),
           !details.isEmpty {
            return shortText(details, limit: 72)
        }
        if let summary = extractCompletionSummary(from: event) {
            return summary
        }
        let code = ((event["error"] as? String)
            ?? (event["reason"] as? String)
            ?? (event["terminationReason"] as? String)
            ?? (event["termination_reason"] as? String))?.trimmingCharacters(in: .whitespacesAndNewlines)
        switch code?.lowercased() {
        case "rate_limit":
            return "Rate limit reached"
        case "authentication_failed":
            return "Authentication failed"
        case "invalid_request":
            return "Invalid API request"
        case "server_error":
            return "API server error"
        case "max_output_tokens", "max_token_budget_exceeded":
            return "Max output tokens reached"
        case "unknown", "error":
            return "Turn failed"
        default:
            if let code, !code.isEmpty {
                return shortText(code.replacingOccurrences(of: "_", with: " "), limit: 72)
            }
            return nil
        }
    }

    static func formatCancellationMessage(from event: [String: Any]) -> String? {
        if let details = ((event["reasonDetails"] as? String) ?? (event["reason_details"] as? String))?.trimmingCharacters(in: .whitespacesAndNewlines),
           !details.isEmpty {
            return shortText(details, limit: 72)
        }
        let reason = ((event["reason"] as? String)
            ?? (event["terminationReason"] as? String)
            ?? (event["termination_reason"] as? String))?.lowercased()
        switch reason {
        case "user_interrupt", "user_canceled", "user_cancelled":
            return "Cancelled by user"
        case "permission_rejected":
            return "Permission declined"
        case "permission_cancelled":
            return "Prompt dismissed"
        case "max_turns", "max_invocations", "max_forced_invocations":
            return "Reached turn limit"
        case "no_progress":
            return "Stopped (no progress)"
        case "hook_blocked", "hook_stopped", "terminal_custom_hook":
            return "Stopped by hook"
        case "shutdown", "channel_closed":
            return "Session ended"
        default:
            return reason.map { shortText($0.replacingOccurrences(of: "_", with: " "), limit: 64) }
        }
    }

    /// Loads cached HookBridge session state for a known `(brand, sessionId)` pair.
    static func loadHookSessionState(
        brand: BrandKind,
        sessionId: String,
        in stateDir: URL = HookBridgeProcessor.defaultStateDir
    ) -> HookBridgeSessionState? {
        HookBridgeProcessor.cachedState(for: "\(brand.rawValue)-\(sessionId)", in: stateDir)
    }

    /// A controlling TTY is stronger evidence than a recently updated file in
    /// the same directory. Older hooks and detached processes may have no TTY.
    static func findMatchingHookSessionState(
        brand: BrandKind,
        context: AgentProcessObservationContext
    ) -> (sessionId: String, state: HookBridgeSessionState)? {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: context.stateDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        let prefix = "\(brand.rawValue)-"
        let cutoff = context.startTime.addingTimeInterval(-15)
        let candidates = urls
            .filter { $0.pathExtension == "json" && $0.lastPathComponent.hasPrefix(prefix) }
            .compactMap { url -> (URL, Date)? in
                let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return mtime >= cutoff ? (url, mtime) : nil
            }
            .sorted { $0.1 == $1.1 ? $0.0.path < $1.0.path : $0.1 > $1.1 }

        var fallback: (String, HookBridgeSessionState)?
        for (url, _) in candidates {
            guard let data = try? Data(contentsOf: url),
                  let state = try? JSONDecoder().decode(HookBridgeSessionState.self, from: data) else {
                continue
            }
            guard !state.workflowId.isEmpty, !context.claimedWorkflowIds.contains(state.workflowId),
                  state.hostApp == nil else { continue }
            let stem = url.deletingPathExtension().lastPathComponent
            let sessionId = state.nativeSessionId ?? String(stem.dropFirst(prefix.count))
            if let tty = context.terminalTTY, let owner = state.terminalTTY {
                if tty == owner { return (sessionId, state) }
                continue
            }
            if let cwd = context.cwd, let root = state.workspaceRoot, !root.isEmpty, root != cwd { continue }
            if context.terminalTTY == nil { return (sessionId, state) }
            if fallback == nil { fallback = (sessionId, state) }
        }
        return fallback
    }
}
