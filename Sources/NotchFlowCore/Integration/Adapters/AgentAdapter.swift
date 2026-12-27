import Foundation

/// Authoritative real-time signal published by a CLI host runtime outside of push hooks
/// (for example: Antigravity SQLite step `CORTEX_STEP_STATUS_WAITING` or Claude session `status: "idle"`).
///
/// Priority contract against Hook IPC state:
/// - `.none`: Host does not publish an authoritative override; Hook IPC remains sole source of truth.
/// - `.waiting`: Host confirms the active turn is blocked waiting on the user; elevates workflow to `.waitingForInput`.
/// - `.running`: Host confirms the active turn resumed execution (e.g. left SQLite WAITING); recovers `.waitingForInput` -> `.running`.
/// - `.idle(since:)`: Host confirms the session settled at its prompt; settles stuck active/waiting workflows when `since >= updatedAt - 0.5`.
public enum HostLiveSignal: Sendable, Equatable {
    case none
    case running
    case waiting(kind: AttentionKind, action: String?, detail: String?)
    case idle(since: Date)
}

/// Unified, normalized hook event emitted by any `AgentAdapter`.
/// Carries strictly typed payloads — the shared `HookBridgeProcessor` reducer never inspects raw JSON.
public enum NormalizedHookEvent: Sendable, Equatable {
    /// Session metadata warm-up (does not start an active execution round).
    case sessionStarted(prompt: String?)
    /// Starts or restarts a turn on the session workflow.
    /// `onlyIfNotStarted` supports hosts like Antigravity whose `PreInvocation` fires on every model call.
    case turnStarted(prompt: String?, promptId: String?, onlyIfNotStarted: Bool)
    /// Marks a tool invocation as running.
    case toolStarted(id: String?, action: String, detail: String?, prompt: String?)
    /// Marks the active turn as blocked waiting for user input (permission / question / confirmation).
    case attentionRequested(
        entryId: String?,
        action: String,
        detail: String?,
        kind: AttentionKind,
        prompt: String?
    )
    /// Resolves an interactive UI prompt (e.g. Pi `ui_prompt_end`).
    case attentionResolved(entryId: String?, action: String, detail: String?, isIdle: Bool)
    /// Marks a tool invocation as completed (`failed: true` for non-zero exit / error / permission denied).
    case toolFinished(id: String?, action: String, detail: String?, failed: Bool)
    /// Starts or updates a subagent under the parent session workflow.
    case subagentStarted(id: String, agentType: String, label: String?, prompt: String?)
    /// Reports a tool/activity update occurring inside a subagent.
    case subagentActivity(id: String, agentType: String?, label: String?, action: String, detail: String?, status: StepStatus)
    /// Marks a subagent as completed (succeeded / failed / skipped).
    case subagentFinished(id: String, agentType: String?, summary: String?, status: StepStatus)
    /// Completes the active turn successfully.
    case turnFinished(summary: String?, promptId: String?)
    /// Completes the active turn as failed.
    case turnFailed(message: String?, promptId: String?)
    /// Completes the active turn as cancelled/interrupted.
    case turnCancelled(message: String?, promptId: String?)
    /// Event is intentionally ignored (subagent, incompatible harness layer, unrecognized event, etc.).
    case ignore
}

/// Routing and normalization envelope returned by an `AgentAdapter` for a single incoming hook payload.
public struct HookNormalizationResult: Sendable, Equatable {
    public let sessionId: String
    public let workspaceRoot: String?
    /// Only main-session events carry a parent turn identifier.
    public let promptId: String?
    public let event: NormalizedHookEvent
    public let stdoutText: String?

    public init(
        sessionId: String,
        workspaceRoot: String? = nil,
        event: NormalizedHookEvent,
        promptId: String? = nil,
        stdoutText: String? = nil
    ) {
        self.sessionId = sessionId
        self.workspaceRoot = workspaceRoot
        self.event = event
        self.promptId = promptId
        self.stdoutText = stdoutText
    }

    public static func ignored(stdoutText: String? = nil) -> HookNormalizationResult {
        HookNormalizationResult(sessionId: "", workspaceRoot: nil, event: .ignore, stdoutText: stdoutText)
    }
}

/// Process context passed into `AgentAdapter.observeTab(...)` during terminal tab discovery.
public struct AgentProcessObservationContext: Sendable {
    public let pid: pid_t
    public let startTime: Date
    public let cwd: String?
    public let terminalTTY: String?
    public let claimedWorkflowIds: Set<String>
    public let homeDir: URL
    public let stateDir: URL
    public let now: Date

    public init(
        pid: pid_t,
        startTime: Date,
        cwd: String?,
        terminalTTY: String? = nil,
        claimedWorkflowIds: Set<String> = [],
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser,
        stateDir: URL = HookBridgeProcessor.defaultStateDir,
        now: Date = Date()
    ) {
        self.pid = pid
        self.startTime = startTime
        self.cwd = cwd
        self.terminalTTY = terminalTTY
        self.claimedWorkflowIds = claimedWorkflowIds
        self.homeDir = homeDir
        self.stateDir = stateDir
        self.now = now
    }
}

/// Complete discovery snapshot produced by an `AgentAdapter` for an open terminal tab.
public struct AgentTabObservation: Sendable, Equatable {
    public var workflowId: String?
    var nativeSessionID: String?
    public var title: String?
    public var summary: String?
    public var detail: String?
    public var activities: [ActivityEntry]
    public var subagents: [SubagentState]
    public var isActivelyExecuting: Bool
    /// Event time for replayed Hook signals. Fresh host observations leave this nil.
    public var signalAt: Date?
    public var liveSignal: HostLiveSignal
    public var startedAt: Date?
    public var finishedAt: Date?
    public var statusMessage: String?
    public var terminalStatus: WorkflowStatus?

    public init(
        workflowId: String? = nil,
        title: String? = nil,
        summary: String? = nil,
        detail: String? = nil,
        activities: [ActivityEntry] = [],
        subagents: [SubagentState] = [],
        isActivelyExecuting: Bool = false,
        liveSignal: HostLiveSignal = .none,
        startedAt: Date? = nil,
        finishedAt: Date? = nil,
        statusMessage: String? = nil,
        terminalStatus: WorkflowStatus? = nil
    ) {
        self.workflowId = workflowId
        self.title = title
        self.summary = summary
        self.detail = detail
        self.activities = activities
        self.subagents = subagents
        self.isActivelyExecuting = isActivelyExecuting
        self.liveSignal = liveSignal
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.statusMessage = statusMessage
        self.terminalStatus = terminalStatus
    }

    /// Applies cached `HookBridgeSessionState` fields consistently across all adapters.
    public mutating func applyHookState(_ hookState: HookBridgeSessionState, now: Date) {
        isActivelyExecuting = hookState.started
        if title == nil {
            title = hookState.initialTitle
        }
        if let s = hookState.lastTurnStartedAt {
            startedAt = Date(timeIntervalSince1970: s)
            finishedAt = hookState.started
                ? nil
                : (hookState.lastTurnFinishedAt.map { Date(timeIntervalSince1970: $0) } ?? now)
        }
        if let recent = hookState.recentActivities, !recent.isEmpty {
            activities = recent
        }
        if let cachedSubagents = hookState.subagents, !cachedSubagents.isEmpty {
            subagents = cachedSubagents
        }
        if hookState.started, liveSignal == .none,
           hookState.lastStatus == .waitingForInput ||
            (hookState.lastEventAt == nil && hookState.recentActivities?.last?.status == .waitingForInput) {
            signalAt = hookState.lastEventAt.map(Date.init(timeIntervalSince1970:))
                ?? hookState.recentActivities?.last?.timestamp ?? startedAt
            liveSignal = .waiting(kind: hookState.attentionKind ?? .confirmation,
                                  action: hookState.lastAction, detail: hookState.lastDetail)
        }
        if let lastStatus = hookState.lastStatus, lastStatus.isTerminal, !hookState.started {
            terminalStatus = lastStatus
        }
        if let msg = hookState.lastMessage?.trimmingCharacters(in: .whitespacesAndNewlines), !msg.isEmpty {
            statusMessage = msg
        }
        if hookState.started {
            if let act = hookState.lastAction, !act.isEmpty {
                summary = act
                detail = hookState.lastDetail
            }
        } else if let msg = statusMessage {
            summary = msg
            if let lastAct = hookState.lastAction, !lastAct.isEmpty, lastAct != msg {
                detail = hookState.lastDetail ?? lastAct
            } else {
                detail = (hookState.lastDetail != msg) ? hookState.lastDetail : nil
            }
        } else if summary == nil, let act = hookState.lastAction, !act.isEmpty {
            summary = act
            detail = hookState.lastDetail
        }
    }
}

/// Canonical per-brand integration contract isolating all host-specific quirks behind one boundary.
public protocol AgentAdapter: Sendable {
    var brand: BrandKind { get }

    /// Optional unconditional stdout text required by the host CLI even when ignoring/failing stdin
    /// (e.g. Antigravity strict protojson requires `{}\n`).
    var defaultStdout: String? { get }

    /// Translates a raw host hook JSON dictionary into NotchFlow's strongly typed `NormalizedHookEvent`.
    func normalizeHook(event: [String: Any], context: HookBridgeContext) -> HookNormalizationResult

    /// Resolves a native human-readable session title from host storage when available (e.g. Grok meta.json / Claude sessions).
    func resolveNativeSessionTitle(sessionId: String, homeDir: URL) -> String?

    /// Returns PIDs known to belong to this host CLI from host session registries (used to identify wrapped runtimes like `node`).
    func knownSessionPids(homeDir: URL) -> Set<pid_t>

    /// Prepare shared metadata once for all terminals in a full scan.
    func preparedForScan(homeDir: URL) -> any AgentAdapter

    /// Returns true if the given PID belongs to an internal background/spare worker that must be excluded from visible terminal tabs.
    func isBackgroundWorker(pid: pid_t, homeDir: URL) -> Bool

    /// Produces a complete `AgentTabObservation` for an open terminal tab running this agent.
    func observeTab(context: AgentProcessObservationContext) -> AgentTabObservation

    /// Stat-only fingerprint entries emitted ONLY when at least one active process of this brand exists on the machine.
    /// Entries are automatically prefixed with `"agent:"` by `AgentAdapterRegistry`.
    func watchFingerprint(homeDir: URL) -> [String]
    /// Use exact matches from the last full scan if available. Empty means the
    /// caller lacks a complete mapping and the adapter must use its fallback.
    func watchFingerprint(homeDir: URL, activeSessionIDs: Set<String>) -> [String]

    /// Fast heuristic on kernel `p_comm` (no `KERN_PROCARGS2` syscall) used during `quickTabFingerprint`
    /// to determine whether an active terminal process may belong to this brand.
    func matchesProcessComm(_ commLower: String) -> Bool
}

public extension AgentAdapter {
    var defaultStdout: String? { nil }
    func resolveNativeSessionTitle(sessionId: String, homeDir: URL) -> String? { nil }
    func preparedForScan(homeDir: URL) -> any AgentAdapter { self }
    func knownSessionPids(homeDir: URL) -> Set<pid_t> { [] }
    func isBackgroundWorker(pid: pid_t, homeDir: URL) -> Bool { false }
    func watchFingerprint(homeDir: URL) -> [String] { [] }
    func watchFingerprint(homeDir: URL, activeSessionIDs: Set<String>) -> [String] {
        watchFingerprint(homeDir: homeDir)
    }
    func matchesProcessComm(_ commLower: String) -> Bool {
        if commLower.utf8.contains(where: { "/ \t=".utf8.contains($0) }) {
            return BrandKind.detect(fromCommand: commLower) == brand
        }
        return BrandKind.detect(executable: commLower) == brand
    }
}

/// Context injected into `NativeHookInstallable` methods so hook detection, installation,
/// and uninstallation remain fully testable against isolated temporary directories.
public struct IntegrationInstallContext: Sendable {
    public let homeDir: URL
    public let hookCommandPath: String

    public init(
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser,
        hookCommandPath: String
    ) {
        self.homeDir = homeDir
        self.hookCommandPath = hookCommandPath
    }
}

/// Optional capability implemented by `AgentAdapter`s that provide a native CLI hook or extension.
/// Keeps hook installation templates, verification checks, and cleanup co-located with the adapter's
/// runtime parser so hook schema and runtime parsing evolve together in one file.
public protocol NativeHookInstallable: Sendable {
    var integrationTarget: IntegrationTarget { get }
    func hookConfigPath(in homeDir: URL) -> String
    func checkIntegration(context: IntegrationInstallContext) -> IntegrationStatusItem
    func installIntegration(context: IntegrationInstallContext) throws -> String
    func uninstallIntegration(context: IntegrationInstallContext) throws -> String
}

/// Central registry of per-brand adapters. Brands without a dedicated adapter (e.g. `node`, `go`, `rust`, `terminal`)
/// cleanly return `nil` and fall back to generic terminal discovery.
public enum AgentAdapterRegistry {
    public static let allAdapters: [any AgentAdapter] = [
        PiAdapter(),
        AntigravityAdapter(),
        CodexAdapter(),
        GrokAdapter(),
        DeepSeekAdapter(),
        ClaudeAdapter()
    ]

    public static func adapter(for brand: BrandKind) -> (any AgentAdapter)? {
        allAdapters.first(where: { $0.brand == brand })
    }

    public static func hookInstaller(for target: IntegrationTarget) -> (any NativeHookInstallable)? {
        if target == .grokDesktop { return GrokDesktopIntegration() }
        for adapter in allAdapters {
            if let installer = adapter as? any NativeHookInstallable,
               installer.integrationTarget == target {
                return installer
            }
        }
        return nil
    }

    /// Infers which registered adapter brands may be active from kernel `p_comm` values of live
    /// terminal processes, enabling zero-I/O short-circuiting for idle brands.
    public static func activeBrands(forProcessComms comms: some Sequence<String>) -> Set<BrandKind> {
        var result: Set<BrandKind> = []
        var checked = Set<String>()
        for rawComm in comms {
            let low = rawComm.lowercased()
            guard checked.insert(low).inserted else { continue }
            for adapter in allAdapters where !result.contains(adapter.brand) {
                if adapter.matchesProcessComm(low) {
                    result.insert(adapter.brand)
                }
            }
            if result.count == allAdapters.count { break }
        }
        return result
    }

    /// Collects stat-only watch fingerprints ONLY for brands that currently have at least one active process,
    /// avoiding linear directory-scan overhead while idle.
    public static func watchFingerprints(
        activeBrands: Set<BrandKind>,
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser,
        activeSessionIDs: [BrandKind: Set<String>] = [:]
    ) -> [String] {
        guard !activeBrands.isEmpty else { return [] }
        var result: [String] = []
        for adapter in allAdapters where activeBrands.contains(adapter.brand) {
            let entries = adapter.watchFingerprint(homeDir: homeDir, activeSessionIDs: activeSessionIDs[adapter.brand] ?? [])
            for entry in entries {
                result.append("agent:\(adapter.brand.rawValue):\(entry)")
            }
        }
        return result
    }

    /// Returns true if the workflow ID uses any registered adapter's `<brand>-` prefix.
    public static func isAdapterWorkflowId(_ id: String) -> Bool {
        allAdapters.contains(where: { id.hasPrefix("\($0.brand.rawValue)-") })
    }
}
