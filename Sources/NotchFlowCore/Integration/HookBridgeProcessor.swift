import CryptoKit
import Foundation

public struct HookBridgeSessionState: Codable, Sendable, Equatable {
    public var turn: Int
    public var workflowId: String
    public var started: Bool
    public var stepSeq: Int
    public var initialTitle: String?
    public var lastPromptId: String?
    public var retiredPromptIds: [String]?
    public var retiredSubagentIds: [String]?
    public var attentionKind: AttentionKind?
    public var pendingEntryID: String?
    var turnToolIDs: [Data]?
    public var lastEventAt: Double?
    public var nativeSessionId: String?
    public var lastTurnStartedAt: Double?
    public var lastTurnFinishedAt: Double?
    public var lastAction: String?
    public var lastDetail: String?
    public var lastStatus: WorkflowStatus?
    public var lastMessage: String?
    public var recentActivities: [ActivityEntry]?
    public var subagents: [SubagentState]?
    public var workspaceRoot: String?
    public var hostApp: HostAppKind?
    public var terminalTTY: String?

    public init(
        turn: Int = 0,
        workflowId: String = "",
        started: Bool = false,
        stepSeq: Int = 0,
        initialTitle: String? = nil,
        lastPromptId: String? = nil,
        lastTurnStartedAt: Double? = nil,
        lastTurnFinishedAt: Double? = nil,
        lastAction: String? = nil,
        lastDetail: String? = nil,
        lastStatus: WorkflowStatus? = nil,
        lastMessage: String? = nil,
        recentActivities: [ActivityEntry]? = nil,
        subagents: [SubagentState]? = nil,
        workspaceRoot: String? = nil,
        hostApp: HostAppKind? = nil,
        terminalTTY: String? = nil
    ) {
        self.turn = turn
        self.workflowId = workflowId
        self.started = started
        self.stepSeq = stepSeq
        self.initialTitle = initialTitle
        self.lastPromptId = lastPromptId
        self.lastTurnStartedAt = lastTurnStartedAt
        self.lastTurnFinishedAt = lastTurnFinishedAt
        self.lastAction = lastAction
        self.lastDetail = lastDetail
        self.lastStatus = lastStatus
        self.lastMessage = lastMessage
        self.recentActivities = recentActivities
        self.subagents = subagents
        self.workspaceRoot = workspaceRoot
        self.hostApp = hostApp
        self.terminalTTY = terminalTTY
    }
}

public struct HookBridgeContext: Sendable {
    public let stateDir: URL
    public let homeDir: URL
    public let currentDirectoryPath: String
    public let environment: [String: String]
    public let parentHost: HostAppKind?
    public let grokDesktop: Bool
    public let terminalTTY: String?
    public let now: Date

    public init(
        stateDir: URL = HookBridgeProcessor.defaultStateDir,
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser,
        currentDirectoryPath: String = FileManager.default.currentDirectoryPath,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        terminalTTY: String? = nil,
        parentHost: HostAppKind? = nil,
        grokDesktop: Bool = false,
        now: Date = Date()
    ) {
        self.stateDir = stateDir
        self.homeDir = homeDir
        self.currentDirectoryPath = currentDirectoryPath
        self.environment = environment
        self.terminalTTY = terminalTTY
        self.parentHost = parentHost
        self.grokDesktop = grokDesktop
        self.now = now
    }
}

public struct HookBridgeOutcome: Sendable, Equatable {
    public let requests: [IPCRequest]
    public let stdoutText: String?
    public let host: HostAppKind?

    public init(requests: [IPCRequest] = [], stdoutText: String? = nil, host: HostAppKind? = nil) {
        self.host = host
        self.requests = requests
        self.stdoutText = stdoutText
    }
}

/// Brand-agnostic hook reducer. Each CLI brand supplies an `AgentAdapter` that normalizes raw
/// hook JSON into `NormalizedHookEvent`; this processor maintains session state and emits IPC.
public enum HookBridgeProcessor {
    public static var defaultStateDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/NotchFlow/agent-sessions")
    }

    public static func stateURL(for key: String, in stateDir: URL = defaultStateDir) -> URL {
        let safe = key.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") ? $0 : "_" }
        if safe.count <= 56, String(safe) == key {
            return stateDir.appendingPathComponent(key + ".json")
        }
        // Long or escaped identifiers must not share either state or lock files.
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return stateDir.appendingPathComponent("\(String(safe.prefix(16)))-\(digest).json")
    }

    public static func loadState(
        for key: String,
        brand: BrandKind,
        sessionId: String,
        in stateDir: URL = defaultStateDir
    ) -> HookBridgeSessionState {
        cachedState(for: key, in: stateDir)
            ?? HookBridgeSessionState(workflowId: "\(brand.rawValue)-\(sessionId.prefix(16))")
    }

    static func cachedState(for key: String, in stateDir: URL) -> HookBridgeSessionState? {
        let url = stateURL(for: key, in: stateDir)
        if let data = try? Data(contentsOf: url) {
            return try? JSONDecoder().decode(HookBridgeSessionState.self, from: data)
        }
        // Legacy filenames were lossy. Migrate only when the full key is verifiable.
        let oldStem = key.prefix(56).map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" }
        let oldURL = stateDir.appendingPathComponent(String(oldStem) + ".json")
        guard oldURL != url, let data = try? Data(contentsOf: oldURL),
              let legacy = try? JSONDecoder().decode(HookBridgeSessionState.self, from: data),
              legacy.workflowId == key else { return nil }
        return legacy
    }

    public static func saveState(
        _ state: HookBridgeSessionState,
        for key: String,
        in stateDir: URL = defaultStateDir
    ) {
        try? FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: stateURL(for: key, in: stateDir), options: .atomic)
        }
    }

    public static func process(
        brand: BrandKind,
        stdinData: Data,
        context: HookBridgeContext = HookBridgeContext(),
        deliver: ([IPCRequest]) throws -> Void = { _ in }
    ) -> HookBridgeOutcome {
        guard let adapter = AgentAdapterRegistry.adapter(for: brand) else {
            return HookBridgeOutcome()
        }
        let defaultStdout = context.grokDesktop ? "{}\n" : adapter.defaultStdout

        guard !stdinData.isEmpty,
              let rawEvent = (try? JSONSerialization.jsonObject(with: stdinData)) as? [String: Any] else {
            return HookBridgeOutcome(requests: [], stdoutText: defaultStdout)
        }

        let normalized = context.grokDesktop
            ? GrokDesktopIntegration.normalize(rawEvent)
            : adapter.normalizeHook(event: rawEvent, context: context)
        let stdoutText = normalized.stdoutText ?? defaultStdout
        if case .ignore = normalized.event {
            return HookBridgeOutcome(requests: [], stdoutText: stdoutText)
        }

        let sessionId = normalized.sessionId.isEmpty ? "default" : normalized.sessionId
        let stateKey = "\(brand.rawValue)-\(sessionId)"
        let ignored = HookBridgeOutcome(stdoutText: stdoutText)
        // Atomic replacement changes the JSON inode. Lock a stable sibling across
        // read, reduction, replacement and delivery, including separate CLI processes.
        let dir = context.stateDir
        guard (try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)) != nil else {
            return ignored
        }
        let file = stateURL(for: stateKey, in: dir)
        guard let lock = HookSessionLock(file: file, wait: true) else { return ignored }
        defer { lock.release() }
        var state = cachedState(for: stateKey, in: dir) ?? HookBridgeSessionState()
        let promptId = normalized.promptId
        if brand == .deepseek, rawEvent["type"] as? String == "approval/decided" || rawEvent["type"] as? String == "answered" {
            guard let pending = state.pendingEntryID, rawEvent["id"] as? String == pending else { return ignored }
        }
        if brand == .deepseek, let current = state.lastPromptId.flatMap(Int.init),
           let number = promptId.flatMap(Int.init), number < current { return ignored }
        if let promptId, state.retiredPromptIds?.contains(promptId) == true { return ignored }
        switch normalized.event {
        case .turnStarted:
            if let promptId, promptId == state.lastPromptId { return ignored }
        case .toolStarted, .attentionRequested:
            if !state.started {
                if let promptId, promptId == state.lastPromptId { return ignored }
            } else if let promptId, let current = state.lastPromptId, current != promptId {
                return ignored
            }
        case .subagentStarted(let id, _, _, _):
            guard state.started || (state.turn == 0 && state.lastTurnFinishedAt == nil && state.lastStatus?.isTerminal != true),
                  state.subagents?.contains(where: { $0.id == id && $0.status.isTerminal }) != true
            else { return ignored }
            state.retiredSubagentIds?.removeAll { $0 == id }
        case .subagentActivity(let id, _, _, _, _, _),
             .subagentFinished(let id, _, _, _):
            guard state.started, state.retiredSubagentIds?.contains(id) != true,
                  state.subagents?.contains(where: { $0.id == id && $0.status.isTerminal }) != true
            else { return ignored }
        case .sessionStarted, .ignore:
            break
        default:
            if let promptId, let current = state.lastPromptId, current != promptId { return ignored }
        }
        state.nativeSessionId = sessionId

        let workspaceRoot = normalized.workspaceRoot ?? state.workspaceRoot ?? context.currentDirectoryPath
        let homePath = context.homeDir.standardizedFileURL.path
        let normalizedRoot = URL(fileURLWithPath: workspaceRoot).standardizedFileURL.path
        let projectDirName: String? = (normalizedRoot == homePath)
            ? nil
            : URL(fileURLWithPath: normalizedRoot).lastPathComponent
        state.workspaceRoot = normalizedRoot
        let host = HostAppKind.resolve(brand: brand, event: rawEvent, context: context, workspace: normalizedRoot)
        if let host {
            state.hostApp = host
            state.terminalTTY = nil
        } else if let tty = context.terminalTTY {
            state.terminalTTY = tty
            state.hostApp = nil
        }

        // Terminal adapters discover the ID from this cache, so new sessions
        // can use the full native ID. Keep existing IDs stable across upgrades and turns.
        if state.workflowId.isEmpty {
            let terminalBound = state.terminalTTY != nil && state.hostApp == nil
            state.workflowId = terminalBound || state.hostApp != nil || context.grokDesktop || brand == .deepseek
                ? stateKey
                : "\(brand.rawValue)-\(sessionId.prefix(16))"
        }

        let prior = state
        var emitted: [IPCRequest] = []
        var cacheOnly = false
        func push(_ req: IPCRequest) {
            emitted.append(req)
        }

        func recordRecent(id: String, action: String, detail: String?, status: StepStatus, kind: AttentionKind? = nil) {
            state.lastStatus = status == .waitingForInput ? .waitingForInput : .running
            state.attentionKind = kind
            state.pendingEntryID = status == .waitingForInput ? id : nil
            state.lastAction = action
            state.lastDetail = detail
            if state.recentActivities == nil { state.recentActivities = [] }
            state.recentActivities?.record(ActivityEntry(
                id: id, label: action, detail: detail, status: status, timestamp: context.now
            ))
        }

        func recordSubagent(
            id: String,
            agentType: String?,
            label: String?,
            action: String?,
            detail: String?,
            status: StepStatus
        ) {
            let now = context.now
            let resolvedType = (agentType?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? agentType!.trimmingCharacters(in: .whitespacesAndNewlines)
                : "subagent"
            let resolvedLabel = (label?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? label!.trimmingCharacters(in: .whitespacesAndNewlines)
                : resolvedType
            var list = state.subagents ?? []
            if let idx = list.firstIndex(where: { $0.id == id }) {
                if let agentType, !agentType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    list[idx].agentType = resolvedType
                }
                if let label, !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    list[idx].label = resolvedLabel
                }
                if let action, !action.isEmpty {
                    list[idx].currentAction = action
                }
                if let detail {
                    list[idx].currentDetail = detail
                } else if status.isTerminal && action != nil {
                    list[idx].currentDetail = nil
                }
                list[idx].status = status
                list[idx].updatedAt = now
                if status.isTerminal {
                    list[idx].finishedAt = list[idx].finishedAt ?? now
                } else {
                    list[idx].finishedAt = nil
                }
            } else {
                list.append(SubagentState(
                    id: id,
                    agentType: resolvedType,
                    label: resolvedLabel,
                    status: status,
                    currentAction: action,
                    currentDetail: detail,
                    startedAt: now,
                    updatedAt: now,
                    finishedAt: status.isTerminal ? now : nil
                ))
                if list.count > WorkflowState.maxSubagents {
                    if let oldestDone = list.firstIndex(where: { $0.status.isTerminal }) {
                        list.remove(at: oldestDone)
                    } else {
                        list.removeFirst(list.count - WorkflowState.maxSubagents)
                    }
                }
            }
            state.subagents = list
        }

        func settleRecent(status: WorkflowStatus, message: String?) {
            state.lastStatus = status
            state.attentionKind = nil
            state.pendingEntryID = nil
            state.turnToolIDs = nil
            state.lastMessage = message
            if let message, !message.isEmpty {
                state.lastAction = message
                state.lastDetail = nil
            }
            let settledStep: StepStatus = (status == .cancelled) ? .skipped : (status == .failed ? .failed : .succeeded)
            if var list = state.recentActivities {
                for idx in list.indices where list[idx].status == .running || list[idx].status == .waitingForInput {
                    list[idx].status = settledStep
                }
                state.recentActivities = list
            }
            if var subs = state.subagents {
                for idx in subs.indices where !subs[idx].status.isTerminal {
                    subs[idx].status = settledStep
                    subs[idx].finishedAt = context.now
                    subs[idx].updatedAt = context.now
                }
                state.subagents = subs
            }
        }

        func setPrompt(_ id: String?) {
            if let old = state.lastPromptId, old != id {
                state.retiredPromptIds = Array(((state.retiredPromptIds ?? []) + [old]).suffix(32))
            }
            state.lastPromptId = id
        }

        func ensureStarted(prompt: String? = nil) -> String {
            if state.started {
                if state.lastPromptId == nil { state.lastPromptId = promptId }
                return state.workflowId
            }
            setPrompt(promptId)
            state.turn += 1
            state.stepSeq = 0
            state.turnToolIDs = nil
            if let previous = state.subagents {
                let finished = previous.filter { $0.status.isTerminal }.map(\.id)
                state.retiredSubagentIds = Array(((state.retiredSubagentIds ?? []) + finished).suffix(32))
                state.subagents = previous.filter { !$0.status.isTerminal }
            }
            let trimmedPrompt = prompt?.trimmingCharacters(in: .whitespacesAndNewlines)

            let nativeTitle = adapter.resolveNativeSessionTitle(sessionId: sessionId, homeDir: context.homeDir)
            if state.initialTitle == nil || state.initialTitle == brand.displayName {
                if let nativeTitle, !nativeTitle.isEmpty {
                    state.initialTitle = nativeTitle
                } else if let trimmedPrompt, !trimmedPrompt.isEmpty {
                    state.initialTitle = AgentParsingHelpers.shortText(trimmedPrompt, limit: 36)
                }
            } else if let nativeTitle, !nativeTitle.isEmpty, state.initialTitle == projectDirName {
                state.initialTitle = nativeTitle
            }

            let title = state.initialTitle
                ?? nativeTitle
                ?? (trimmedPrompt?.isEmpty == false ? AgentParsingHelpers.shortText(trimmedPrompt!, limit: 36) : nil)
                ?? projectDirName
                ?? brand.displayName

            let currentActionText = (trimmedPrompt?.isEmpty == false)
                ? AgentParsingHelpers.shortText(trimmedPrompt!, limit: 64)
                : title
            let def = WorkflowDefinition(
                id: state.workflowId,
                title: title,
                subtitle: projectDirName,
                icon: "terminal.fill",
                brand: brand,
                mode: .activity,
                accentColor: brand.defaultAccentHex,
                autoDismissSeconds: nil,
                currentAction: currentActionText,
                currentDetail: nil,
                isNativeHook: true,
                hostApp: state.hostApp,
                steps: []
            )
            push(.start(workflow: def))
            state.started = true
            state.lastTurnStartedAt = context.now.timeIntervalSince1970
            state.lastTurnFinishedAt = nil
            state.lastStatus = .running
            state.lastMessage = nil
            recordRecent(id: "round-\(state.turn)", action: currentActionText, detail: nil, status: .running)
            return state.workflowId
        }

        switch normalized.event {
        case .sessionStarted(let prompt):
            cacheOnly = true
            if state.initialTitle == nil, let prompt, !prompt.isEmpty {
                state.initialTitle = AgentParsingHelpers.shortText(prompt, limit: 36)
            }

        case .turnStarted(let prompt, _, let onlyIfNotStarted):
            if onlyIfNotStarted && state.started {
                break
            }
            state.started = false
            _ = ensureStarted(prompt: prompt)

        case .toolStarted(let id, let action, let detail, let prompt):
            let wid = ensureStarted(prompt: prompt)
            TurnTools.remember(id, in: &state.turnToolIDs)
            state.stepSeq += 1
            let entryId = (id?.isEmpty == false) ? id! : "tool-\(state.stepSeq)"
            push(.activity(
                workflowId: wid,
                entryId: entryId,
                action: action,
                detail: detail,
                status: .running
            ))
            recordRecent(id: entryId, action: action, detail: detail, status: .running)

        case .attentionRequested(let normalizedID, let action, let detail, let kind, let prompt):
            // Claude can announce an existing tool prompt again as a Notification.
            // Keep the original tool ID and wait time so a parallel tool's result
            // cannot answer it. A separate tool or a change of kind is a new request.
            let isClaudeNotice = brand == .claude
                && (rawEvent["hook_event_name"] as? String)?.lowercased() == "notification"
            let entryId = normalizedID ?? (isClaudeNotice ? rawEvent["tool_use_id"] as? String : nil)
            if isClaudeNotice, state.started, state.lastStatus == .waitingForInput, state.attentionKind == kind,
               let pending = state.pendingEntryID, pending != "attn-\(state.stepSeq)",
               (entryId ?? "").isEmpty || entryId == pending { return ignored }
            if let entryId, state.lastStatus == .waitingForInput, state.pendingEntryID == entryId,
               state.attentionKind == kind, state.lastAction == action, state.lastDetail == detail { return ignored }
            let wid = ensureStarted(prompt: prompt)
            TurnTools.remember(entryId, in: &state.turnToolIDs)
            state.stepSeq += 1
            let resolvedId = (entryId?.isEmpty == false) ? entryId! : "attn-\(state.stepSeq)"
            push(.activity(
                workflowId: wid,
                entryId: resolvedId,
                action: action,
                detail: detail,
                status: .waitingForInput,
                attentionKind: kind
            ))
            recordRecent(id: resolvedId, action: action, detail: detail, status: .waitingForInput, kind: kind)

        case .attentionResolved(let entryId, let action, let detail, let isIdle):
            guard state.started else { break }
            if isIdle {
                push(.finish(workflowId: state.workflowId, message: nil))
                state.started = false
                state.lastTurnFinishedAt = context.now.timeIntervalSince1970
                settleRecent(status: .succeeded, message: nil)
            } else {
                let resolvedId = (entryId?.isEmpty == false) ? entryId! : state.pendingEntryID ?? "attn-\(state.stepSeq)"
                push(.activity(
                    workflowId: state.workflowId,
                    entryId: resolvedId,
                    action: action,
                    detail: detail,
                    status: .succeeded
                ))
                recordRecent(id: resolvedId, action: action, detail: detail, status: .succeeded)
            }

        case .toolFinished(let id, let action, let detail, let failed):
            guard state.started else { break }
            let entryId = (id?.isEmpty == false) ? id! : state.pendingEntryID ?? "tool-\(state.stepSeq)"
            let stepStatus: StepStatus = failed ? .failed : .succeeded
            if state.lastStatus == .waitingForInput,
               TurnTools.isEarlierResult(id, pending: state.pendingEntryID, known: state.turnToolIDs) {
                // An older listener or one that missed the start would interpret
                // a normal activity as an answer. Preserve the prompt and its time.
                state.recentActivities?.record(ActivityEntry(
                    id: entryId, label: action, detail: detail, status: stepStatus, timestamp: context.now
                ), historyOnly: true)
                cacheOnly = true
                break
            }
            push(.activity(
                workflowId: state.workflowId,
                entryId: entryId,
                action: action,
                detail: detail,
                status: stepStatus
            ))
            recordRecent(id: entryId, action: action, detail: detail, status: stepStatus)

        case .subagentStarted(let subId, let agentType, let label, let prompt):
            let wid = ensureStarted(prompt: prompt)
            let resolvedLabel = (label?.isEmpty == false) ? label! : agentType
            push(.subagent(
                workflowId: wid,
                subagentId: subId,
                agentType: agentType,
                label: resolvedLabel,
                action: nil,
                detail: nil,
                status: .running
            ))
            recordSubagent(
                id: subId,
                agentType: agentType,
                label: resolvedLabel,
                action: nil,
                detail: nil,
                status: .running
            )

        case .subagentActivity(let subId, let agentType, let label, let action, let detail, let status):
            push(.subagent(
                workflowId: state.workflowId,
                subagentId: subId,
                agentType: agentType,
                label: label,
                action: action,
                detail: detail,
                status: status
            ))
            recordSubagent(
                id: subId,
                agentType: agentType,
                label: label,
                action: action,
                detail: detail,
                status: status
            )

        case .subagentFinished(let subId, let agentType, let summary, let status):
            push(.subagent(
                workflowId: state.workflowId,
                subagentId: subId,
                agentType: agentType,
                label: nil,
                action: summary,
                detail: nil,
                status: status
            ))
            recordSubagent(
                id: subId,
                agentType: agentType,
                label: nil,
                action: summary,
                detail: nil,
                status: status
            )

        case .turnFinished(let summary, _):
            guard state.started else { break }
            push(.finish(workflowId: state.workflowId, message: summary))
            state.started = false
            state.lastTurnFinishedAt = context.now.timeIntervalSince1970
            settleRecent(status: .succeeded, message: summary)

        case .turnFailed(let message, _):
            guard state.started else { break }
            push(.fail(workflowId: state.workflowId, message: message))
            state.started = false
            state.lastTurnFinishedAt = context.now.timeIntervalSince1970
            settleRecent(status: .failed, message: message)

        case .turnCancelled(let message, _):
            guard state.started else { break }
            push(.cancel(workflowId: state.workflowId, message: message))
            state.started = false
            state.lastTurnFinishedAt = context.now.timeIntervalSince1970
            settleRecent(status: .cancelled, message: message)

        case .ignore:
            break
        }

        func persist() {
            var snapshot = state
            if context.environment["NOTCHFLOW_PRIVATE"] == "1" {
                snapshot.initialTitle = nil
                snapshot.workspaceRoot = nil
                snapshot.lastAction = nil
                snapshot.lastDetail = nil
                snapshot.lastMessage = nil
                snapshot.recentActivities = nil
                snapshot.subagents = state.subagents?.map { child in
                    var redacted = child
                    redacted.agentType = "subagent"
                    redacted.label = "subagent"
                    redacted.currentAction = nil
                    redacted.currentDetail = nil
                    return redacted
                }
            }
            saveState(snapshot, for: stateKey, in: dir)
        }

        if !emitted.isEmpty {
            state.lastEventAt = max(state.lastEventAt ?? 0, context.now.timeIntervalSince1970)
            persist()
            do {
                try deliver(emitted)
            } catch let error as UnixSocketError where
                prior.started && emitted.count == 1 && error.isUnknownWorkflow(prior.workflowId) {
                // Only an explicit rejection proves the event wasn't applied. Never
                // replay a timed-out request or restart a turn in the local reducer.
                let title = prior.initialTitle ?? projectDirName ?? brand.displayName
                let definition = WorkflowDefinition(
                    id: prior.workflowId, title: title, subtitle: projectDirName,
                    icon: "terminal.fill", brand: brand, mode: .activity, accentColor: brand.defaultAccentHex,
                    currentAction: prior.lastAction ?? title, currentDetail: prior.lastDetail, isNativeHook: true, hostApp: prior.hostApp
                )
                var recovery: [IPCRequest] = [.start(workflow: definition)]
                if prior.lastStatus == .waitingForInput {
                    recovery.append(.activity(
                        workflowId: prior.workflowId,
                        entryId: prior.pendingEntryID ?? prior.recentActivities?.last(where: { $0.status == .waitingForInput })?.id,
                        action: prior.lastAction ?? title, detail: prior.lastDetail, status: .waitingForInput,
                        attentionKind: prior.attentionKind
                    ))
                }
                for child in prior.subagents ?? [] where !child.status.isTerminal {
                    recovery.append(.subagent(
                        workflowId: prior.workflowId, subagentId: child.id, agentType: child.agentType, label: child.label,
                        action: child.currentAction, detail: child.currentDetail, status: child.status
                    ))
                }
                try? deliver(recovery + emitted)
            } catch {
                // Hooks are best effort. Keep the local snapshot even while the app is offline.
            }
        } else if cacheOnly {
            persist()
        }
        return HookBridgeOutcome(requests: emitted, stdoutText: stdoutText, host: state.hostApp)
    }
}
