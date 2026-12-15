import Foundation

public enum AppLanguage: String, Codable, CaseIterable, Sendable {
    case zhHans = "zh-Hans"
    case en = "en"

    public var displayName: String {
        switch self {
        case .zhHans: return "简体中文"
        case .en: return "English"
        }
    }
}

public struct ShortcutBinding: Codable, Equatable, Sendable {
    /// Carbon virtual key code (e.g., 45 = 'N')
    public var keyCode: UInt32
    /// Carbon modifier flags bitmask (cmdKey=256, shiftKey=512, optionKey=2048, controlKey=4096)
    public var carbonModifiers: UInt32
    /// Human-readable display string (e.g., "⌥⇧N")
    public var displayLabel: String

    public init(keyCode: UInt32, carbonModifiers: UInt32, displayLabel: String) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.displayLabel = displayLabel
    }

    public static let defaultToggleIsland = ShortcutBinding(
        keyCode: 45, // kVK_ANSI_N
        carbonModifiers: 2048 | 512, // optionKey | shiftKey (⌥⇧N)
        displayLabel: "⌥⇧N"
    )
}

public struct NotchFlowSettings: Codable, Equatable, Sendable {
    public var language: AppLanguage
    public var islandEnabled: Bool
    public var toggleShortcut: ShortcutBinding

    // Workflow integration settings
    public var retainCompletedWorkflows: Bool
    public var defaultAutoDismissSeconds: Double
    public var autoFocusRunningWorkflow: Bool
    public var hoverToExpand: Bool
    public var hoverExpandDelayMs: Int
    public var maxHistoryCount: Int

    // Terminal task settings (iTerm2 & native hooks)
    public var terminalTrackingEnabled: Bool
    public var autoConnectNativeHooks: Bool
    public var syncExistingTerminalTabsOnLaunch: Bool
    public var terminalDurationThresholdSeconds: Int
    public var agentDurationThresholdSeconds: Int
    public var enabledBrands: [String: Bool]

    public static let defaultEnabledBrands: [String: Bool] = [
        BrandKind.claude.rawValue: true,
        BrandKind.grok.rawValue: true,
        BrandKind.codex.rawValue: true,
        BrandKind.antigravity.rawValue: true,
        BrandKind.pi.rawValue: true,
        BrandKind.deepseek.rawValue: true,
        BrandKind.node.rawValue: true,
        BrandKind.go.rawValue: true,
        BrandKind.rust.rawValue: true,
        BrandKind.terminal.rawValue: false
    ]

    public init(
        language: AppLanguage = .zhHans,
        islandEnabled: Bool = true,
        toggleShortcut: ShortcutBinding = .defaultToggleIsland,
        retainCompletedWorkflows: Bool = true,
        defaultAutoDismissSeconds: Double = 6.0,
        autoFocusRunningWorkflow: Bool = true,
        hoverToExpand: Bool = true,
        hoverExpandDelayMs: Int = 160,
        maxHistoryCount: Int = 10,
        terminalTrackingEnabled: Bool = true,
        autoConnectNativeHooks: Bool = true,
        syncExistingTerminalTabsOnLaunch: Bool = true,
        terminalDurationThresholdSeconds: Int = 3,
        agentDurationThresholdSeconds: Int = 1,
        enabledBrands: [String: Bool] = defaultEnabledBrands
    ) {
        self.language = language
        self.islandEnabled = islandEnabled
        self.toggleShortcut = toggleShortcut
        self.retainCompletedWorkflows = retainCompletedWorkflows
        self.defaultAutoDismissSeconds = defaultAutoDismissSeconds
        self.autoFocusRunningWorkflow = autoFocusRunningWorkflow
        self.hoverToExpand = hoverToExpand
        self.hoverExpandDelayMs = hoverExpandDelayMs
        self.maxHistoryCount = maxHistoryCount
        self.terminalTrackingEnabled = terminalTrackingEnabled
        self.autoConnectNativeHooks = autoConnectNativeHooks
        self.syncExistingTerminalTabsOnLaunch = syncExistingTerminalTabsOnLaunch
        self.terminalDurationThresholdSeconds = terminalDurationThresholdSeconds
        self.agentDurationThresholdSeconds = agentDurationThresholdSeconds
        self.enabledBrands = enabledBrands
    }

    private enum CodingKeys: String, CodingKey {
        case language, islandEnabled, toggleShortcut
        case retainCompletedWorkflows, defaultAutoDismissSeconds, autoFocusRunningWorkflow
        case hoverToExpand, hoverExpandDelayMs, maxHistoryCount
        case terminalTrackingEnabled, autoConnectNativeHooks, syncExistingTerminalTabsOnLaunch
        case terminalDurationThresholdSeconds, agentDurationThresholdSeconds, enabledBrands
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.language = try c.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .zhHans
        self.islandEnabled = try c.decodeIfPresent(Bool.self, forKey: .islandEnabled) ?? true
        self.toggleShortcut = try c.decodeIfPresent(ShortcutBinding.self, forKey: .toggleShortcut) ?? .defaultToggleIsland
        self.retainCompletedWorkflows = try c.decodeIfPresent(Bool.self, forKey: .retainCompletedWorkflows) ?? true
        self.defaultAutoDismissSeconds = try c.decodeIfPresent(Double.self, forKey: .defaultAutoDismissSeconds) ?? 6.0
        self.autoFocusRunningWorkflow = try c.decodeIfPresent(Bool.self, forKey: .autoFocusRunningWorkflow) ?? true
        self.hoverToExpand = try c.decodeIfPresent(Bool.self, forKey: .hoverToExpand) ?? true
        self.hoverExpandDelayMs = try c.decodeIfPresent(Int.self, forKey: .hoverExpandDelayMs) ?? 160
        self.maxHistoryCount = try c.decodeIfPresent(Int.self, forKey: .maxHistoryCount) ?? 10
        self.terminalTrackingEnabled = try c.decodeIfPresent(Bool.self, forKey: .terminalTrackingEnabled) ?? true
        self.autoConnectNativeHooks = try c.decodeIfPresent(Bool.self, forKey: .autoConnectNativeHooks) ?? true
        self.syncExistingTerminalTabsOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .syncExistingTerminalTabsOnLaunch) ?? true
        self.terminalDurationThresholdSeconds = try c.decodeIfPresent(Int.self, forKey: .terminalDurationThresholdSeconds) ?? 3
        self.agentDurationThresholdSeconds = try c.decodeIfPresent(Int.self, forKey: .agentDurationThresholdSeconds) ?? 1
        self.enabledBrands = try c.decodeIfPresent([String: Bool].self, forKey: .enabledBrands) ?? Self.defaultEnabledBrands
    }

    public func isBrandEnabled(_ brand: BrandKind) -> Bool {
        enabledBrands[brand.rawValue] ?? (Self.defaultEnabledBrands[brand.rawValue] ?? true)
    }

    public mutating func setBrand(_ brand: BrandKind, enabled: Bool) {
        enabledBrands[brand.rawValue] = enabled
    }
}

public enum SettingsRepository {
    public static var configURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/NotchFlow/settings.json")
    }

    public static func load() -> NotchFlowSettings {
        guard let data = try? Data(contentsOf: configURL),
              let decoded = try? JSONDecoder().decode(NotchFlowSettings.self, from: data) else {
            return NotchFlowSettings()
        }
        return decoded
    }

    public static func save(_ settings: NotchFlowSettings) {
        let dir = configURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(settings) {
            try? data.write(to: configURL, options: .atomic)
        }
    }
}
