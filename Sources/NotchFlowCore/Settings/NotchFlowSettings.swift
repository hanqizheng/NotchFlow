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

public enum TerminalSyncMode: String, Codable, CaseIterable, Sendable {
    /// Mirror every open terminal tab (excluding transient ignored commands).
    case mirrorAllTabs = "mirror_all_tabs"
    /// Show AI agent sessions and terminal commands exceeding the duration threshold.
    case activeTasksOnly = "active_tasks_only"
    /// Show only recognized AI coding agents (Claude, Grok, Pi, Codex, Antigravity, DeepSeek).
    case agentsOnly = "agents_only"
}

public enum MultiWindowPolicy: String, Codable, CaseIterable, Sendable {
    /// Show tabs from all windows in one list (frontmost window first).
    case flattenAll = "flatten_all"
    /// Show tabs from the currently focused terminal window; urgent background prompts still surface.
    case focusedWindowOnly = "focused_window_only"
    /// Group tabs by terminal window in the expanded view.
    case groupByWindow = "group_by_window"
}

public enum TerminalAppKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case iterm2 = "iterm2"
    case appleTerminal = "terminal"
    case ghostty = "ghostty"
    case wezterm = "wezterm"
    case kitty = "kitty"
    case warp = "warp"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .iterm2: return "iTerm2"
        case .appleTerminal: return "Terminal"
        case .ghostty: return "Ghostty"
        case .wezterm: return "WezTerm"
        case .kitty: return "Kitty"
        case .warp: return "Warp"
        }
    }

    public var bundleIdentifiers: [String] {
        switch self {
        case .iterm2: return ["com.googlecode.iterm2"]
        case .appleTerminal: return ["com.apple.Terminal"]
        case .ghostty: return ["com.mitchellh.ghostty"]
        case .wezterm: return ["com.github.wez.wezterm"]
        case .kitty: return ["net.kovidgoyal.kitty"]
        case .warp: return ["dev.warp.Warp-Stable", "dev.warp.Warp"]
        }
    }

    public var termProgramValues: [String] {
        switch self {
        case .iterm2: return ["iTerm.app"]
        case .appleTerminal: return ["Apple_Terminal"]
        case .ghostty: return ["ghostty"]
        case .wezterm: return ["WezTerm"]
        case .kitty: return ["kitty"]
        case .warp: return ["WarpTerminal"]
        }
    }

    public var processNameHints: [String] {
        switch self {
        case .iterm2: return ["iterm"]
        case .appleTerminal: return ["terminal"]
        case .ghostty: return ["ghostty"]
        case .wezterm: return ["wezterm"]
        case .kitty: return ["kitty"]
        case .warp: return ["warp"]
        }
    }

    public var appPaths: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        switch self {
        case .iterm2:
            return ["/Applications/iTerm.app", "\(home)/Applications/iTerm.app"]
        case .appleTerminal:
            return ["/System/Applications/Utilities/Terminal.app"]
        case .ghostty:
            return ["/Applications/Ghostty.app", "\(home)/Applications/Ghostty.app"]
        case .wezterm:
            return ["/Applications/WezTerm.app", "\(home)/Applications/WezTerm.app"]
        case .kitty:
            return ["/Applications/kitty.app", "\(home)/Applications/kitty.app"]
        case .warp:
            return ["/Applications/Warp.app", "\(home)/Applications/Warp.app"]
        }
    }

    /// Whether macOS AppleScript Automation can inspect window/tab layout and focus a specific tab.
    public var supportsWindowAutomation: Bool {
        switch self {
        case .iterm2, .appleTerminal:
            return true
        case .ghostty, .wezterm, .kitty, .warp:
            return false
        }
    }

    public var isInstalledOnSystem: Bool {
        let fm = FileManager.default
        return appPaths.contains { fm.fileExists(atPath: $0) }
    }

    public static func from(bundleIdentifier: String?) -> TerminalAppKind? {
        guard let bundleIdentifier else { return nil }
        return allCases.first { $0.bundleIdentifiers.contains(bundleIdentifier) }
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

    public static let defaultToggleExpand = ShortcutBinding(
        keyCode: 14, // kVK_ANSI_E
        carbonModifiers: 2048 | 512, // optionKey | shiftKey (⌥⇧E)
        displayLabel: "⌥⇧E"
    )

    public static let defaultJumpToTerminal = ShortcutBinding(
        keyCode: 38, // kVK_ANSI_J
        carbonModifiers: 2048 | 512, // optionKey | shiftKey (⌥⇧J)
        displayLabel: "⌥⇧J"
    )

    public static let defaultReturnToWork = ShortcutBinding(
        keyCode: 11, carbonModifiers: 2048 | 512, displayLabel: "⌥⇧B"
    )

    public static let defaultNextPending = ShortcutBinding(
        keyCode: 40, carbonModifiers: 2048 | 512, displayLabel: "⌥⇧K"
    )

    public static let defaultSwitchWindowPrev = ShortcutBinding(
        keyCode: 123, // kVK_LeftArrow
        carbonModifiers: 256 | 512, // cmdKey | shiftKey (⇧⌘←)
        displayLabel: "⇧⌘←"
    )

    public static let defaultSwitchWindowNext = ShortcutBinding(
        keyCode: 124, // kVK_RightArrow
        carbonModifiers: 256 | 512, // cmdKey | shiftKey (⇧⌘→)
        displayLabel: "⇧⌘→"
    )

    public static let defaultSwitchTabPrev = ShortcutBinding(
        keyCode: 123, // kVK_LeftArrow
        carbonModifiers: 2048 | 512, // optionKey | shiftKey (⌥⇧←)
        displayLabel: "⌥⇧←"
    )

    public static let defaultSwitchTabNext = ShortcutBinding(
        keyCode: 124, // kVK_RightArrow
        carbonModifiers: 2048 | 512, // optionKey | shiftKey (⌥⇧→)
        displayLabel: "⌥⇧→"
    )
}

public struct NotchFlowSettings: Codable, Equatable, Sendable {
    public var language: AppLanguage
    public var islandEnabled: Bool
    public var toggleShortcut: ShortcutBinding
    public var expandShortcut: ShortcutBinding
    public var attention = AttentionPreferences()
    public var returnShortcut: ShortcutBinding = .defaultReturnToWork
    public var nextPendingShortcut: ShortcutBinding = .defaultNextPending
    public var jumpShortcut: ShortcutBinding
    public var switchWindowPrevShortcut: ShortcutBinding
    public var switchWindowNextShortcut: ShortcutBinding
    public var switchTabPrevShortcut: ShortcutBinding
    public var switchTabNextShortcut: ShortcutBinding

    // Workflow integration settings
    public var retainCompletedWorkflows: Bool
    public var defaultAutoDismissSeconds: Double
    public var autoFocusRunningWorkflow: Bool
    public var hoverToExpand: Bool
    public var hoverExpandDelayMs: Int
    public var maxHistoryCount: Int

    // Terminal sync settings (multi-terminal + tab-centric visibility)
    public var terminalTrackingEnabled: Bool
    public var autoConnectNativeHooks: Bool
    public var syncExistingTerminalTabsOnLaunch: Bool
    public var terminalSyncMode: TerminalSyncMode
    public var multiWindowPolicy: MultiWindowPolicy
    public var enableWindowAutomation: Bool
    public var enabledTerminals: [String: Bool]
    public var enabledHostApps: [String: Bool]
    public var terminalDurationThresholdSeconds: Int
    public var agentDurationThresholdSeconds: Int
    public var ignoredCommands: [String]
    public var enabledBrands: [String: Bool]

    public static let defaultIgnoredCommands: [String] = [
        "cd", "ls", "ll", "la", "pwd", "clear", "exit", "history", "echo", "cat", "which",
        "vim", "nvim", "vi", "nano", "less", "more", "man", "top", "htop", "btop", "ssh",
        "git status", "git diff", "git log", "git branch", "git version"
    ]

    public static let defaultEnabledTerminals: [String: Bool] = [
        TerminalAppKind.iterm2.rawValue: true,
        TerminalAppKind.appleTerminal.rawValue: true,
        TerminalAppKind.ghostty.rawValue: true,
        TerminalAppKind.wezterm.rawValue: true,
        TerminalAppKind.kitty.rawValue: true,
        TerminalAppKind.warp.rawValue: true
    ]

    public static let defaultEnabledHostApps: [String: Bool] = Dictionary(
        uniqueKeysWithValues: HostAppKind.allCases.map { ($0.rawValue, true) }
    )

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
        BrandKind.terminal.rawValue: true
    ]

    public init(
        language: AppLanguage = .zhHans,
        islandEnabled: Bool = true,
        toggleShortcut: ShortcutBinding = .defaultToggleIsland,
        expandShortcut: ShortcutBinding = .defaultToggleExpand,
        jumpShortcut: ShortcutBinding = .defaultJumpToTerminal,
        switchWindowPrevShortcut: ShortcutBinding = .defaultSwitchWindowPrev,
        switchWindowNextShortcut: ShortcutBinding = .defaultSwitchWindowNext,
        switchTabPrevShortcut: ShortcutBinding = .defaultSwitchTabPrev,
        switchTabNextShortcut: ShortcutBinding = .defaultSwitchTabNext,
        retainCompletedWorkflows: Bool = true,
        defaultAutoDismissSeconds: Double = 6.0,
        autoFocusRunningWorkflow: Bool = true,
        hoverToExpand: Bool = true,
        hoverExpandDelayMs: Int = 160,
        maxHistoryCount: Int = 10,
        terminalTrackingEnabled: Bool = true,
        autoConnectNativeHooks: Bool = true,
        syncExistingTerminalTabsOnLaunch: Bool = true,
        terminalSyncMode: TerminalSyncMode = .activeTasksOnly,
        multiWindowPolicy: MultiWindowPolicy = .flattenAll,
        enableWindowAutomation: Bool = false,
        enabledTerminals: [String: Bool] = defaultEnabledTerminals,
        enabledHostApps: [String: Bool] = defaultEnabledHostApps,
        terminalDurationThresholdSeconds: Int = 3,
        agentDurationThresholdSeconds: Int = 1,
        ignoredCommands: [String] = defaultIgnoredCommands,
        enabledBrands: [String: Bool] = defaultEnabledBrands
    ) {
        self.language = language
        self.islandEnabled = islandEnabled
        self.toggleShortcut = toggleShortcut
        self.expandShortcut = expandShortcut
        self.jumpShortcut = jumpShortcut
        self.switchWindowPrevShortcut = switchWindowPrevShortcut
        self.switchWindowNextShortcut = switchWindowNextShortcut
        self.switchTabPrevShortcut = switchTabPrevShortcut
        self.switchTabNextShortcut = switchTabNextShortcut
        self.retainCompletedWorkflows = retainCompletedWorkflows
        self.defaultAutoDismissSeconds = defaultAutoDismissSeconds
        self.autoFocusRunningWorkflow = autoFocusRunningWorkflow
        self.hoverToExpand = hoverToExpand
        self.hoverExpandDelayMs = hoverExpandDelayMs
        self.maxHistoryCount = maxHistoryCount
        self.terminalTrackingEnabled = terminalTrackingEnabled
        self.autoConnectNativeHooks = autoConnectNativeHooks
        self.syncExistingTerminalTabsOnLaunch = syncExistingTerminalTabsOnLaunch
        self.terminalSyncMode = terminalSyncMode
        self.multiWindowPolicy = multiWindowPolicy
        self.enableWindowAutomation = enableWindowAutomation
        self.enabledTerminals = enabledTerminals
        self.enabledHostApps = enabledHostApps
        self.terminalDurationThresholdSeconds = terminalDurationThresholdSeconds
        self.agentDurationThresholdSeconds = agentDurationThresholdSeconds
        self.ignoredCommands = ignoredCommands
        self.enabledBrands = enabledBrands
    }

    private enum CodingKeys: String, CodingKey {
        case attention, nextPendingShortcut, returnShortcut
        case language, islandEnabled, toggleShortcut, expandShortcut, jumpShortcut
        case switchWindowPrevShortcut, switchWindowNextShortcut, switchTabPrevShortcut, switchTabNextShortcut
        case retainCompletedWorkflows, defaultAutoDismissSeconds, autoFocusRunningWorkflow
        case hoverToExpand, hoverExpandDelayMs, maxHistoryCount
        case terminalTrackingEnabled, autoConnectNativeHooks, syncExistingTerminalTabsOnLaunch
        case terminalSyncMode, multiWindowPolicy, enableWindowAutomation, enabledTerminals, enabledHostApps
        case terminalDurationThresholdSeconds, agentDurationThresholdSeconds, ignoredCommands, enabledBrands
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.language = try c.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .zhHans
        self.islandEnabled = try c.decodeIfPresent(Bool.self, forKey: .islandEnabled) ?? true
        self.toggleShortcut = try c.decodeIfPresent(ShortcutBinding.self, forKey: .toggleShortcut) ?? .defaultToggleIsland
        self.expandShortcut = try c.decodeIfPresent(ShortcutBinding.self, forKey: .expandShortcut) ?? .defaultToggleExpand
        if let saved = try c.decodeIfPresent(AttentionPreferences.self, forKey: .attention) {
            self.attention = saved
        } else {
            // A settings file predating previews never opted in to project names.
            self.attention.privacy = .minimal
        }
        self.returnShortcut = try c.decodeIfPresent(ShortcutBinding.self, forKey: .returnShortcut) ?? .defaultReturnToWork
        self.nextPendingShortcut = try c.decodeIfPresent(ShortcutBinding.self, forKey: .nextPendingShortcut) ?? .defaultNextPending
        self.jumpShortcut = try c.decodeIfPresent(ShortcutBinding.self, forKey: .jumpShortcut) ?? .defaultJumpToTerminal
        self.switchWindowPrevShortcut = try c.decodeIfPresent(ShortcutBinding.self, forKey: .switchWindowPrevShortcut) ?? .defaultSwitchWindowPrev
        self.switchWindowNextShortcut = try c.decodeIfPresent(ShortcutBinding.self, forKey: .switchWindowNextShortcut) ?? .defaultSwitchWindowNext
        self.switchTabPrevShortcut = try c.decodeIfPresent(ShortcutBinding.self, forKey: .switchTabPrevShortcut) ?? .defaultSwitchTabPrev
        self.switchTabNextShortcut = try c.decodeIfPresent(ShortcutBinding.self, forKey: .switchTabNextShortcut) ?? .defaultSwitchTabNext
        self.retainCompletedWorkflows = try c.decodeIfPresent(Bool.self, forKey: .retainCompletedWorkflows) ?? true
        self.defaultAutoDismissSeconds = try c.decodeIfPresent(Double.self, forKey: .defaultAutoDismissSeconds) ?? 6.0
        self.autoFocusRunningWorkflow = try c.decodeIfPresent(Bool.self, forKey: .autoFocusRunningWorkflow) ?? true
        self.hoverToExpand = try c.decodeIfPresent(Bool.self, forKey: .hoverToExpand) ?? true
        self.hoverExpandDelayMs = try c.decodeIfPresent(Int.self, forKey: .hoverExpandDelayMs) ?? 160
        self.maxHistoryCount = try c.decodeIfPresent(Int.self, forKey: .maxHistoryCount) ?? 10
        self.terminalTrackingEnabled = try c.decodeIfPresent(Bool.self, forKey: .terminalTrackingEnabled) ?? true
        self.autoConnectNativeHooks = try c.decodeIfPresent(Bool.self, forKey: .autoConnectNativeHooks) ?? true
        self.syncExistingTerminalTabsOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .syncExistingTerminalTabsOnLaunch) ?? true
        self.terminalSyncMode = try c.decodeIfPresent(TerminalSyncMode.self, forKey: .terminalSyncMode) ?? .activeTasksOnly
        self.multiWindowPolicy = try c.decodeIfPresent(MultiWindowPolicy.self, forKey: .multiWindowPolicy) ?? .flattenAll
        self.enableWindowAutomation = try c.decodeIfPresent(Bool.self, forKey: .enableWindowAutomation) ?? false
        self.enabledTerminals = try c.decodeIfPresent([String: Bool].self, forKey: .enabledTerminals) ?? Self.defaultEnabledTerminals
        self.enabledHostApps = try c.decodeIfPresent([String: Bool].self, forKey: .enabledHostApps) ?? Self.defaultEnabledHostApps
        self.terminalDurationThresholdSeconds = try c.decodeIfPresent(Int.self, forKey: .terminalDurationThresholdSeconds) ?? 3
        self.agentDurationThresholdSeconds = try c.decodeIfPresent(Int.self, forKey: .agentDurationThresholdSeconds) ?? 1
        self.ignoredCommands = try c.decodeIfPresent([String].self, forKey: .ignoredCommands) ?? Self.defaultIgnoredCommands
        self.enabledBrands = try c.decodeIfPresent([String: Bool].self, forKey: .enabledBrands) ?? Self.defaultEnabledBrands
    }

    public func isBrandEnabled(_ brand: BrandKind) -> Bool {
        enabledBrands[brand.rawValue] ?? (Self.defaultEnabledBrands[brand.rawValue] ?? true)
    }

    public mutating func setBrand(_ brand: BrandKind, enabled: Bool) {
        enabledBrands[brand.rawValue] = enabled
    }

    public func isTerminalEnabled(_ terminal: TerminalAppKind) -> Bool {
        enabledTerminals[terminal.rawValue] ?? (Self.defaultEnabledTerminals[terminal.rawValue] ?? true)
    }

    public mutating func setTerminal(_ terminal: TerminalAppKind, enabled: Bool) {
        enabledTerminals[terminal.rawValue] = enabled
    }

    public var enabledTerminalSet: Set<TerminalAppKind> {
        Set(TerminalAppKind.allCases.filter { isTerminalEnabled($0) })
    }

    public func isHostAppEnabled(_ hostApp: HostAppKind) -> Bool {
        enabledHostApps[hostApp.rawValue] ?? (Self.defaultEnabledHostApps[hostApp.rawValue] ?? true)
    }

    public mutating func setHostApp(_ hostApp: HostAppKind, enabled: Bool) {
        enabledHostApps[hostApp.rawValue] = enabled
    }

    public var enabledHostAppSet: Set<HostAppKind> {
        Set(HostAppKind.allCases.filter { isHostAppEnabled($0) })
    }

    /// Checks whether a command matches any user-configured ignore rule (prefix or exact executable).
    public func isCommandIgnored(_ command: String) -> Bool {
        let normalized = Self.stripLeadingEnvVars(from: command)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !normalized.isEmpty else { return false }

        let firstToken = normalized
            .split(whereSeparator: { $0 == " " || $0 == "\t" })
            .first
            .map { URL(fileURLWithPath: String($0)).lastPathComponent } ?? ""

        for rawRule in ignoredCommands {
            let rule = rawRule.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !rule.isEmpty else { continue }
            if rule.contains(" ") {
                if normalized == rule || normalized.hasPrefix(rule + " ") {
                    return true
                }
            } else {
                if firstToken == rule || normalized == rule || normalized.hasPrefix(rule + " ") {
                    return true
                }
            }
        }
        return false
    }

    private static func stripLeadingEnvVars(from command: String) -> String {
        let tokens = command.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        var idx = 0
        while idx < tokens.count && tokens[idx].contains("=") && !tokens[idx].hasPrefix("-") {
            idx += 1
        }
        return tokens[idx...].joined(separator: " ")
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
