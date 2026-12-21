import Foundation

public struct HookBridgeSessionState: Codable, Sendable, Equatable {
    public var turn: Int
    public var workflowId: String
    public var started: Bool
    public var stepSeq: Int
    public var initialTitle: String?
    public var lastPromptId: String?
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
        hostApp: HostAppKind? = nil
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
    }
}

public struct HookBridgeContext: Sendable {
    public let stateDir: URL
    public let homeDir: URL
    public let currentDirectoryPath: String
    public let environment: [String: String]
    public let now: Date

    public init(
        stateDir: URL = HookBridgeProcessor.defaultStateDir,
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser,
        currentDirectoryPath: String = FileManager.default.currentDirectoryPath,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        now: Date = Date()
    ) {
        self.stateDir = stateDir
        self.homeDir = homeDir
        self.currentDirectoryPath = currentDirectoryPath
        self.environment = environment
        self.now = now
    }
}

public struct HookBridgeOutcome: Sendable, Equatable {
    public let requests: [IPCRequest]
    public let stdoutText: String?

    public init(requests: [IPCRequest] = [], stdoutText: String? = nil) {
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
        let safe = key.map { ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") ? $0 : "_" }
        return stateDir.appendingPathComponent("\(String(safe.prefix(56))).json")
    }

    public static func loadState(
        for key: String,
        brand: BrandKind,
        sessionId: String,
        in stateDir: URL = defaultStateDir
    ) -> HookBridgeSessionState {
        let url = stateURL(for: key, in: stateDir)
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(HookBridgeSessionState.self, from: data) {
            return decoded
        }
        return HookBridgeSessionState(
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
        context: HookBridgeContext = HookBridgeContext()
    ) -> HookBridgeOutcome {
        guard let adapter = AgentAdapterRegistry.adapter(for: brand) else {
            return HookBridgeOutcome()
        }
        let defaultStdout = adapter.defaultStdout

        guard !stdinData.isEmpty,
              let rawEvent = (try? JSONSerialization.jsonObject(with: stdinData)) as? [String: Any] else {
            return HookBridgeOutcome(requests: [], stdoutText: defaultStdout)
        }

        let normalized = adapter.normalizeHook(event: rawEvent, context: context)
        let stdoutText = normalized.stdoutText ?? defaultStdout
        if case .ignore = normalized.event {
            return HookBridgeOutcome(requests: [], stdoutText: stdoutText)
        }

        let sessionId = normalized.sessionId.isEmpty ? "default" : normalized.sessionId
        let stateKey = "\(brand.rawValue)-\(sessionId)"
        var state = loadState(for: stateKey, brand: brand, sessionId: sessionId, in: context.stateDir)

        let workspaceRoot = normalized.workspaceRoot ?? context.currentDirectoryPath
        let homePath = context.homeDir.standardizedFileURL.path
        let normalizedRoot = URL(fileURLWithPath: workspaceRoot).standardizedFileURL.path
        let projectDirName: String? = (normalizedRoot == homePath)
            ? nil
            : URL(fileURLWithPath: normalizedRoot).lastPathComponent
        state.workspaceRoot = normalizedRoot
        if let detectedHost = HostAppKind.detect(environment: context.environment, workspaceRoot: normalizedRoot) {
            state.hostApp = detectedHost
        }

        var emitted: [IPCRequest] = []
        func push(_ req: IPCRequest) {
            emitted.append(req)
        }

        func recordRecent(id: String, action: String, detail: String?, status: StepStatus) {
            let now = context.now
            state.lastAction = action
            state.lastDetail = detail
            var list = state.recentActivities ?? []
            if status == .running || status == .waitingForInput {
                for idx in list.indices where (list[idx].status == .running || list[idx].status == .waitingForInput) && list[idx].id != id {
                    list[idx].status = .succeeded
                }
            }
            if let existing = list.firstIndex(where: { $0.id == id }) {
                list[existing].label = action
                if let detail {
                    list[existing].detail = detail
                }
                list[existing].status = status
                list[existing].timestamp = now
            } else {
                list.append(ActivityEntry(id: id, label: action, detail: detail, status: status, timestamp: now))
                if list.count > WorkflowState.maxActivityLogEntries {
                    list.removeFirst(list.count - WorkflowState.maxActivityLogEntries)
                }
            }
            state.recentActivities = list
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

        func isStaleStop(promptId: String?) -> Bool {
            guard let pid = promptId, let last = state.lastPromptId,
                  !pid.isEmpty, !last.isEmpty else {
                return false
            }
            return pid != last
        }

        func ensureStarted(prompt: String? = nil) -> String {
            if state.started {
                return state.workflowId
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
                subtitle: (projectDirName != nil && projectDirName != title) ? projectDirName : nil,
                icon: "terminal.fill",
                brand: brand,
                mode: .activity,
                accentColor: brand.defaultAccentHex,
                autoDismissSeconds: nil,
                currentAction: currentActionText,
                currentDetail: nil,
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
            if state.workflowId.isEmpty {
                state.workflowId = "\(brand.rawValue)-\(String(sessionId.prefix(16)))"
            }
            if state.initialTitle == nil, let prompt, !prompt.isEmpty {
                state.initialTitle = AgentParsingHelpers.shortText(prompt, limit: 36)
            }
            saveState(state, for: stateKey, in: context.stateDir)

        case .turnStarted(let prompt, let promptId, let onlyIfNotStarted):
            if onlyIfNotStarted && state.started {
                break
            }
            state.turn += 1
            state.workflowId = "\(brand.rawValue)-\(String(sessionId.prefix(16)))"
            state.started = false
            state.stepSeq = 0
            state.lastPromptId = promptId
            state.subagents = state.subagents?.filter { !$0.status.isTerminal }
            _ = ensureStarted(prompt: prompt)
            saveState(state, for: stateKey, in: context.stateDir)

        case .toolStarted(let id, let action, let detail, let prompt):
            let wid = ensureStarted(prompt: prompt)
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
            saveState(state, for: stateKey, in: context.stateDir)

        case .attentionRequested(let entryId, let action, let detail, let kind, let prompt):
            let wid = ensureStarted(prompt: prompt)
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
            recordRecent(id: resolvedId, action: action, detail: detail, status: .waitingForInput)
            saveState(state, for: stateKey, in: context.stateDir)

        case .attentionResolved(let entryId, let action, let detail, let isIdle):
            guard state.started else { break }
            if isIdle {
                push(.finish(workflowId: state.workflowId, message: nil))
                state.started = false
                state.lastTurnFinishedAt = context.now.timeIntervalSince1970
                settleRecent(status: .succeeded, message: nil)
                saveState(state, for: stateKey, in: context.stateDir)
            } else {
                let resolvedId = (entryId?.isEmpty == false) ? entryId! : "attn-\(state.stepSeq)"
                push(.activity(
                    workflowId: state.workflowId,
                    entryId: resolvedId,
                    action: action,
                    detail: detail,
                    status: .succeeded
                ))
                recordRecent(id: resolvedId, action: action, detail: detail, status: .succeeded)
                saveState(state, for: stateKey, in: context.stateDir)
            }

        case .toolFinished(let id, let action, let detail, let failed):
            guard state.started else { break }
            let entryId = (id?.isEmpty == false) ? id! : "tool-\(state.stepSeq)"
            let stepStatus: StepStatus = failed ? .failed : .succeeded
            push(.activity(
                workflowId: state.workflowId,
                entryId: entryId,
                action: action,
                detail: detail,
                status: stepStatus
            ))
            recordRecent(id: entryId, action: action, detail: detail, status: stepStatus)
            saveState(state, for: stateKey, in: context.stateDir)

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
            saveState(state, for: stateKey, in: context.stateDir)

        case .subagentActivity(let subId, let agentType, let label, let action, let detail, let status):
            let wid = ensureStarted()
            push(.subagent(
                workflowId: wid,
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
            saveState(state, for: stateKey, in: context.stateDir)

        case .subagentFinished(let subId, let agentType, let summary, let status):
            guard state.started || (state.subagents?.contains(where: { $0.id == subId }) == true) else { break }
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
            saveState(state, for: stateKey, in: context.stateDir)

        case .turnFinished(let summary, let promptId):
            guard state.started, !isStaleStop(promptId: promptId) else { break }
            push(.finish(workflowId: state.workflowId, message: summary))
            state.started = false
            state.lastTurnFinishedAt = context.now.timeIntervalSince1970
            settleRecent(status: .succeeded, message: summary)
            saveState(state, for: stateKey, in: context.stateDir)

        case .turnFailed(let message, let promptId):
            guard state.started, !isStaleStop(promptId: promptId) else { break }
            push(.fail(workflowId: state.workflowId, message: message))
            state.started = false
            state.lastTurnFinishedAt = context.now.timeIntervalSince1970
            settleRecent(status: .failed, message: message)
            saveState(state, for: stateKey, in: context.stateDir)

        case .turnCancelled(let message, let promptId):
            guard state.started, !isStaleStop(promptId: promptId) else { break }
            push(.cancel(workflowId: state.workflowId, message: message))
            state.started = false
            state.lastTurnFinishedAt = context.now.timeIntervalSince1970
            settleRecent(status: .cancelled, message: message)
            saveState(state, for: stateKey, in: context.stateDir)

        case .ignore:
            break
        }

        return HookBridgeOutcome(requests: emitted, stdoutText: stdoutText)
    }
}
