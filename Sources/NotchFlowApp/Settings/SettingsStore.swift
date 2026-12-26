import Foundation
import NotchFlowCore
import Observation

@MainActor
@Observable
public final class SettingsStore {
    public var settings: NotchFlowSettings
    public var onShortcutChanged: ((ShortcutBinding) -> Void)?
    public var onExpandShortcutChanged: ((ShortcutBinding) -> Void)?
    var selectedSection: SettingsSection = .attention
    var openAttentionSettings: (() -> Void)?
    public var onAttentionChanged: (() -> Void)?
    public var onReturnShortcutChanged: ((ShortcutBinding) -> Void)?
    public var onNextPendingShortcutChanged: ((ShortcutBinding) -> Void)?
    public var onJumpShortcutChanged: ((ShortcutBinding) -> Void)?
    public var onSwitchWindowPrevShortcutChanged: ((ShortcutBinding) -> Void)?
    public var onSwitchWindowNextShortcutChanged: ((ShortcutBinding) -> Void)?
    public var onSwitchTabPrevShortcutChanged: ((ShortcutBinding) -> Void)?
    public var onSwitchTabNextShortcutChanged: ((ShortcutBinding) -> Void)?
    public var onIslandVisibilityChanged: ((Bool) -> Void)?
    public private(set) var shellRefreshError: String?
    var shortcutFailures: [GlobalHotKeyManager.Action: String] = [:]
    public var onHistoryLimitChanged: ((Int) -> Void)?
    public var onTerminalSyncSettingsChanged: (() -> Void)?

    private let saveSettings: (NotchFlowSettings) -> Void

    public convenience init() {
        self.init(settings: SettingsRepository.load(), save: SettingsRepository.save)
    }

    init(settings: NotchFlowSettings, save: @escaping (NotchFlowSettings) -> Void) {
        self.settings = settings
        self.saveSettings = save
    }

    public var language: AppLanguage {
        get { settings.language }
        set {
            settings.language = newValue
            persist()
        }
    }

    public var islandEnabled: Bool {
        get { settings.islandEnabled }
        set {
            guard settings.islandEnabled != newValue else { return }
            settings.islandEnabled = newValue
            persist()
            onIslandVisibilityChanged?(newValue)
        }
    }

    public func toggleIslandEnabled() {
        islandEnabled.toggle()
    }

    public var toggleShortcut: ShortcutBinding {
        get { settings.toggleShortcut }
        set {
            settings.toggleShortcut = newValue
            persist()
            onShortcutChanged?(newValue)
        }
    }

    public var expandShortcut: ShortcutBinding {
        get { settings.expandShortcut }
        set {
            settings.expandShortcut = newValue
            persist()
            onExpandShortcutChanged?(newValue)
        }
    }

    public var attention: AttentionPreferences {
        get { settings.attention }
        set {
            settings.attention = newValue
            persist()
            onAttentionChanged?()
        }
    }

    public var returnShortcut: ShortcutBinding {
        get { settings.returnShortcut }
        set {
            settings.returnShortcut = newValue
            persist()
            onReturnShortcutChanged?(newValue)
        }
    }

    public var nextPendingShortcut: ShortcutBinding {
        get { settings.nextPendingShortcut }
        set {
            settings.nextPendingShortcut = newValue
            persist()
            onNextPendingShortcutChanged?(newValue)
        }
    }

    public var jumpShortcut: ShortcutBinding {
        get { settings.jumpShortcut }
        set {
            settings.jumpShortcut = newValue
            persist()
            onJumpShortcutChanged?(newValue)
        }
    }

    public var switchWindowPrevShortcut: ShortcutBinding {
        get { settings.switchWindowPrevShortcut }
        set {
            settings.switchWindowPrevShortcut = newValue
            persist()
            onSwitchWindowPrevShortcutChanged?(newValue)
        }
    }

    public var switchWindowNextShortcut: ShortcutBinding {
        get { settings.switchWindowNextShortcut }
        set {
            settings.switchWindowNextShortcut = newValue
            persist()
            onSwitchWindowNextShortcutChanged?(newValue)
        }
    }

    public var switchTabPrevShortcut: ShortcutBinding {
        get { settings.switchTabPrevShortcut }
        set {
            settings.switchTabPrevShortcut = newValue
            persist()
            onSwitchTabPrevShortcutChanged?(newValue)
        }
    }

    public var switchTabNextShortcut: ShortcutBinding {
        get { settings.switchTabNextShortcut }
        set {
            settings.switchTabNextShortcut = newValue
            persist()
            onSwitchTabNextShortcutChanged?(newValue)
        }
    }

    public var autoFocusRunningWorkflow: Bool {
        get { settings.autoFocusRunningWorkflow }
        set {
            settings.autoFocusRunningWorkflow = newValue
            persist()
        }
    }

    public var autoConnectNativeHooks: Bool {
        get { settings.autoConnectNativeHooks }
        set {
            settings.autoConnectNativeHooks = newValue
            persist()
        }
    }

    public var syncExistingTerminalTabsOnLaunch: Bool {
        get { settings.syncExistingTerminalTabsOnLaunch }
        set {
            settings.syncExistingTerminalTabsOnLaunch = newValue
            persist()
            onTerminalSyncSettingsChanged?()
        }
    }

    public var terminalSyncMode: TerminalSyncMode {
        get { settings.terminalSyncMode }
        set {
            guard settings.terminalSyncMode != newValue else { return }
            settings.terminalSyncMode = newValue
            persist()
            onTerminalSyncSettingsChanged?()
        }
    }

    public var multiWindowPolicy: MultiWindowPolicy {
        get { settings.multiWindowPolicy }
        set {
            guard settings.multiWindowPolicy != newValue else { return }
            settings.multiWindowPolicy = newValue
            persist()
            onTerminalSyncSettingsChanged?()
        }
    }

    public var enableWindowAutomation: Bool {
        get { settings.enableWindowAutomation }
        set {
            guard settings.enableWindowAutomation != newValue else { return }
            settings.enableWindowAutomation = newValue
            persist()
            onTerminalSyncSettingsChanged?()
        }
    }

    public var ignoredCommands: [String] {
        get { settings.ignoredCommands }
        set {
            settings.ignoredCommands = newValue
            persist()
            onTerminalSyncSettingsChanged?()
        }
    }

    public func resetIgnoredCommands() {
        ignoredCommands = NotchFlowSettings.defaultIgnoredCommands
    }

    public var retainCompletedWorkflows: Bool {
        get { settings.retainCompletedWorkflows }
        set {
            settings.retainCompletedWorkflows = newValue
            persist()
        }
    }

    public var defaultAutoDismissSeconds: Double {
        get { settings.defaultAutoDismissSeconds }
        set {
            settings.defaultAutoDismissSeconds = newValue
            persist()
        }
    }

    public var hoverToExpand: Bool {
        get { settings.hoverToExpand }
        set {
            settings.hoverToExpand = newValue
            persist()
        }
    }

    public var hoverExpandDelayMs: Int {
        get { settings.hoverExpandDelayMs }
        set {
            settings.hoverExpandDelayMs = newValue
            persist()
        }
    }

    public var maxHistoryCount: Int {
        get { settings.maxHistoryCount }
        set {
            settings.maxHistoryCount = max(1, newValue)
            persist()
            onHistoryLimitChanged?(settings.maxHistoryCount)
        }
    }

    public var terminalTrackingEnabled: Bool {
        get { settings.terminalTrackingEnabled }
        set {
            settings.terminalTrackingEnabled = newValue
            persist()
            onTerminalSyncSettingsChanged?()
        }
    }

    private func refreshShellThresholds() {
        do {
            try IntegrationManager.refreshZshThresholds()
            shellRefreshError = nil
        } catch {
            shellRefreshError = error.localizedDescription
        }
    }

    public var terminalDurationThresholdSeconds: Int {
        get { settings.terminalDurationThresholdSeconds }
        set {
            settings.terminalDurationThresholdSeconds = max(0, newValue)
            persist()
            refreshShellThresholds()
            onTerminalSyncSettingsChanged?()
        }
    }

    public var agentDurationThresholdSeconds: Int {
        get { settings.agentDurationThresholdSeconds }
        set {
            settings.agentDurationThresholdSeconds = max(0, newValue)
            persist()
            refreshShellThresholds()
            onTerminalSyncSettingsChanged?()
        }
    }

    public func isBrandEnabled(_ brand: BrandKind) -> Bool {
        settings.isBrandEnabled(brand)
    }

    public func setBrand(_ brand: BrandKind, enabled: Bool) {
        settings.setBrand(brand, enabled: enabled)
        persist()
        onTerminalSyncSettingsChanged?()
    }

    public func isTerminalEnabled(_ terminal: TerminalAppKind) -> Bool {
        settings.isTerminalEnabled(terminal)
    }

    public func setTerminal(_ terminal: TerminalAppKind, enabled: Bool) {
        settings.setTerminal(terminal, enabled: enabled)
        persist()
        onTerminalSyncSettingsChanged?()
    }

    public func isHostAppEnabled(_ hostApp: HostAppKind) -> Bool {
        settings.isHostAppEnabled(hostApp)
    }

    public func setHostApp(_ hostApp: HostAppKind, enabled: Bool) {
        settings.setHostApp(hostApp, enabled: enabled)
        persist()
        onTerminalSyncSettingsChanged?()
    }

    public func resetAllShortcuts() {
        toggleShortcut = .defaultToggleIsland
        expandShortcut = .defaultToggleExpand
        returnShortcut = .defaultReturnToWork
        nextPendingShortcut = .defaultNextPending
        jumpShortcut = .defaultJumpToTerminal
        switchWindowPrevShortcut = .defaultSwitchWindowPrev
        switchWindowNextShortcut = .defaultSwitchWindowNext
        switchTabPrevShortcut = .defaultSwitchTabPrev
        switchTabNextShortcut = .defaultSwitchTabNext
    }

    public func resetShortcut() {
        toggleShortcut = .defaultToggleIsland
    }

    public func resetExpandShortcut() {
        expandShortcut = .defaultToggleExpand
    }

    public func resetJumpShortcut() {
        jumpShortcut = .defaultJumpToTerminal
    }

    public func resetSwitchWindowShortcuts() {
        switchWindowPrevShortcut = .defaultSwitchWindowPrev
        switchWindowNextShortcut = .defaultSwitchWindowNext
    }

    public func resetSwitchTabShortcuts() {
        switchTabPrevShortcut = .defaultSwitchTabPrev
        switchTabNextShortcut = .defaultSwitchTabNext
    }

    private func persist() {
        saveSettings(settings)
    }
}
