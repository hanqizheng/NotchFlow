import Darwin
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
    public var isEnabled: Bool

    public init(keyCode: UInt32, carbonModifiers: UInt32, displayLabel: String, isEnabled: Bool = true) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.displayLabel = displayLabel
        self.isEnabled = isEnabled
    }

    private enum CodingKeys: String, CodingKey { case keyCode, carbonModifiers, displayLabel, isEnabled }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        keyCode = try c.decode(UInt32.self, forKey: .keyCode)
        carbonModifiers = try c.decode(UInt32.self, forKey: .carbonModifiers)
        displayLabel = try c.decode(String.self, forKey: .displayLabel)
        // A binding saved before this flag existed was actively registered.
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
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
        displayLabel: "⇧⌘←", isEnabled: false
    )

    public static let defaultSwitchWindowNext = ShortcutBinding(
        keyCode: 124, // kVK_RightArrow
        carbonModifiers: 256 | 512, // cmdKey | shiftKey (⇧⌘→)
        displayLabel: "⇧⌘→", isEnabled: false
    )

    public static let defaultSwitchTabPrev = ShortcutBinding(
        keyCode: 123, // kVK_LeftArrow
        carbonModifiers: 2048 | 512, // optionKey | shiftKey (⌥⇧←)
        displayLabel: "⌥⇧←", isEnabled: false
    )

    public static let defaultSwitchTabNext = ShortcutBinding(
        keyCode: 124, // kVK_RightArrow
        carbonModifiers: 2048 | 512, // optionKey | shiftKey (⌥⇧→)
        displayLabel: "⌥⇧→", isEnabled: false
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
        guard (0...WorkflowState.maximumDismissInterval).contains(defaultAutoDismissSeconds) else {
            throw DecodingError.dataCorruptedError(forKey: .defaultAutoDismissSeconds, in: c,
                                                   debugDescription: "Invalid auto-clear duration")
        }
        self.autoFocusRunningWorkflow = try c.decodeIfPresent(Bool.self, forKey: .autoFocusRunningWorkflow) ?? true
        self.hoverToExpand = try c.decodeIfPresent(Bool.self, forKey: .hoverToExpand) ?? true
        self.hoverExpandDelayMs = try c.decodeIfPresent(Int.self, forKey: .hoverExpandDelayMs) ?? 160
        self.maxHistoryCount = try c.decodeIfPresent(Int.self, forKey: .maxHistoryCount) ?? 10
        self.terminalTrackingEnabled = try c.decodeIfPresent(Bool.self, forKey: .terminalTrackingEnabled) ?? true
        // Only a brand-new installation gets the default. Missing legacy values
        // never opt a pre-existing configuration into changing other apps.
        self.autoConnectNativeHooks = c.contains(.autoConnectNativeHooks)
            ? try c.decode(Bool.self, forKey: .autoConnectNativeHooks) : false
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

    /// A metadata-only check for external edits, including atomic replacements.
    public struct Revision: Equatable, Sendable {
        fileprivate let inode: ino_t
        fileprivate let seconds: Int
        fileprivate let nanoseconds: Int
        fileprivate let size: off_t
    }

    public static func revision(at url: URL = configURL) -> Revision? {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        return Revision(inode: info.st_ino, seconds: info.st_mtimespec.tv_sec,
                        nanoseconds: info.st_mtimespec.tv_nsec, size: info.st_size)
    }

    public struct Snapshot: Sendable {
        public let settings: NotchFlowSettings
        public let revision: Revision?
        public let issue: String?
    }

    public static func load() -> NotchFlowSettings { snapshot().settings }

    public static func snapshot(at url: URL = configURL) -> Snapshot {
        let stamp = revision(at: url)
        var data: Data?
        do {
            let file = try IntegrationFile(url.path)
            guard revision(at: url) == stamp else { throw CocoaError(.fileReadUnknown) }
            guard let text = try file.text() else {
                return Snapshot(settings: NotchFlowSettings(), revision: nil, issue: nil)
            }
            let input = Data(text.utf8)
            data = input
            let settings = try JSONDecoder().decode(NotchFlowSettings.self, from: input)
            return Snapshot(settings: settings, revision: stamp, issue: nil)
        } catch {
            // Unreadable or incompatible files are never treated as a first launch.
            // Recover independent values for display without rewriting the source.
            var safe = recoverFields(from: data)
            safe.autoConnectNativeHooks = false
            safe.terminalTrackingEnabled = false
            safe.enableWindowAutomation = false
            safe.attention.privacy = .minimal
            safe.attention.enabled = false
            return Snapshot(settings: safe, revision: stamp, issue: error.localizedDescription)
        }
    }

    private static func recoverFields(from data: Data?) -> NotchFlowSettings {
        var settings = NotchFlowSettings()
        guard let data, var fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return settings
        }
        // Recover independent alert opt-outs even if one nested policy is
        // unknown. Treat an incomplete shortcut as one indivisible binding.
        while !fields.isEmpty {
            do {
                let reduced = try JSONSerialization.data(withJSONObject: fields)
                settings = try JSONDecoder().decode(NotchFlowSettings.self, from: reduced)
                break
            } catch {
                let path: [CodingKey]
                switch error {
                case DecodingError.dataCorrupted(let c), DecodingError.typeMismatch(_, let c),
                     DecodingError.valueNotFound(_, let c), DecodingError.keyNotFound(_, let c):
                    path = c.codingPath
                default: return settings
                }
                guard let key = path.first?.stringValue else { break }
                if key == "attention", path.count > 1, var policy = fields[key] as? [String: Any],
                   policy.removeValue(forKey: path[1].stringValue) != nil {
                    fields[key] = policy
                } else if fields.removeValue(forKey: key) == nil { break }
            }
        }
        return settings
    }

    public static func save(_ settings: NotchFlowSettings, at url: URL = configURL) throws {
        try save(settings, at: url, expected: revision(at: url))
    }

    public static func save(_ settings: NotchFlowSettings, at url: URL, expected: Revision?) throws {
        let file = try IntegrationFile(url.path)
        guard revision(at: url) == expected else {
            throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: url.path])
        }
        var saved = try file.json()
        if !saved.isEmpty {
            // A corrupt or incompatible file needs explicit recovery, even if
            // it changed between the last settings refresh and this write.
            _ = try JSONDecoder().decode(NotchFlowSettings.self, from: JSONSerialization.data(withJSONObject: saved))
        }
        let encoded = try JSONEncoder().encode(settings)
        guard let values = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else {
            throw file.invalidFormat()
        }
        for (key, value) in values {
            if let existing = saved[key] as? [String: Any], let update = value as? [String: Any] {
                saved[key] = existing.merging(update) { _, new in new }
            } else {
                saved[key] = value
            }
        }
        try file.writeJSON(saved)
    }

    /// Called only by the explicit recovery button. Preserve every byte of
    /// the incompatible file beside the original before replacing anything.
    @discardableResult
    public static func repair(_ settings: NotchFlowSettings, at url: URL, expected: Revision) throws -> URL {
        let file = try IntegrationFile(url.path)
        guard revision(at: url) == expected else { throw CocoaError(.fileWriteFileExists) }
        let backup = url.deletingLastPathComponent().appendingPathComponent("settings-\(UUID().uuidString).backup.json")
        try Data(contentsOf: file.url).write(to: backup, options: .withoutOverwriting)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try file.write(encoder.encode(settings))
        return backup
    }
}
