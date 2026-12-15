import Foundation
import NotchFlowCore

enum HookBridge {
    private struct SessionState: Codable {
        var turn: Int
        var workflowId: String
        var started: Bool
        var stepSeq: Int
        var initialTitle: String?
        var lastPromptId: String?
        var lastTurnStartedAt: Double?
        var lastTurnFinishedAt: Double?
    }

    private static var stateDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/NotchFlow/agent-sessions")
    }

    static func handle(brand: BrandKind, socketPath: String) {
        let stdinData = FileHandle.standardInput.readDataToEndOfFile()
        guard !stdinData.isEmpty,
              let event = (try? JSONSerialization.jsonObject(with: stdinData)) as? [String: Any] else {
            return
        }

        // Grok Build loads Claude's ~/.claude/settings.json hooks via harness compatibility.
        // Skip the Claude-tagged hook when invoked inside a Grok session so only the Grok brand card fires.
        let env = ProcessInfo.processInfo.environment
        let isGrokRuntime = env["GROK_SESSION_ID"] != nil
            || env["GROK_HOME"] != nil
            || event["workspaceRoot"] != nil
            || event["hookEventName"] != nil
        if brand == .claude && isGrokRuntime {
            return
        }

        let rawEvent = ((event["hook_event_name"] as? String)
            ?? (event["hookEventName"] as? String)
            ?? "").lowercased()
        let sessionId = (event["sessionId"] as? String)
            ?? (event["session_id"] as? String)
            ?? env["GROK_SESSION_ID"]
            ?? "default"
        let promptId = (event["promptId"] as? String)
            ?? (event["prompt_id"] as? String)
        let subagentType = (event["subagentType"] as? String)
            ?? (event["subagent_type"] as? String)
        let isSubagentEvent = (subagentType?.isEmpty == false)

        let stateKey = "\(brand.rawValue)-\(sessionId)"
        var state = loadState(for: stateKey, brand: brand, sessionId: sessionId)

        let workspaceRoot = (event["workspaceRoot"] as? String)
            ?? (event["cwd"] as? String)
            ?? FileManager.default.currentDirectoryPath
        let homePath = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let normalizedRoot = URL(fileURLWithPath: workspaceRoot).standardizedFileURL.path
        let projectDirName: String? = (normalizedRoot == homePath) ? nil : URL(fileURLWithPath: normalizedRoot).lastPathComponent

        func push(_ req: IPCRequest) {
            _ = try? UnixSocketClient.sendOnce(req, socketPath: socketPath, awaitReply: true)
        }

        func ensureStarted(prompt: String? = nil) -> String {
            if state.started {
                return state.workflowId
            }
            let trimmedPrompt = prompt?.trimmingCharacters(in: .whitespacesAndNewlines)

            // Resolve the stable session task name:
            // 1. Native CLI session title (Grok meta.json title / Claude session name) if already generated
            // 2. Previously captured initial prompt title for this session (keeps tab recognizable across turns)
            // 3. First non-empty user prompt for a brand-new session
            // 4. Project directory name or brand name as last resort
            let nativeTitle = resolveNativeSessionTitle(brand: brand, sessionId: sessionId)
            if state.initialTitle == nil || state.initialTitle == brand.displayName {
                if let nativeTitle, !nativeTitle.isEmpty {
                    state.initialTitle = nativeTitle
                } else if let trimmedPrompt, !trimmedPrompt.isEmpty {
                    state.initialTitle = shortText(trimmedPrompt, limit: 36)
                }
            } else if let nativeTitle, !nativeTitle.isEmpty {
                // Upgrade from fallback directory/brand title once CLI auto-names the session
                if state.initialTitle == projectDirName {
                    state.initialTitle = nativeTitle
                }
            }

            let title = state.initialTitle
                ?? nativeTitle
                ?? (trimmedPrompt?.isEmpty == false ? shortText(trimmedPrompt!, limit: 36) : nil)
                ?? projectDirName
                ?? brand.displayName

            let currentActionText = (trimmedPrompt?.isEmpty == false)
                ? shortText(trimmedPrompt!, limit: 36)
                : title
            let def = WorkflowDefinition(
                id: state.workflowId,
                title: title,
                subtitle: (projectDirName != nil && projectDirName != title) ? projectDirName : nil,
                icon: "terminal.fill",
                brand: brand,
                mode: .activity,
                accentColor: brand.defaultAccentHex,
                autoDismissSeconds: nil,
                currentAction: currentActionText,
                currentDetail: (trimmedPrompt != nil && trimmedPrompt != currentActionText) ? shortText(trimmedPrompt!, limit: 64) : nil,
                steps: []
            )
            push(.start(workflow: def))
            state.started = true
            state.lastTurnStartedAt = Date().timeIntervalSince1970
            state.lastTurnFinishedAt = nil
            return state.workflowId
        }

        switch rawEvent {
        case "userpromptsubmit", "user_prompt_submit":
            guard !isSubagentEvent else { return }
            state.turn += 1
            // Reuse one stable workflowId per CLI session so multi-turn conversations update in place
            // instead of spawning a brand-new tab on every turn.
            state.workflowId = "\(brand.rawValue)-\(String(sessionId.prefix(16)))"
            state.started = false
            state.stepSeq = 0
            state.lastPromptId = promptId
            let prompt = (event["prompt"] as? String)
                ?? (event["userPrompt"] as? String)
                ?? (event["user_prompt"] as? String)
            _ = ensureStarted(prompt: prompt)
            saveState(state, for: stateKey)

        case "pretooluse", "pre_tool_use":
            let wid = ensureStarted()
            state.stepSeq += 1
            let toolUseId = (event["toolUseId"] as? String)
                ?? (event["tool_use_id"] as? String)
                ?? "tool-\(state.stepSeq)"
            let toolName = (event["toolName"] as? String)
                ?? (event["tool_name"] as? String)
                ?? "tool"
            let toolInput = (event["toolInput"] as? [String: Any])
                ?? (event["tool_input"] as? [String: Any])
                ?? [:]

            if let attention = detectInteractiveToolAttention(toolName: toolName, input: toolInput) {
                push(.activity(
                    workflowId: wid,
                    entryId: toolUseId,
                    action: attention.action,
                    detail: attention.detail,
                    status: .waitingForInput,
                    attentionKind: attention.kind
                ))
            } else {
                let (action, detail) = extractRawToolInfo(name: toolName, input: toolInput)
                push(.activity(
                    workflowId: wid,
                    entryId: toolUseId,
                    action: action,
                    detail: detail,
                    status: .running
                ))
            }
            saveState(state, for: stateKey)

        case "permissionrequest", "permission_request":
            let wid = ensureStarted()
            state.stepSeq += 1
            let toolUseId = (event["toolUseId"] as? String)
                ?? (event["tool_use_id"] as? String)
                ?? "perm-\(state.stepSeq)"
            let toolName = (event["toolName"] as? String)
                ?? (event["tool_name"] as? String)
                ?? "Permission"
            let toolInput = (event["toolInput"] as? [String: Any])
                ?? (event["tool_input"] as? [String: Any])
                ?? [:]
            let (rawAction, rawDetail) = extractRawToolInfo(name: toolName, input: toolInput)
            let msg = (event["message"] as? String).map { shortText($0, limit: 56) }
            push(.activity(
                workflowId: wid,
                entryId: toolUseId,
                action: rawAction,
                detail: rawDetail ?? msg,
                status: .waitingForInput,
                attentionKind: .permission
            ))
            saveState(state, for: stateKey)

        case "uipromptstart", "ui_prompt_start":
            let wid = ensureStarted()
            state.stepSeq += 1
            let rawKind = ((event["kind"] as? String) ?? "custom").lowercased()
            let attentionKind: AttentionKind
            switch rawKind {
            case "confirm":
                attentionKind = .permission
            case "select", "input", "editor":
                attentionKind = .question
            default:
                attentionKind = .confirmation
            }
            let title = (event["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let action: String
            switch rawKind {
            case "confirm": action = "Confirm"
            case "select": action = "Select"
            case "input", "editor": action = "Input"
            default: action = "Prompt"
            }
            push(.activity(
                workflowId: wid,
                entryId: "ui-prompt-\(state.stepSeq)",
                action: action,
                detail: (title?.isEmpty == false) ? shortText(title!, limit: 64) : nil,
                status: .waitingForInput,
                attentionKind: attentionKind
            ))
            saveState(state, for: stateKey)

        case "uipromptend", "ui_prompt_end":
            guard state.started else { return }
            let isIdle = (event["is_idle"] as? Bool) ?? (event["isIdle"] as? Bool) ?? false
            if isIdle {
                push(.finish(workflowId: state.workflowId, message: nil))
                state.started = false
                state.lastTurnFinishedAt = Date().timeIntervalSince1970
                saveState(state, for: stateKey)
            } else {
                let title = (event["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                push(.activity(
                    workflowId: state.workflowId,
                    entryId: "ui-prompt-\(state.stepSeq)",
                    action: "Prompt",
                    detail: (title?.isEmpty == false) ? shortText(title!, limit: 64) : nil,
                    status: .succeeded
                ))
            }

        case "notification":
            guard !isSubagentEvent else { return }
            let notifType = ((event["notification_type"] as? String)
                ?? (event["notificationType"] as? String)
                ?? (event["type"] as? String)
                ?? "").lowercased()
            let title = (event["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let message = (event["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

            if notifType == "permission_prompt" || notifType.contains("permission") || notifType.contains("approval") {
                let wid = ensureStarted()
                state.stepSeq += 1
                let action = (title?.isEmpty == false) ? shortText(title!, limit: 28) : "Permission"
                let detail = (message?.isEmpty == false) ? shortText(message!, limit: 64) : nil
                push(.activity(
                    workflowId: wid,
                    entryId: "notif-perm-\(state.stepSeq)",
                    action: action,
                    detail: detail,
                    status: .waitingForInput,
                    attentionKind: .permission
                ))
                saveState(state, for: stateKey)
            } else if notifType == "elicitation_dialog" || notifType.contains("question") || notifType.contains("elicitation") || notifType.contains("input") {
                let wid = ensureStarted()
                state.stepSeq += 1
                let action = (title?.isEmpty == false) ? shortText(title!, limit: 28) : "Question"
                let detail = (message?.isEmpty == false) ? shortText(message!, limit: 64) : nil
                push(.activity(
                    workflowId: wid,
                    entryId: "notif-ask-\(state.stepSeq)",
                    action: action,
                    detail: detail,
                    status: .waitingForInput,
                    attentionKind: .question
                ))
                saveState(state, for: stateKey)
            } else if notifType == "idle_prompt" {
                // Backstop idle signal when a turn settled without firing Stop
                if state.started {
                    push(.finish(workflowId: state.workflowId, message: nil))
                    state.started = false
                    state.lastTurnFinishedAt = Date().timeIntervalSince1970
                    saveState(state, for: stateKey)
                }
            }

        case "permissiondenied", "permission_denied":
            guard state.started else { return }
            let toolName = (event["toolName"] as? String)
                ?? (event["tool_name"] as? String)
                ?? "Permission"
            let reason = (event["reason"] as? String) ?? (event["message"] as? String)
            push(.activity(
                workflowId: state.workflowId,
                entryId: "denied-\(state.stepSeq)",
                action: shortText(toolName, limit: 24),
                detail: reason.map { shortText($0, limit: 56) },
                status: .failed
            ))

        case "posttooluse", "post_tool_use":
            guard state.started else { return }
            let toolUseId = (event["toolUseId"] as? String)
                ?? (event["tool_use_id"] as? String)
                ?? "tool-\(state.stepSeq)"
            let toolName = (event["toolName"] as? String)
                ?? (event["tool_name"] as? String)
                ?? "tool"
            let toolInput = (event["toolInput"] as? [String: Any])
                ?? (event["tool_input"] as? [String: Any])
                ?? [:]
            let (action, detail) = extractRawToolInfo(name: toolName, input: toolInput)

            var failedExit: Int?
            if let result = (event["toolResult"] as? [String: Any]) ?? (event["tool_response"] as? [String: Any]) {
                if let code = (result["exit_code"] as? Int) ?? (result["exitCode"] as? Int), code != 0 {
                    failedExit = code
                }
            }
            if let code = failedExit {
                push(.activity(
                    workflowId: state.workflowId,
                    entryId: toolUseId,
                    action: action,
                    detail: "exit \(code)",
                    status: .failed
                ))
            } else {
                push(.activity(
                    workflowId: state.workflowId,
                    entryId: toolUseId,
                    action: action,
                    detail: detail,
                    status: .succeeded
                ))
            }

        case "posttoolusefailure", "post_tool_use_failure":
            guard state.started else { return }
            let toolUseId = (event["toolUseId"] as? String)
                ?? (event["tool_use_id"] as? String)
                ?? "tool-\(state.stepSeq)"
            let toolName = (event["toolName"] as? String)
                ?? (event["tool_name"] as? String)
                ?? "tool"
            let err = (event["error"] as? String).map { shortText($0, limit: 64) }
            let isInterrupt = (event["is_interrupt"] as? Bool) ?? (event["isInterrupt"] as? Bool) ?? false
            let lowerErr = (err ?? "").lowercased()
            let lowerTool = toolName.lowercased()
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
                push(.cancel(workflowId: state.workflowId, message: err))
                state.started = false
                state.lastTurnFinishedAt = Date().timeIntervalSince1970
                saveState(state, for: stateKey)
            } else {
                push(.activity(
                    workflowId: state.workflowId,
                    entryId: toolUseId,
                    action: shortText(toolName, limit: 24),
                    detail: err,
                    status: .failed
                ))
            }

        case "stop":
            guard !isSubagentEvent, state.started else { return }
            if let pid = promptId, let last = state.lastPromptId, !pid.isEmpty, !last.isEmpty, pid != last {
                return
            }
            push(.finish(workflowId: state.workflowId, message: nil))
            state.started = false
            state.lastTurnFinishedAt = Date().timeIntervalSince1970
            saveState(state, for: stateKey)

        case "stopfailure", "stop_failure":
            guard !isSubagentEvent, state.started else { return }
            if let pid = promptId, let last = state.lastPromptId, !pid.isEmpty, !last.isEmpty, pid != last {
                return
            }
            let reason = (event["error"] as? String) ?? (event["reason"] as? String)
            push(.fail(workflowId: state.workflowId, message: reason.map { shortText($0, limit: 64) }))
            state.started = false
            state.lastTurnFinishedAt = Date().timeIntervalSince1970
            saveState(state, for: stateKey)

        case "stopcancelled", "stop_cancelled":
            guard !isSubagentEvent, state.started else { return }
            if let pid = promptId, let last = state.lastPromptId, !pid.isEmpty, !last.isEmpty, pid != last {
                return
            }
            let reason = event["reason"] as? String
            push(.cancel(workflowId: state.workflowId, message: reason.map { shortText($0, limit: 64) }))
            state.started = false
            state.lastTurnFinishedAt = Date().timeIntervalSince1970
            saveState(state, for: stateKey)

        default:
            break
        }
    }

    /// Detects interactive tools that block waiting for user selection or confirmation
    /// (e.g., `AskQuestion`, `AskUserQuestion`, `SwitchMode`, `ExitPlanMode`).
    private static func detectInteractiveToolAttention(
        toolName: String,
        input: [String: Any]
    ) -> (action: String, detail: String?, kind: AttentionKind)? {
        let lower = toolName.lowercased()
        let isQuestionTool = lower == "askquestion"
            || lower == "askuserquestion"
            || lower == "ask_user_question"
            || lower == "ask_question"
        let isConfirmationTool = lower == "switchmode"
            || lower == "switch_mode"
            || lower == "exitplanmode"
            || lower == "exit_plan_mode"
            || lower == "enterplanmode"
            || lower == "enter_plan_mode"
            || lower == "request_user_input"

        guard isQuestionTool || isConfirmationTool else {
            return nil
        }

        let kind: AttentionKind = isQuestionTool ? .question : .confirmation
        let action = shortText(toolName, limit: 24)

        // Extract the first question prompt or title if present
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
        let (_, fallbackDetail) = extractRawToolInfo(name: toolName, input: input)
        return (action, fallbackDetail, kind)
    }

    /// Pass through the exact tool name and primary raw argument from the CLI payload
    /// without fabricating synthetic Chinese labels.
    private static func extractRawToolInfo(name: String, input: [String: Any]) -> (String, String?) {
        let action = shortText(name, limit: 22)
        let primaryKeys = [
            "command", "path", "file_path", "target_notebook",
            "pattern", "glob_pattern", "query", "url", "description", "prompt"
        ]
        for key in primaryKeys {
            if let val = input[key] as? String {
                let cleaned = val.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    if key == "path" || key == "file_path" || key == "target_notebook" {
                        return (action, shortText(URL(fileURLWithPath: cleaned).lastPathComponent, limit: 56))
                    }
                    return (action, shortText(cleaned, limit: 56))
                }
            }
        }
        return (action, nil)
    }

    private static func shortText(_ text: String, limit: Int) -> String {
        let collapsed = text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard collapsed.count > limit else { return collapsed }
        return String(collapsed.prefix(max(1, limit - 1))) + "…"
    }

    private static func stateURL(for key: String) -> URL {
        let safe = key.map { ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") ? $0 : "_" }
        return stateDir.appendingPathComponent("\(String(safe.prefix(56))).json")
    }

    private static func resolveNativeSessionTitle(brand: BrandKind, sessionId: String) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        switch brand {
        case .grok:
            let metaURL = home.appendingPathComponent(".grok/agent-host/sessions/\(sessionId)/meta.json")
            guard let data = try? Data(contentsOf: metaURL),
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let raw = obj["title"] as? String else {
                return nil
            }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case .claude:
            let sessionsDir = home.appendingPathComponent(".claude/sessions")
            guard let files = try? FileManager.default.contentsOfDirectory(at: sessionsDir, includingPropertiesForKeys: nil) else {
                return nil
            }
            for file in files where file.pathExtension == "json" {
                guard let data = try? Data(contentsOf: file),
                      let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      (obj["sessionId"] as? String) == sessionId,
                      let name = obj["name"] as? String else {
                    continue
                }
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
            return nil
        default:
            return nil
        }
    }

    private static func loadState(for key: String, brand: BrandKind, sessionId: String) -> SessionState {
        let url = stateURL(for: key)
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(SessionState.self, from: data) {
            return decoded
        }
        return SessionState(
            turn: 0,
            workflowId: "\(brand.rawValue)-\(String(sessionId.prefix(16)))",
            started: false,
            stepSeq: 0,
            initialTitle: nil,
            lastPromptId: nil,
            lastTurnStartedAt: nil,
            lastTurnFinishedAt: nil
        )
    }

    private static func saveState(_ state: SessionState, for key: String) {
        try? FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: stateURL(for: key), options: .atomic)
        }
    }
}
