import CryptoKit
import Foundation

public enum HostAppKind: String, Codable, Sendable, Equatable, CaseIterable {
    case orca
    case chatgpt
    case grokBuild
    case antigravityApp
    case antigravityIDE
    case deepseekHarness
    case cursor
    case vscode
    case windsurf
    case zed

    public var displayName: String {
        switch self {
        case .orca: return "Orca"
        case .chatgpt: return "ChatGPT"
        case .grokBuild: return "Grok Build"
        case .antigravityApp: return "Antigravity"
        case .antigravityIDE: return "Antigravity IDE"
        case .deepseekHarness: return "DeepSeek Harness"
        case .cursor: return "Cursor"
        case .vscode: return "VS Code"
        case .windsurf: return "Windsurf"
        case .zed: return "Zed"
        }
    }

    public var bundleIdentifiers: [String] {
        switch self {
        case .orca: return ["com.stablyai.orca"]
        case .chatgpt: return ["com.openai.codex", "com.openai.chat"]
        case .grokBuild: return ["com.todesktop.230313mzl4w4u92"]
        case .antigravityApp, .antigravityIDE, .deepseekHarness:
            return Self.desktopBundles[self] ?? []
        case .cursor: return ["com.todesktop.230313mzl4w4u92"]
        case .vscode: return ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders"]
        case .windsurf: return ["com.exafunction.windsurf"]
        case .zed: return ["dev.zed.Zed", "dev.zed.Zed-Preview"]
        }
    }

    public var appPaths: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        switch self {
        case .chatgpt, .grokBuild, .antigravityApp, .antigravityIDE, .deepseekHarness:
            return ["/Applications/\(displayName).app", "\(home)/Applications/\(displayName).app"]
        case .orca:
            return ["/Applications/Orca.app", "\(home)/Applications/Orca.app"]
        case .cursor:
            return ["/Applications/Cursor.app", "\(home)/Applications/Cursor.app"]
        case .vscode:
            return ["/Applications/Visual Studio Code.app", "\(home)/Applications/Visual Studio Code.app"]
        case .windsurf:
            return ["/Applications/Windsurf.app", "\(home)/Applications/Windsurf.app"]
        case .zed:
            return ["/Applications/Zed.app", "\(home)/Applications/Zed.app"]
        }
    }

    public var isInstalledOnSystem: Bool {
        let fm = FileManager.default
        return appPaths.contains { fm.fileExists(atPath: $0) }
    }

    public var groupKey: String {
        "ade-\(rawValue)"
    }

    public static func detect(environment: [String: String], workspaceRoot: String? = nil) -> HostAppKind? {
        if environment["ORCA_PANE_KEY"] != nil
            || environment["ORCA_AGENT_PANE"] != nil
            || environment["ORCA_CLI_COMMAND"] != nil
            || environment["ORCA_AGENT_HOOK_ENDPOINT"] != nil
            || environment["ORCA_NODE_OPTIONS"] != nil
            || (environment["PATH"]?.contains("/Orca.app/") == true)
            || (workspaceRoot?.contains("/.orca/") == true) {
            return .orca
        }
        if let bundle = environment["__CFBundleIdentifier"] {
            if bundle == "com.todesktop.230313mzl4w4u92" {
                if grokBuild.isInstalledOnSystem && !cursor.isInstalledOnSystem { return .grokBuild }
                if !grokBuild.isInstalledOnSystem { return .cursor }
            } else if let host = allCases.first(where: { $0.bundleIdentifiers.contains(bundle) }) {
                return host
            }
        }
        let termProgram = (environment["TERM_PROGRAM"] ?? "").lowercased()
        if termProgram == "cursor" || (environment["CURSOR_VERSION"] != nil && environment["CURSOR_PROJECT_DIR"] != nil) {
            return .cursor
        }
        if termProgram == "windsurf" {
            return .windsurf
        }
        if termProgram == "vscode" || environment["VSCODE_IPC_HOOK_CLI"] != nil {
            return .vscode
        }
        if termProgram == "zed" || environment["ZED_TERM"] != nil {
            return .zed
        }
        return nil
    }
}

public enum BrandKind: String, Codable, Sendable, Equatable, CaseIterable {
    case claude
    case grok
    case codex
    case antigravity
    case pi
    case deepseek
    case node
    case go
    case rust
    case terminal

    public var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .grok: return "Grok Build"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        case .pi: return "Pi"
        case .deepseek: return "DeepSeek"
        case .node: return "Node.js"
        case .go: return "Go"
        case .rust: return "Rust"
        case .terminal: return "Terminal"
        }
    }

    public var svgFileName: String {
        switch self {
        case .claude: return "claude-code"
        case .grok: return "grok-build"
        case .codex: return "codex"
        case .antigravity: return "antigravity"
        case .pi: return "pi"
        case .deepseek: return "deepseek"
        case .node: return "node"
        case .go: return "go"
        case .rust: return "rust"
        case .terminal: return "terminal"
        }
    }

    public var defaultAccentHex: String {
        switch self {
        case .claude: return "#D97757"
        case .grok: return "#F5F5F7"
        case .codex: return "#34D399"
        case .antigravity: return "#3186FF"
        case .pi: return "#F09082"
        case .deepseek: return "#4D6BFE"
        case .node: return "#5FA04E"
        case .go: return "#00ADD8"
        case .rust: return "#F5A623"
        case .terminal: return "#38BDF8"
        }
    }

    public var isAIAgent: Bool {
        switch self {
        case .claude, .grok, .codex, .antigravity, .pi, .deepseek:
            return true
        case .node, .go, .rust, .terminal:
            return false
        }
    }

    public static func detect(fromCommand command: String) -> BrandKind? {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Strip leading env assignments like FOO=bar BAR=baz
        let tokens = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        var idx = 0
        while idx < tokens.count && tokens[idx].contains("=") && !tokens[idx].hasPrefix("-") {
            idx += 1
        }
        guard idx < tokens.count else { return nil }
        let token = tokens[idx]
        let executable = token.contains("/") ? URL(fileURLWithPath: token).lastPathComponent : token
        return detect(executable: executable.lowercased())
    }

    /// Kernel process names are already bare executable names.
    static func detect(executable: String) -> BrandKind? {
        if executable == "claude" || executable == "claude-code" {
            return .claude
        }
        if executable == "grok" || executable == "grok-build" {
            return .grok
        }
        if executable == "codex" || executable == "codex-cli" {
            return .codex
        }
        if executable == "antigravity" || executable == "agy" || executable == "antigravity-cli" {
            return .antigravity
        }
        if executable == "pi" || executable == "pi-agent" {
            return .pi
        }
        if ["deepseek", "deepseek-cli", "dsh", "deepseek-harness"].contains(executable) {
            return .deepseek
        }
        if ["node", "npm", "pnpm", "yarn", "npx", "tsx", "ts-node", "bun", "vite", "next", "nuxt", "vitest", "jest"].contains(executable) {
            return .node
        }
        if ["go", "gofmt", "golangci-lint", "dlv"].contains(executable) {
            return .go
        }
        if ["cargo", "rustc", "rustup", "rustfmt", "clippy-driver"].contains(executable) {
            return .rust
        }
        return nil
    }
}

public enum TaskMode: String, Codable, Sendable, Equatable {
    case structured
    case activity
}

public enum StepStatus: String, Codable, Sendable, Equatable {
    case pending
    case running
    case waitingForInput
    case succeeded
    case failed
    case skipped

    public var isTerminal: Bool {
        switch self {
        case .succeeded, .failed, .skipped:
            return true
        case .pending, .running, .waitingForInput:
            return false
        }
    }
}

public enum WorkflowStatus: String, Codable, Sendable, Equatable {
    case running
    case waitingForInput
    case succeeded
    case failed
    case cancelled

    public var isTerminal: Bool {
        self != .running && self != .waitingForInput
    }

    public var needsUserAttention: Bool {
        self == .waitingForInput
    }

    /// Lower values appear earlier in limited-width tab strips so active/urgent tasks
    /// are never hidden behind `+N` overflow.
    public var displaySortPriority: Int {
        switch self {
        case .waitingForInput: return 0
        case .running: return 1
        case .failed: return 2
        case .succeeded: return 3
        case .cancelled: return 4
        }
    }

    /// Priority order for compact-mode overlapping logo stack & lead indicator:
    /// waitingForInput (0) > failed (1) > running (2) > succeeded (3) > cancelled (4).
    public var compactStackPriority: Int {
        switch self {
        case .failed: return 1
        case .waitingForInput: return 0
        case .running: return 2
        case .succeeded: return 3
        case .cancelled: return 4
        }
    }
}

public enum AttentionKind: String, Codable, Sendable, Equatable {
    case permission
    case question
    case confirmation
}

public struct SubagentState: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public var agentType: String
    public var label: String
    public var status: StepStatus
    public var currentAction: String?
    public var currentDetail: String?
    public var startedAt: Date
    public var updatedAt: Date
    public var finishedAt: Date?

    public init(
        id: String,
        agentType: String,
        label: String,
        status: StepStatus = .running,
        currentAction: String? = nil,
        currentDetail: String? = nil,
        startedAt: Date = Date(),
        updatedAt: Date = Date(),
        finishedAt: Date? = nil
    ) {
        self.id = id
        self.agentType = agentType
        self.label = label
        self.status = status
        self.currentAction = currentAction
        self.currentDetail = currentDetail
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.finishedAt = finishedAt
    }

    public func elapsedDuration(at now: Date) -> TimeInterval {
        let end = finishedAt ?? now
        return max(0, end.timeIntervalSince(startedAt))
    }
}

public struct ActivityEntry: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public var label: String
    public var detail: String?
    public var status: StepStatus
    public var timestamp: Date

    public init(
        id: String = UUID().uuidString,
        label: String,
        detail: String? = nil,
        status: StepStatus = .running,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.label = label
        self.detail = detail
        self.status = status
        self.timestamp = timestamp
    }
}

/// Keep correlation independent of the short, optionally redacted activity log.
/// A different ID alone isn't sufficient: some v2 sources use different IDs for
/// requests and answers. Only a known, earlier tool can be ruled out as the answer.
enum TurnTools {
    // Do not retain a history of raw tool IDs in private session snapshots.
    private static func key(_ id: String) -> Data {
        Data(SHA256.hash(data: Data(id.utf8)))
    }

    static func remember(_ id: String?, in ids: inout [Data]?) {
        guard let id, !id.isEmpty else { return }
        let value = key(id)
        if ids == nil { ids = [] }
        ids?.removeAll { $0 == value }
        ids?.append(value)
        if let count = ids?.count, count > 64 { ids?.removeFirst(count - 64) }
    }

    static func isEarlierResult(_ id: String?, pending: String?, known: [Data]?) -> Bool {
        guard let id, let pending, id != pending, let known else { return false }
        // v2 bridges synthesize a row number for anonymous notifications.
        if pending.hasPrefix("attn-"), Int(pending.dropFirst(5)) != nil { return false }
        return known.contains(key(id)) && known.contains(key(pending))
    }
}

extension Array where Element == ActivityEntry {
    /// Cache and in-memory history must settle the same entries. A late result
    /// only amends its existing row, never evicting the current prompt.
    mutating func record(_ entry: ActivityEntry, historyOnly: Bool = false) {
        if !historyOnly {
            for i in indices where self[i].id != entry.id {
                if self[i].status == .waitingForInput ||
                    (self[i].status == .running && !entry.status.isTerminal) {
                    self[i].status = .succeeded
                }
            }
        }
        if let i = firstIndex(where: { $0.id == entry.id }) {
            var updated = entry
            updated.detail = entry.detail ?? self[i].detail
            self[i] = updated
        } else if !historyOnly {
            append(entry)
            if count > WorkflowState.maxActivityLogEntries {
                removeFirst(count - WorkflowState.maxActivityLogEntries)
            }
        }
    }
}

public struct WorkflowStepDefinition: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var detail: String?
    public var icon: String?
    public var weight: Double?
    public var status: StepStatus?
    public var progress: Double?

    public init(
        id: String,
        title: String,
        detail: String? = nil,
        icon: String? = nil,
        weight: Double? = nil,
        status: StepStatus? = nil,
        progress: Double? = nil
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.icon = icon
        self.weight = weight
        self.status = status
        self.progress = progress
    }
}

public struct WorkflowDefinition: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var subtitle: String?
    public var icon: String?
    public var brand: BrandKind?
    public var mode: TaskMode?
    public var accentColor: String?
    public var autoDismissSeconds: Double?
    public var currentAction: String?
    public var currentDetail: String?
    public var isNativeHook: Bool?
    public var hostApp: HostAppKind?
    public var steps: [WorkflowStepDefinition]

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        icon: String? = nil,
        brand: BrandKind? = nil,
        mode: TaskMode? = nil,
        accentColor: String? = nil,
        autoDismissSeconds: Double? = nil,
        currentAction: String? = nil,
        currentDetail: String? = nil,
        isNativeHook: Bool? = nil,
        hostApp: HostAppKind? = nil,
        steps: [WorkflowStepDefinition] = []
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.brand = brand
        self.mode = mode
        self.accentColor = accentColor
        self.autoDismissSeconds = autoDismissSeconds
        self.currentAction = currentAction
        self.currentDetail = currentDetail
        self.isNativeHook = isNativeHook
        self.hostApp = hostApp
        self.steps = steps
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, subtitle, icon, brand, mode, accentColor, autoDismissSeconds
        case currentAction, currentDetail, isNativeHook, hostApp, steps
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.title = try c.decode(String.self, forKey: .title)
        self.subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle)
        self.icon = try c.decodeIfPresent(String.self, forKey: .icon)
        self.brand = try c.decodeIfPresent(BrandKind.self, forKey: .brand)
        self.mode = try c.decodeIfPresent(TaskMode.self, forKey: .mode)
        self.accentColor = try c.decodeIfPresent(String.self, forKey: .accentColor)
        self.autoDismissSeconds = try c.decodeIfPresent(Double.self, forKey: .autoDismissSeconds)
        self.currentAction = try c.decodeIfPresent(String.self, forKey: .currentAction)
        self.currentDetail = try c.decodeIfPresent(String.self, forKey: .currentDetail)
        self.isNativeHook = try c.decodeIfPresent(Bool.self, forKey: .isNativeHook)
        self.hostApp = try c.decodeIfPresent(HostAppKind.self, forKey: .hostApp)
        self.steps = try c.decodeIfPresent([WorkflowStepDefinition].self, forKey: .steps) ?? []
    }
}

public struct WorkflowStepState: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public var title: String
    public var detail: String?
    public var icon: String?
    public var weight: Double
    public var status: StepStatus
    public var progress: Double?
    public var startedAt: Date?
    public var finishedAt: Date?

    public init(
        id: String,
        title: String,
        detail: String? = nil,
        icon: String? = nil,
        weight: Double = 1.0,
        status: StepStatus = .pending,
        progress: Double? = nil,
        startedAt: Date? = nil,
        finishedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.icon = icon
        self.weight = max(0.01, weight)
        self.status = status
        self.progress = progress.map { Self.clampProgress($0) }
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }

    public init(from definition: WorkflowStepDefinition, now: Date) {
        let initialStatus = definition.status ?? .pending
        let clampedProgress = definition.progress.map { Self.clampProgress($0) }
        self.id = definition.id
        self.title = definition.title
        self.detail = definition.detail
        self.icon = definition.icon
        self.weight = max(0.01, definition.weight ?? 1.0)
        self.status = initialStatus
        self.progress = clampedProgress
        self.startedAt = initialStatus == .pending ? nil : now
        self.finishedAt = initialStatus.isTerminal ? now : nil
    }

    public var effectiveProgress: Double {
        switch status {
        case .pending:
            return 0.0
        case .running, .waitingForInput:
            return progress ?? 0
        case .succeeded, .skipped:
            return 1.0
        case .failed:
            return progress ?? 1.0
        }
    }

    public func duration(at now: Date) -> TimeInterval? {
        guard let startedAt else { return nil }
        let end = finishedAt ?? now
        return max(0, end.timeIntervalSince(startedAt))
    }

    public static func clampProgress(_ value: Double) -> Double {
        min(1.0, max(0.0, value))
    }
}

public struct WorkflowState: Identifiable, Codable, Sendable, Equatable {
    public static let maxActivityLogEntries = 8
    public static let maxSubagents = 8

    public let id: String
    public var title: String
    public var subtitle: String?
    public var icon: String
    public var brand: BrandKind?
    public var mode: TaskMode
    public var accentColorHex: String?
    public var autoDismissSeconds: Double?
    public var status: WorkflowStatus
    public var attentionKind: AttentionKind?
    public var statusMessage: String?
    public var currentAction: String?
    public var currentDetail: String?
    public var activityLog: [ActivityEntry]
    private var turnToolIDs: [Data]?
    public var subagents: [SubagentState]
    public var steps: [WorkflowStepState]
    public var startedAt: Date
    public var updatedAt: Date
    public var finishedAt: Date?
    /// Terminal / ADE host metadata for multi-window grouping & jump-to-app/tab.
    public var isNativeHook: Bool?
    public var hostApp: HostAppKind?
    public var terminalApp: TerminalAppKind?
    public var terminalTTY: String?
    public var terminalWindowId: String?
    public var terminalWindowTitle: String?
    public var terminalWindowIndex: Int?
    public var terminalTabIndex: Int?
    public var isInFocusedWindow: Bool?

    /// Stable group key for two-level window/host grouping (`terminalWindowId`, ADE host key, or `"other"`).
    public var windowGroupKey: String {
        if let terminalWindowId, !terminalWindowId.isEmpty {
            return terminalWindowId
        }
        if let hostApp {
            return hostApp.groupKey
        }
        return "other"
    }

    // Workflow files and IPC can supply arbitrary numbers. Bound them before
    // converting an interval to the nanosecond deadline used by Task.sleep.
    static let maximumDismissInterval = Double(UInt64.max / 1_000_000_000)

    private static func dismissalInterval(_ seconds: Double) -> Double? {
        seconds > 0 && seconds <= maximumDismissInterval ? seconds : nil
    }

    public init(from definition: WorkflowDefinition, now: Date = Date()) {
        let inferredMode: TaskMode = definition.mode ?? (definition.steps.isEmpty ? .activity : .structured)
        self.id = definition.id
        self.title = definition.title
        self.subtitle = definition.subtitle
        self.icon = definition.icon ?? "bolt.horizontal.circle.fill"
        self.brand = definition.brand
        self.mode = inferredMode
        self.accentColorHex = definition.accentColor ?? definition.brand?.defaultAccentHex
        self.autoDismissSeconds = definition.autoDismissSeconds.flatMap(Self.dismissalInterval)
        self.status = .running
        self.attentionKind = nil
        self.statusMessage = nil
        self.currentAction = definition.currentAction
        self.currentDetail = definition.currentDetail
        if let action = definition.currentAction, !action.isEmpty {
            self.activityLog = [
                ActivityEntry(
                    id: "init-\(Int(now.timeIntervalSince1970 * 1000))",
                    label: action,
                    detail: definition.currentDetail,
                    status: .running,
                    timestamp: now
                )
            ]
        } else {
            self.activityLog = []
        }
        self.subagents = []
        self.steps = definition.steps.map { WorkflowStepState(from: $0, now: now) }
        self.startedAt = now
        self.updatedAt = now
        self.finishedAt = nil
        self.isNativeHook = definition.isNativeHook
        self.hostApp = definition.hostApp
        reconcileStepAttention()
    }

    public var activeSubagents: [SubagentState] {
        subagents.filter { !$0.status.isTerminal }
    }

    public var activeSubagentCount: Int {
        activeSubagents.count
    }

    public var isActivityMode: Bool {
        mode == .activity || steps.isEmpty
    }

    public var overallProgress: Double {
        if status == .succeeded {
            return 1.0
        }
        guard !steps.isEmpty else {
            return status.isTerminal ? 1.0 : 0.0
        }
        let totalWeight = steps.reduce(0.0) { $0 + $1.weight }
        guard totalWeight > 0 else { return 0.0 }
        let completedWeight = steps.reduce(0.0) { $0 + ($1.weight * $1.effectiveProgress) }
        return min(1.0, max(0.0, completedWeight / totalWeight))
    }

    public var completedStepCount: Int {
        steps.filter { $0.status == .succeeded || $0.status == .skipped }.count
    }

    public var currentStep: WorkflowStepState? {
        if let waiting = steps.first(where: { $0.status == .waitingForInput }) {
            return waiting
        }
        if let running = steps.first(where: { $0.status == .running }) {
            return running
        }
        if let failed = steps.last(where: { $0.status == .failed }) {
            return failed
        }
        if let pending = steps.first(where: { $0.status == .pending }) {
            return pending
        }
        return steps.last
    }

    public var currentStepIndexDisplay: String {
        guard !steps.isEmpty else { return "0/0" }
        if status == .succeeded {
            return "\(steps.count)/\(steps.count)"
        }
        if let idx = steps.firstIndex(where: { $0.status == .waitingForInput })
            ?? steps.firstIndex(where: { $0.status == .running }) {
            return "\(idx + 1)/\(steps.count)"
        }
        return "\(completedStepCount)/\(steps.count)"
    }

    public var tabDisplayTitle: String {
        guard let brand else { return title }
        let prefix = "\(brand.displayName) · "
        if title.hasPrefix(prefix) {
            let stripped = String(title.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !stripped.isEmpty {
                return stripped
            }
        }
        return title
    }

    public var liveActionTitle: String {
        if status == .waitingForInput, let step = steps.first(where: { $0.status == .waitingForInput }) {
            return step.title
        }
        if let currentAction, !currentAction.isEmpty {
            return currentAction
        }
        if let step = currentStep {
            return step.title
        }
        return title
    }

    public var liveActionDetail: String? {
        if status == .waitingForInput, let step = steps.first(where: { $0.status == .waitingForInput }) {
            return step.detail
        }
        if let currentDetail, !currentDetail.isEmpty {
            return currentDetail
        }
        return currentStep?.detail ?? statusMessage ?? subtitle
    }

    public func elapsedDuration(at now: Date) -> TimeInterval {
        let end = finishedAt ?? now
        return max(0, end.timeIntervalSince(startedAt))
    }

    public mutating func applyDefinitionUpdate(_ definition: WorkflowDefinition, now: Date) {
        self.title = definition.title
        self.subtitle = definition.subtitle
        if let icon = definition.icon {
            self.icon = icon
        }
        if let brand = definition.brand {
            self.brand = brand
        }
        if let mode = definition.mode {
            self.mode = mode
        }
        if let accent = definition.accentColor {
            self.accentColorHex = accent
        }
        if let dismiss = definition.autoDismissSeconds {
            self.autoDismissSeconds = Self.dismissalInterval(dismiss)
        }
        if let isNativeHook = definition.isNativeHook { self.isNativeHook = isNativeHook }
        if let hostApp = definition.hostApp {
            self.hostApp = hostApp
        }
        // Reset turn timer for the new execution round on the same workflow/session tab
        self.startedAt = now
        self.turnToolIDs = nil
        self.status = .running
        self.attentionKind = nil
        self.statusMessage = nil
        self.finishedAt = nil
        self.updatedAt = now
        // Drop finished subagents from earlier turns while keeping any still-running background subagents
        self.subagents.removeAll { $0.status.isTerminal }
        for idx in activityLog.indices where activityLog[idx].status == .running || activityLog[idx].status == .waitingForInput {
            activityLog[idx].status = .succeeded
        }
        self.currentAction = definition.currentAction
        self.currentDetail = definition.currentDetail
        if let action = definition.currentAction, !action.isEmpty {
            activityLog.append(
                ActivityEntry(
                    id: "round-\(Int(now.timeIntervalSince1970 * 1000))-\(activityLog.count)",
                    label: action,
                    detail: definition.currentDetail,
                    status: .running,
                    timestamp: now
                )
            )
            if activityLog.count > Self.maxActivityLogEntries {
                activityLog.removeFirst(activityLog.count - Self.maxActivityLogEntries)
            }
        }
        self.steps = definition.steps.map { WorkflowStepState(from: $0, now: now) }
        reconcileStepAttention()
    }

    mutating func restoreActivities(_ activities: [ActivityEntry], since turnStart: Date) {
        activityLog = Array(activities.suffix(Self.maxActivityLogEntries))
        for entry in activityLog where entry.timestamp >= turnStart {
            TurnTools.remember(entry.id, in: &turnToolIDs)
        }
    }

    public mutating func recordActivity(
        entryId: String?,
        action: String,
        detail: String?,
        status: StepStatus = .running,
        attentionKind: AttentionKind? = nil,
        now: Date
    ) {
        guard !self.status.isTerminal else { return }
        let entry = ActivityEntry(
            id: entryId ?? "act-\(Int(now.timeIntervalSince1970 * 1000))-\(activityLog.count)",
            label: action, detail: detail, status: status, timestamp: now
        )
        if status.isTerminal, self.status == .waitingForInput,
           TurnTools.isEarlierResult(entryId, pending: activityLog.last(where: { $0.status == .waitingForInput })?.id,
                                     known: turnToolIDs) {
            activityLog.record(entry, historyOnly: true)
            return
        }
        if status == .running || status == .waitingForInput {
            TurnTools.remember(entryId, in: &turnToolIDs)
        }
        activityLog.record(entry)
        self.currentAction = action
        self.currentDetail = detail

        if status == .waitingForInput {
            self.status = .waitingForInput
            self.attentionKind = attentionKind ?? .confirmation
            self.finishedAt = nil
        } else if self.status == .waitingForInput {
            self.status = .running
            self.attentionKind = nil
        }
        if !steps.isEmpty { reconcileStepAttention() }
        updatedAt = now
    }

    @discardableResult
    public mutating func updateStep(
        stepId: String,
        status: StepStatus?,
        progress: Double?,
        detail: String?,
        title: String?,
        now: Date
    ) -> Bool {
        guard let index = steps.firstIndex(where: { $0.id == stepId }) else {
            return false
        }

        if let title {
            steps[index].title = title
        }
        if let detail {
            steps[index].detail = detail
        }
        if let progress {
            steps[index].progress = WorkflowStepState.clampProgress(progress)
        }
        if let status {
            let restarting = steps[index].status.isTerminal && (status == .running || status == .waitingForInput)
            steps[index].status = status
            switch status {
            case .pending:
                steps[index].startedAt = nil
                steps[index].finishedAt = nil
                if progress == nil {
                    steps[index].progress = nil
                }
            case .running, .waitingForInput:
                if restarting, progress == nil { steps[index].progress = nil }
                if restarting || steps[index].startedAt == nil {
                    steps[index].startedAt = now
                }
                steps[index].finishedAt = nil
            case .succeeded, .skipped:
                if steps[index].startedAt == nil {
                    steps[index].startedAt = now
                }
                steps[index].finishedAt = now
                steps[index].progress = 1.0
            case .failed:
                if steps[index].startedAt == nil {
                    steps[index].startedAt = now
                }
                steps[index].finishedAt = now
            }
        } else if progress != nil && steps[index].status == .pending {
            steps[index].status = .running
            steps[index].startedAt = now
        }

        if status != nil { reconcileStepAttention() }
        updatedAt = now
        return true
    }

    private mutating func reconcileStepAttention() {
        guard !status.isTerminal else { return }
        if steps.contains(where: { $0.status == .waitingForInput }) ||
            activityLog.contains(where: { $0.status == .waitingForInput }) {
            status = .waitingForInput
            attentionKind = attentionKind ?? .confirmation
        } else if status == .waitingForInput {
            status = .running
            attentionKind = nil
        }
    }

    public mutating func upsertSteps(_ definitions: [WorkflowStepDefinition], now: Date) {
        for def in definitions {
            if let idx = steps.firstIndex(where: { $0.id == def.id }) {
                steps[idx].title = def.title
                if let detail = def.detail {
                    steps[idx].detail = detail
                }
                if let icon = def.icon {
                    steps[idx].icon = icon
                }
                if let weight = def.weight {
                    steps[idx].weight = max(0.01, weight)
                }
                if let status = def.status {
                    _ = updateStep(
                        stepId: def.id,
                        status: status,
                        progress: def.progress,
                        detail: nil,
                        title: nil,
                        now: now
                    )
                } else if let progress = def.progress {
                    steps[idx].progress = WorkflowStepState.clampProgress(progress)
                }
            } else {
                steps.append(WorkflowStepState(from: def, now: now))
            }
        }
        reconcileStepAttention()
        updatedAt = now
    }

    public mutating func upsertSubagent(
        subagentId: String,
        agentType: String?,
        label: String?,
        action: String?,
        detail: String?,
        status: StepStatus,
        now: Date
    ) {
        guard !self.status.isTerminal else { return }
        let resolvedType = (agentType?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? agentType!.trimmingCharacters(in: .whitespacesAndNewlines)
            : "subagent"
        let resolvedLabel = (label?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? label!.trimmingCharacters(in: .whitespacesAndNewlines)
            : resolvedType

        if let idx = subagents.firstIndex(where: { $0.id == subagentId }) {
            guard !subagents[idx].status.isTerminal, now >= subagents[idx].updatedAt else { return }
            if let agentType, !agentType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                subagents[idx].agentType = resolvedType
            }
            if let label, !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                subagents[idx].label = resolvedLabel
            }
            if let action, !action.isEmpty {
                subagents[idx].currentAction = action
            }
            if let detail {
                subagents[idx].currentDetail = detail
            } else if status.isTerminal && action != nil {
                subagents[idx].currentDetail = nil
            }
            subagents[idx].status = status
            subagents[idx].updatedAt = now
            if status.isTerminal {
                subagents[idx].finishedAt = subagents[idx].finishedAt ?? now
            } else {
                subagents[idx].finishedAt = nil
            }
        } else {
            let entry = SubagentState(
                id: subagentId,
                agentType: resolvedType,
                label: resolvedLabel,
                status: status,
                currentAction: action,
                currentDetail: detail,
                startedAt: now,
                updatedAt: now,
                finishedAt: status.isTerminal ? now : nil
            )
            subagents.append(entry)
            if subagents.count > Self.maxSubagents {
                if let oldestTerminal = subagents.firstIndex(where: { $0.status.isTerminal }) {
                    subagents.remove(at: oldestTerminal)
                } else {
                    subagents.removeFirst(subagents.count - Self.maxSubagents)
                }
            }
        }
        updatedAt = now
    }

    public mutating func complete(status terminalStatus: WorkflowStatus, message: String?, now: Date) {
        self.status = terminalStatus
        self.turnToolIDs = nil
        self.attentionKind = nil
        let trimmedMessage = message?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedMessage, !trimmedMessage.isEmpty {
            self.statusMessage = trimmedMessage
        }
        self.finishedAt = now
        self.updatedAt = now

        switch terminalStatus {
        case .succeeded:
            for idx in steps.indices where steps[idx].status == .running || steps[idx].status == .pending || steps[idx].status == .waitingForInput {
                if steps[idx].startedAt == nil {
                    steps[idx].startedAt = now
                }
                steps[idx].status = .succeeded
                steps[idx].progress = 1.0
                steps[idx].finishedAt = now
            }
            for idx in activityLog.indices where activityLog[idx].status == .running || activityLog[idx].status == .waitingForInput {
                activityLog[idx].status = .succeeded
            }
            for idx in subagents.indices where !subagents[idx].status.isTerminal {
                subagents[idx].status = .succeeded
                subagents[idx].finishedAt = now
                subagents[idx].updatedAt = now
            }
            if isActivityMode, let trimmedMessage, !trimmedMessage.isEmpty {
                let prevAction = currentAction
                self.currentAction = trimmedMessage
                if let prevAction, !prevAction.isEmpty, prevAction != trimmedMessage {
                    if let detail = currentDetail, !detail.isEmpty, detail != prevAction {
                        self.currentDetail = "\(prevAction) · \(detail)"
                    } else {
                        self.currentDetail = prevAction
                    }
                } else {
                    self.currentDetail = nil
                }
            }
        case .failed:
            for runningIdx in steps.indices where steps[runningIdx].status == .running || steps[runningIdx].status == .waitingForInput {
                steps[runningIdx].status = .failed
                steps[runningIdx].finishedAt = now
                if let trimmedMessage, !trimmedMessage.isEmpty {
                    steps[runningIdx].detail = trimmedMessage
                }
            }
            for runningAct in activityLog.indices where activityLog[runningAct].status == .running || activityLog[runningAct].status == .waitingForInput {
                activityLog[runningAct].status = .failed
                if let trimmedMessage, !trimmedMessage.isEmpty {
                    activityLog[runningAct].detail = trimmedMessage
                }
            }
            for idx in subagents.indices where !subagents[idx].status.isTerminal {
                subagents[idx].status = .failed
                subagents[idx].finishedAt = now
                subagents[idx].updatedAt = now
            }
            if isActivityMode, let trimmedMessage, !trimmedMessage.isEmpty {
                self.currentAction = trimmedMessage
                self.currentDetail = nil
            }
        case .cancelled:
            for idx in steps.indices where steps[idx].status == .running || steps[idx].status == .waitingForInput {
                steps[idx].status = .skipped
                steps[idx].finishedAt = now
            }
            for idx in activityLog.indices where activityLog[idx].status == .running || activityLog[idx].status == .waitingForInput {
                activityLog[idx].status = .skipped
            }
            for idx in subagents.indices where !subagents[idx].status.isTerminal {
                subagents[idx].status = .skipped
                subagents[idx].finishedAt = now
                subagents[idx].updatedAt = now
            }
            if isActivityMode, let trimmedMessage, !trimmedMessage.isEmpty {
                self.currentAction = trimmedMessage
                self.currentDetail = nil
            }
        case .running, .waitingForInput:
            break
        }
    }
}

public enum DurationFormatter {
    public static func compact(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds).rounded(.down))
        let days = total / 86400
        let hours = (total % 86400) / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60

        if days > 0 {
            return hours > 0 ? "\(days)d\(hours)h" : "\(days)d"
        }
        if hours > 0 {
            return minutes > 0 ? "\(hours)h\(minutes)m" : "\(hours)h"
        }
        if minutes > 0 {
            return String(format: "%d:%02d", minutes, secs)
        }
        return "\(secs)s"
    }
}
