import Foundation
import NotchFlowCore
import Observation

@MainActor
@Observable
public final class SettingsStore {
    public var settings: NotchFlowSettings
    public var onShortcutChanged: ((ShortcutBinding) -> Void)?
    public var onIslandVisibilityChanged: ((Bool) -> Void)?
    public var onTerminalSyncSettingsChanged: (() -> Void)?

    public init() {
        self.settings = SettingsRepository.load()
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
            settings.maxHistoryCount = newValue
            persist()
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

    public var terminalDurationThresholdSeconds: Int {
        get { settings.terminalDurationThresholdSeconds }
        set {
            settings.terminalDurationThresholdSeconds = max(0, newValue)
            persist()
            onTerminalSyncSettingsChanged?()
        }
    }

    public var agentDurationThresholdSeconds: Int {
        get { settings.agentDurationThresholdSeconds }
        set {
            settings.agentDurationThresholdSeconds = max(0, newValue)
            persist()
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

    public func resetShortcut() {
        toggleShortcut = .defaultToggleIsland
    }

    private func persist() {
        SettingsRepository.save(settings)
    }
}
