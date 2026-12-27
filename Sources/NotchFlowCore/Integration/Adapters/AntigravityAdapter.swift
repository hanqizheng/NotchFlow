import Darwin
import Foundation
import SQLite3

public struct AntigravityAdapter: AgentAdapter {
    public let brand: BrandKind = .antigravity

    /// Antigravity parses hook stdout strictly with protojson and expects a valid JSON object (`{}`).
    public var defaultStdout: String? { "{}\n" }

    public init() {}

    public func normalizeHook(event: [String: Any], context: HookBridgeContext) -> HookNormalizationResult {
        let rawEvent = ((event["hookEventName"] as? String) ?? (event["hook_event_name"] as? String) ?? "").lowercased()
        let workspaceRoot = (event["cwd"] as? String)
            ?? (event["workspacePaths"] as? [String])?.first
            ?? (event["workspace_roots"] as? [String])?.first

        // Subagent conversations set `rootConversationId != conversationId`.
        // Route their tool/stop lifecycle to the parent `rootConversationId` workflow as a subagent.
        if let rootConv = event["rootConversationId"] as? String,
           let conv = event["conversationId"] as? String,
           !rootConv.isEmpty, !conv.isEmpty, rootConv != conv {
            let subType = ((event["subagentType"] as? String) ?? (event["subagent_type"] as? String) ?? "subagent")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            switch rawEvent {
            case "preinvocation", "pre_invocation":
                let invocationNum = (event["invocationNum"] as? Int) ?? (event["invocation_num"] as? Int) ?? 0
                guard invocationNum == 0 else { return .ignored(stdoutText: defaultStdout) }
                let label = AgentParsingHelpers.extractPromptText(from: event, keys: ["lastUserInput", "prompt"])
                    .map { AgentParsingHelpers.shortText($0, limit: 40) } ?? subType
                return HookNormalizationResult(
                    sessionId: rootConv,
                    workspaceRoot: workspaceRoot,
                    event: .subagentStarted(id: conv, agentType: subType, label: label, prompt: nil),
                    stdoutText: defaultStdout
                )
            case "pretooluse", "pre_tool_use", "posttooluse", "post_tool_use":
                let (_, name, input) = Self.extractNestedToolCall(from: event)
                let (action, detail) = AgentParsingHelpers.extractRawToolInfo(name: name, input: input, event: event)
                return HookNormalizationResult(
                    sessionId: rootConv,
                    workspaceRoot: workspaceRoot,
                    event: .subagentActivity(id: conv, agentType: subType, label: nil, action: action, detail: detail, status: .running),
                    stdoutText: defaultStdout
                )
            case "stop", "subagentstop", "subagent_stop":
                let terminationReason = ((event["terminationReason"] as? String) ?? (event["termination_reason"] as? String))?.uppercased()
                let status: StepStatus = (terminationReason == "ERROR") ? .failed : (terminationReason == "USER_CANCELED" ? .skipped : .succeeded)
                let summary = AgentParsingHelpers.extractCompletionSummary(from: event)
                return HookNormalizationResult(
                    sessionId: rootConv,
                    workspaceRoot: workspaceRoot,
                    event: .subagentFinished(id: conv, agentType: subType, summary: summary, status: status),
                    stdoutText: defaultStdout
                )
            default:
                return .ignored(stdoutText: defaultStdout)
            }
        }
        if let sub = (event["subagentType"] as? String) ?? (event["subagent_type"] as? String), !sub.isEmpty {
            return .ignored(stdoutText: defaultStdout)
        }

        let sessionId = (event["conversationId"] as? String)
            ?? (event["conversation_id"] as? String)
            ?? "default"
        let prompt = AgentParsingHelpers.extractPromptText(
            from: event,
            keys: ["lastUserInput", "last_user_input", "prompt", "userPrompt"]
        )

        let promptId = AgentParsingHelpers.promptId(in: event)
        let normalized: NormalizedHookEvent
        switch rawEvent {
        case "sessionstart", "session_start":
            normalized = .sessionStarted(prompt: prompt)

        case "preinvocation", "pre_invocation":
            // Antigravity fires PreInvocation before every model call within a turn (`invocationNum == 0` starts a new turn).
            let invocationNum = (event["invocationNum"] as? Int) ?? (event["invocation_num"] as? Int) ?? 0
            normalized = .turnStarted(prompt: prompt, promptId: promptId, onlyIfNotStarted: invocationNum != 0)

        case "pretooluse", "pre_tool_use":
            let (id, name, input) = Self.extractNestedToolCall(from: event)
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
            let (id, name, input) = Self.extractNestedToolCall(from: event)
            normalized = AgentParsingHelpers.normalizeToolFinished(id: id, name: name, input: input, event: event)

        case "stop":
            let terminationReason = ((event["terminationReason"] as? String)
                ?? (event["termination_reason"] as? String))?.uppercased()
            let stopError = (event["error"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

            if terminationReason == "USER_CANCELED" || terminationReason == "USER_CANCELLED"
                || terminationReason == "TERMINAL_CUSTOM_HOOK" {
                normalized = .turnCancelled(
                    message: AgentParsingHelpers.formatCancellationMessage(from: event),
                    promptId: promptId
                )
            } else if terminationReason == "ERROR"
                || terminationReason == "MAX_TOKEN_BUDGET_EXCEEDED"
                || (stopError?.isEmpty == false) {
                normalized = .turnFailed(
                    message: AgentParsingHelpers.formatFailureMessage(from: event),
                    promptId: promptId
                )
            } else {
                let summary = AgentParsingHelpers.extractCompletionSummary(from: event)
                    ?? ((terminationReason == "MAX_INVOCATIONS" || terminationReason == "MAX_FORCED_INVOCATIONS") ? "Reached turn limit" : nil)
                normalized = .turnFinished(summary: summary, promptId: promptId)
            }

        default:
            normalized = .ignore
        }

        return HookNormalizationResult(
            sessionId: sessionId,
            workspaceRoot: workspaceRoot,
            event: normalized, promptId: promptId,
            stdoutText: defaultStdout
        )
    }

    public func observeTab(context: AgentProcessObservationContext) -> AgentTabObservation {
        var obs = AgentTabObservation()
        guard let match = AgentParsingHelpers.findMatchingHookSessionState(
            brand: .antigravity,
            context: context
        ) else {
            return obs
        }

        obs.workflowId = match.state.workflowId
        obs.nativeSessionID = match.sessionId
        obs.applyHookState(match.state, now: context.now)

        // Antigravity CLI does not emit a PermissionRequest hook when pausing for user approval
        // in non-auto mode, but writes `status = 9` (CORTEX_STEP_STATUS_WAITING) directly into
        // `~/.gemini/antigravity-cli/conversations/<conversationId>.db`.
        if obs.isActivelyExecuting {
            let convDir = context.homeDir.appendingPathComponent(".gemini/antigravity-cli/conversations")
            switch Self.observeStep(conversationId: match.sessionId, conversationsDir: convDir) {
            case .waiting(let waiting):
                obs.signalAt = nil
                obs.liveSignal = .waiting(kind: waiting.kind, action: waiting.action, detail: waiting.detail)
                if let action = waiting.action, !action.isEmpty {
                    obs.summary = action
                }
                if let detail = waiting.detail, !detail.isEmpty {
                    obs.detail = detail
                }
            case .running:
                obs.signalAt = nil
                obs.liveSignal = .running
            case .unavailable:
                break
            }
        }
        return obs
    }

    public func matchesProcessComm(_ commLower: String) -> Bool {
        commLower == "agy" || commLower.contains("antigravity")
    }

    public func watchFingerprint(homeDir: URL) -> [String] {
        watchFingerprint(homeDir: homeDir, activeSessionIDs: [])
    }

    public func watchFingerprint(homeDir: URL, activeSessionIDs: Set<String>) -> [String] {
        let dir = homeDir.appendingPathComponent(".gemini/antigravity-cli/conversations").path
        var entries: [String] = []
        func observe(_ path: String, name: String, directory: Bool = false) {
            var info = stat()
            guard lstat(path, &info) == 0,
                  info.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG) else { return }
            let time = info.st_mtimespec
            entries.append("\(name):\(info.st_ino):\(time.tv_sec):\(time.tv_nsec):\(info.st_size)")
        }

        // An atomic hook-state update can attach an existing conversation to a tab
        // without creating any new DB files. The next full scan resolves its ID.
        observe(homeDir.appendingPathComponent("Library/Caches/NotchFlow/agent-sessions").path,
                name: "hooks", directory: true)
        if !activeSessionIDs.isEmpty, activeSessionIDs.allSatisfy(Self.isValidConversationID) {
            observe(dir, name: "conversations", directory: true)
            for id in activeSessionIDs.sorted() {
                observe("\(dir)/\(id).db", name: "\(id).db")
                observe("\(dir)/\(id).db-wal", name: "\(id).db-wal")
            }
        } else {
            // Legacy or partially matched tabs must still see in-place WAL writes.
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
            for name in names.sorted() where !name.hasPrefix(".") && (name.hasSuffix(".db") || name.hasSuffix(".db-wal")) {
                observe("\(dir)/\(name)", name: name)
            }
        }
        return entries
    }

    private static func isValidConversationID(_ id: String) -> Bool {
        !id.isEmpty && !id.contains("/") && !id.contains("..") && !id.utf8.contains(0)
    }

    // MARK: - Antigravity Payload & SQLite Waiting Step Inspection

    private static func extractNestedToolCall(from event: [String: Any]) -> (id: String?, name: String, input: [String: Any]) {
        let nested = (event["toolCall"] as? [String: Any]) ?? (event["tool_call"] as? [String: Any])
        let id = (nested?["id"] as? String) ?? (event["toolUseId"] as? String)
        let name = (nested?["name"] as? String) ?? (event["toolName"] as? String) ?? "tool"
        let input = (nested?["args"] as? [String: Any])
            ?? (nested?["arguments"] as? [String: Any])
            ?? (nested?["input"] as? [String: Any])
            ?? (event["toolInput"] as? [String: Any])
            ?? [:]
        return (id, name, input)
    }

    internal struct WaitingStep: Equatable, Sendable {
        let kind: AttentionKind
        let action: String?
        let detail: String?
    }

    static func inspectWaitingState(conversationId: String, conversationsDir: URL? = nil) -> WaitingStep? {
        guard case .waiting(let step) = observeStep(conversationId: conversationId, conversationsDir: conversationsDir)
        else { return nil }
        return step
    }

    enum StepObservation: Equatable {
        case unavailable, running, waiting(WaitingStep)
    }

    static func observeStep(
        conversationId: String,
        conversationsDir: URL? = nil
    ) -> StepObservation {
        guard isValidConversationID(conversationId) else {
            return .unavailable
        }
        let baseDir = conversationsDir ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity-cli/conversations")
        let dbURL = baseDir.appendingPathComponent("\(conversationId).db")
        guard FileManager.default.fileExists(atPath: dbURL.path) else {
            return .unavailable
        }

        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              let db else {
            if let db { sqlite3_close(db) }
            return .unavailable
        }
        defer { sqlite3_close(db) }

        sqlite3_busy_timeout(db, 100)
        sqlite3_exec(db, "PRAGMA query_only = ON;", nil, nil, nil)

        var stmt: OpaquePointer?
        let sql = "SELECT status, metadata FROM steps ORDER BY idx DESC LIMIT 1;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
              let stmt else {
            return .unavailable
        }
        defer { sqlite3_finalize(stmt) }

        guard sqlite3_step(stmt) == SQLITE_ROW, sqlite3_column_type(stmt, 0) == SQLITE_INTEGER else {
            return .unavailable
        }
        let status = Int(sqlite3_column_int(stmt, 0))
        // `CORTEX_STEP_STATUS_WAITING == 9` in Antigravity's CortexStepStatus protobuf enum.
        guard status == 9 else {
            return .running
        }

        var metadataData: Data?
        if let blob = sqlite3_column_blob(stmt, 1) {
            let count = Int(sqlite3_column_bytes(stmt, 1))
            if count > 0 {
                metadataData = Data(bytes: blob, count: count)
            }
        }
        return .waiting(parseWaitingMetadata(metadataData))
    }

    internal static func parseWaitingMetadata(_ data: Data?) -> WaitingStep {
        guard let data, !data.isEmpty,
              let toolCall = extractProtobufBytesField(from: data, targetFieldNumber: 4) else {
            return WaitingStep(kind: .permission, action: nil, detail: nil)
        }
        let toolName = extractProtobufStringField(from: toolCall, targetFieldNumber: 2)
        let argsJSON = extractProtobufStringField(from: toolCall, targetFieldNumber: 3)

        let lowerName = (toolName ?? "").lowercased()
        let kind: AttentionKind
        if lowerName.contains("ask") || lowerName.contains("question") || lowerName.contains("user_input") {
            kind = .question
        } else if lowerName == "notify_user" || lowerName.contains("plan") || lowerName.contains("mode") {
            kind = .confirmation
        } else {
            kind = .permission
        }

        var detail: String?
        if let argsJSON,
           let raw = argsJSON.data(using: .utf8),
           let obj = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] {
            let (_, extracted) = AgentParsingHelpers.extractRawToolInfo(name: toolName ?? "tool", input: obj)
            detail = extracted
        }
        let action = toolName.flatMap { name -> String? in
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : AgentParsingHelpers.shortText(trimmed, limit: 22)
        }
        return WaitingStep(kind: kind, action: action, detail: detail)
    }

    private static func readProtobufVarint(from data: Data, index: inout Int) -> UInt64? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while index < data.count {
            let byte = data[index]
            index += 1
            result |= UInt64(byte & 0x7F) << shift
            if (byte & 0x80) == 0 {
                return result
            }
            shift += 7
            if shift >= 64 { return nil }
        }
        return nil
    }

    private static func extractProtobufBytesField(from data: Data, targetFieldNumber: Int) -> Data? {
        var idx = 0
        while idx < data.count {
            guard let tag = readProtobufVarint(from: data, index: &idx) else { return nil }
            let fieldNumber = Int(tag >> 3)
            let wireType = Int(tag & 0x07)
            switch wireType {
            case 0:
                guard readProtobufVarint(from: data, index: &idx) != nil else { return nil }
            case 1:
                guard idx + 8 <= data.count else { return nil }
                idx += 8
            case 2:
                guard let lenU64 = readProtobufVarint(from: data, index: &idx),
                      lenU64 <= UInt64(data.count - idx) else { return nil }
                let len = Int(lenU64)
                let slice = data[idx..<(idx + len)]
                idx += len
                if fieldNumber == targetFieldNumber {
                    return Data(slice)
                }
            case 5:
                guard idx + 4 <= data.count else { return nil }
                idx += 4
            default:
                return nil
            }
        }
        return nil
    }

    private static func extractProtobufStringField(from data: Data, targetFieldNumber: Int) -> String? {
        guard let bytes = extractProtobufBytesField(from: data, targetFieldNumber: targetFieldNumber) else {
            return nil
        }
        return String(data: bytes, encoding: .utf8)
    }
}

extension AntigravityAdapter: NativeHookInstallable {
    public var integrationTarget: IntegrationTarget { .antigravity }

    public func hookConfigPath(in homeDir: URL) -> String {
        homeDir.appendingPathComponent(".gemini/config/hooks.json").path
    }

    public func checkIntegration(context: IntegrationInstallContext) -> IntegrationStatusItem {
        let fm = FileManager.default
        let cliDir = context.homeDir.appendingPathComponent(".gemini/antigravity-cli").path
        let appDir = context.homeDir.appendingPathComponent(".gemini/antigravity").path
        let ideDir = context.homeDir.appendingPathComponent(".gemini/antigravity-ide").path
        let exe = IntegrationManager.findExecutable(names: ["agy", "antigravity"], homeDir: context.homeDir)
        let paths = [cliDir, appDir, ideDir] + HostAppKind.antigravityApp.appPaths + HostAppKind.antigravityIDE.appPaths
        let detectedPath = exe ?? paths.first { fm.fileExists(atPath: $0) }
        let path = hookConfigPath(in: context.homeDir)

        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entry = root["notchflow"] as? [String: Any] else {
            return IntegrationStatusItem(
                target: .antigravity,
                detected: detectedPath != nil,
                installed: false,
                detail: "Not installed",
                detectedPath: detectedPath
            )
        }
        let installed = entry["enabled"] as? Bool == true && IntegrationManager.hasCommandHooks(
            entry, events: ["SessionStart", "PreInvocation", "PreToolUse", "PostToolUse", "Stop"],
            command: "\(context.hookCommandPath) hook-bridge antigravity",
            flatEvents: ["SessionStart", "PreInvocation", "Stop"]
        )
        return IntegrationStatusItem(
            target: .antigravity,
            detected: detectedPath != nil,
            installed: installed,
            detail: installed ? "~/.gemini/config/hooks.json" : "Not installed",
            detectedPath: detectedPath
        )
    }

    // The top-level namespace is shared with the user. Only replace a group
    // made exclusively of our own handlers, including older subsets of events.
    private func configuration(in home: URL) throws -> (IntegrationFile, [String: Any]) {
        let file = try IntegrationFile(hookConfigPath(in: home))
        let root = try file.json()
        guard let existing = root["notchflow"] else { return (file, root) }
        guard let group = existing as? [String: Any] else { throw file.invalidFormat() }
        var foundBridge = false
        for (event, raw) in group where event != "enabled" {
            guard let rows = raw as? [[String: Any]] else { throw file.invalidFormat() }
            for row in rows {
                let handlers = row["hooks"] as? [[String: Any]] ?? [row]
                guard handlers.allSatisfy({ IntegrationManager.isBridge($0, matchToken: "hook-bridge antigravity") }) else {
                    throw file.invalidFormat()
                }
                if !handlers.isEmpty { foundBridge = true }
            }
        }
        guard foundBridge else { throw file.invalidFormat() }
        return (file, root)
    }

    public func installIntegration(context: IntegrationInstallContext) throws -> String {
        var (file, root) = try configuration(in: context.homeDir)
        let cmdString = "\(context.hookCommandPath) hook-bridge antigravity"
        let flatHandler: [[String: Any]] = [
            [
                "type": "command",
                "command": cmdString,
                "timeout": 2
            ]
        ]
        let toolGroup: [[String: Any]] = [
            [
                "matcher": "*",
                "hooks": flatHandler
            ]
        ]
        root["notchflow"] = [
            "enabled": true,
            "SessionStart": flatHandler,
            "PreInvocation": flatHandler,
            "PreToolUse": toolGroup,
            "PostToolUse": toolGroup,
            "Stop": flatHandler
        ]

        try file.writeJSON(root)
        return "Antigravity CLI: merged hooks into ~/.gemini/config/hooks.json"
    }

    public func uninstallIntegration(context: IntegrationInstallContext) throws -> String {
        var (file, root) = try configuration(in: context.homeDir)
        guard root.removeValue(forKey: "notchflow") != nil else {
            return "Antigravity CLI: hook not found"
        }
        try file.writeJSON(root, deleteIfEmpty: true)
        return "Antigravity CLI: removed hooks from ~/.gemini/config/hooks.json"
    }
}
