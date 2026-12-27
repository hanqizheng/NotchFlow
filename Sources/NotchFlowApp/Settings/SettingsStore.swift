import Foundation
import NotchFlowCore
import Observation

@MainActor
@Observable
public final class SettingsStore {
    public private(set) var settings: NotchFlowSettings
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

    public var onRetentionChanged: (() -> Void)?
    var retryConnection: (() -> Void)?
    var integrationWritesAllowed = false
    var canModifyIntegrations: Bool { integrationWritesAllowed && configurationIssue == nil }
    let integrations = SettingsIntegrations()

    private let saveSettings: (NotchFlowSettings, SettingsRepository.Revision?) throws -> Void
    @ObservationIgnored private var fileURL: URL?
    @ObservationIgnored private var revision: SettingsRepository.Revision?
    private var readFailure: String?
    private var saveFailure: String?
    private(set) var configurationMissing = false
    @ObservationIgnored private var pendingShellRefresh: Task<Void, Never>?

    var configurationIssue: String? {
        if let readFailure {
            return language == .zhHans ? "读取设置失败，已暂停保存与自动接入。\(readFailure)"
                : "Settings could not be read. Saving and auto-connect are paused. \(readFailure)"
        }
        if let saveFailure {
            return language == .zhHans ? "更改仅在本次运行中生效。\(saveFailure)"
                : "Could not save changes. They apply only to this session. \(saveFailure)"
        }
        return nil
    }

    var canRetrySave: Bool { saveFailure != nil && readFailure == nil }
    var canRepairConfiguration: Bool { readFailure != nil && (revision != nil || configurationMissing) }

    public convenience init() { self.init(url: SettingsRepository.configURL) }

    convenience init(url: URL) {
        let snapshot = SettingsRepository.snapshot(at: url)
        self.init(settings: snapshot.settings, persist: { try SettingsRepository.save($0, at: url, expected: $1) })
        fileURL = url
        revision = snapshot.revision
        readFailure = snapshot.issue
    }

    convenience init(settings: NotchFlowSettings, save: @escaping (NotchFlowSettings) throws -> Void) {
        self.init(settings: settings, persist: { value, _ in try save(value) })
    }

    private init(settings: NotchFlowSettings,
                 persist: @escaping (NotchFlowSettings, SettingsRepository.Revision?) throws -> Void) {
        self.settings = settings
        self.saveSettings = persist
    }

    // Compare metadata first. A passive refresh must never overwrite unsaved
    // edits, install hooks, or write the external change back to disk.
    func reloadIfChanged(force: Bool = false) {
        guard let fileURL else { return }
        if !force {
            guard saveFailure == nil, SettingsRepository.revision(at: fileURL) != revision else { return }
        }
        let previous = settings
        let snapshot = SettingsRepository.snapshot(at: fileURL)
        configurationMissing = false
        if let issue = snapshot.issue {
            revision = snapshot.revision
            readFailure = issue
            return
        }
        if snapshot.revision == nil && (revision != nil || readFailure != nil) {
            revision = nil
            configurationMissing = true
            readFailure = language == .zhHans ? "找不到原设置文件。" : "The original settings file is missing."
            return
        }
        revision = snapshot.revision
        readFailure = nil
        saveFailure = nil
        settings = snapshot.settings
        notifyChanges(from: previous)
    }

    func retrySave() {
        guard readFailure == nil else { return }
        do {
            try saveSettings(settings, revision)
            if let fileURL { revision = SettingsRepository.revision(at: fileURL) }
            saveFailure = nil
        } catch {
            saveFailure = error.localizedDescription
        }
    }

    func repairConfiguration() {
        guard readFailure != nil, let fileURL else { return }
        do {
            var restored = settings
            restored.autoConnectNativeHooks = false
            if let revision {
                try SettingsRepository.repair(restored, at: fileURL, expected: revision)
            } else if configurationMissing {
                try SettingsRepository.save(restored, at: fileURL, expected: nil)
            } else { return }
            reloadIfChanged(force: true)
        } catch {
            readFailure = error.localizedDescription
        }
    }

    func refreshIntegrations(cliBinaryPath: String, autoConnect: Bool) {
        let connect = autoConnect && autoConnectNativeHooks && canModifyIntegrations
        integrations.run(connect ? .automatic : .inspect, path: cliBinaryPath, language: language)
    }

    private func modify(_ edit: (inout NotchFlowSettings) -> Void) {
        let previous = settings
        var next = previous
        edit(&next)
        guard previous != next else { return }
        settings = next
        retrySave()
        notifyChanges(from: previous)
        if canModifyIntegrations &&
           (previous.terminalDurationThresholdSeconds != next.terminalDurationThresholdSeconds ||
            previous.agentDurationThresholdSeconds != next.agentDurationThresholdSeconds) {
            pendingShellRefresh?.cancel()
            pendingShellRefresh = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard let self, canModifyIntegrations else { return }
                let error = await IntegrationWorker.shared.refreshShell()
                if !Task.isCancelled { shellRefreshError = error }
            }
        }
    }

    private func notifyChanges(from old: NotchFlowSettings) {
        if old.islandEnabled != islandEnabled { onIslandVisibilityChanged?(islandEnabled) }
        if old.attention != attention || old.language != language { onAttentionChanged?() }
        if old.maxHistoryCount != maxHistoryCount { onHistoryLimitChanged?(maxHistoryCount) }
        if old.retainCompletedWorkflows != retainCompletedWorkflows ||
            old.defaultAutoDismissSeconds != defaultAutoDismissSeconds { onRetentionChanged?() }
        if old.terminalTrackingEnabled != terminalTrackingEnabled ||
            old.syncExistingTerminalTabsOnLaunch != syncExistingTerminalTabsOnLaunch ||
            old.terminalSyncMode != terminalSyncMode || old.multiWindowPolicy != multiWindowPolicy ||
            old.enableWindowAutomation != enableWindowAutomation ||
            old.ignoredCommands != ignoredCommands || old.enabledBrands != settings.enabledBrands ||
            old.enabledTerminals != settings.enabledTerminals || old.enabledHostApps != settings.enabledHostApps ||
            old.terminalDurationThresholdSeconds != terminalDurationThresholdSeconds ||
            old.agentDurationThresholdSeconds != agentDurationThresholdSeconds {
            onTerminalSyncSettingsChanged?()
        }
        if old.toggleShortcut != toggleShortcut { onShortcutChanged?(toggleShortcut) }
        if old.expandShortcut != expandShortcut { onExpandShortcutChanged?(expandShortcut) }
        if old.returnShortcut != returnShortcut { onReturnShortcutChanged?(returnShortcut) }
        if old.nextPendingShortcut != nextPendingShortcut { onNextPendingShortcutChanged?(nextPendingShortcut) }
        if old.jumpShortcut != jumpShortcut { onJumpShortcutChanged?(jumpShortcut) }
        if old.switchWindowPrevShortcut != switchWindowPrevShortcut { onSwitchWindowPrevShortcutChanged?(switchWindowPrevShortcut) }
        if old.switchWindowNextShortcut != switchWindowNextShortcut { onSwitchWindowNextShortcutChanged?(switchWindowNextShortcut) }
        if old.switchTabPrevShortcut != switchTabPrevShortcut { onSwitchTabPrevShortcutChanged?(switchTabPrevShortcut) }
        if old.switchTabNextShortcut != switchTabNextShortcut { onSwitchTabNextShortcutChanged?(switchTabNextShortcut) }
    }

    public func toggleIslandEnabled() { islandEnabled.toggle() }
    public func resetIgnoredCommands() { ignoredCommands = NotchFlowSettings.defaultIgnoredCommands }

    public var language: AppLanguage {
        get { settings.language }
        set { modify { $0.language = newValue } }
    }

    public var islandEnabled: Bool {
        get { settings.islandEnabled }
        set { modify { $0.islandEnabled = newValue } }
    }

    public var toggleShortcut: ShortcutBinding {
        get { settings.toggleShortcut }
        set { modify { $0.toggleShortcut = newValue } }
    }

    public var expandShortcut: ShortcutBinding {
        get { settings.expandShortcut }
        set { modify { $0.expandShortcut = newValue } }
    }

    public var attention: AttentionPreferences {
        get { settings.attention }
        set { modify { $0.attention = newValue } }
    }

    public var returnShortcut: ShortcutBinding {
        get { settings.returnShortcut }
        set { modify { $0.returnShortcut = newValue } }
    }

    public var nextPendingShortcut: ShortcutBinding {
        get { settings.nextPendingShortcut }
        set { modify { $0.nextPendingShortcut = newValue } }
    }

    public var jumpShortcut: ShortcutBinding {
        get { settings.jumpShortcut }
        set { modify { $0.jumpShortcut = newValue } }
    }

    public var switchWindowPrevShortcut: ShortcutBinding {
        get { settings.switchWindowPrevShortcut }
        set { modify { $0.switchWindowPrevShortcut = newValue } }
    }

    public var switchWindowNextShortcut: ShortcutBinding {
        get { settings.switchWindowNextShortcut }
        set { modify { $0.switchWindowNextShortcut = newValue } }
    }

    public var switchTabPrevShortcut: ShortcutBinding {
        get { settings.switchTabPrevShortcut }
        set { modify { $0.switchTabPrevShortcut = newValue } }
    }

    public var switchTabNextShortcut: ShortcutBinding {
        get { settings.switchTabNextShortcut }
        set { modify { $0.switchTabNextShortcut = newValue } }
    }

    public var autoFocusRunningWorkflow: Bool {
        get { settings.autoFocusRunningWorkflow }
        set { modify { $0.autoFocusRunningWorkflow = newValue } }
    }

    public var autoConnectNativeHooks: Bool {
        get { configurationIssue == nil && settings.autoConnectNativeHooks }
        set { modify { $0.autoConnectNativeHooks = newValue } }
    }

    public var syncExistingTerminalTabsOnLaunch: Bool {
        get { settings.syncExistingTerminalTabsOnLaunch }
        set { modify { $0.syncExistingTerminalTabsOnLaunch = newValue } }
    }

    public var terminalSyncMode: TerminalSyncMode {
        get { settings.terminalSyncMode }
        set { modify { $0.terminalSyncMode = newValue } }
    }

    func selectWindowPolicy(_ policy: MultiWindowPolicy) {
        modify {
            $0.multiWindowPolicy = policy
            if policy != .flattenAll { $0.enableWindowAutomation = true }
        }
    }

    public var multiWindowPolicy: MultiWindowPolicy {
        get { settings.multiWindowPolicy }
        set { modify { $0.multiWindowPolicy = newValue } }
    }

    public var enableWindowAutomation: Bool {
        get { settings.enableWindowAutomation }
        set { modify { $0.enableWindowAutomation = newValue } }
    }

    public var ignoredCommands: [String] {
        get { settings.ignoredCommands }
        set { modify { $0.ignoredCommands = newValue } }
    }

    public var retainCompletedWorkflows: Bool {
        get { settings.retainCompletedWorkflows }
        set { modify { $0.retainCompletedWorkflows = newValue } }
    }

    public var defaultAutoDismissSeconds: Double {
        get { settings.defaultAutoDismissSeconds }
        set { modify { $0.defaultAutoDismissSeconds = newValue } }
    }

    public var hoverToExpand: Bool {
        get { settings.hoverToExpand }
        set { modify { $0.hoverToExpand = newValue } }
    }

    public var hoverExpandDelayMs: Int {
        get { settings.hoverExpandDelayMs }
        set { modify { $0.hoverExpandDelayMs = newValue } }
    }

    public var maxHistoryCount: Int {
        get { settings.maxHistoryCount }
        set { modify { $0.maxHistoryCount = max(1, newValue) } }
    }

    public var terminalTrackingEnabled: Bool {
        get { settings.terminalTrackingEnabled }
        set { modify { $0.terminalTrackingEnabled = newValue } }
    }

    public var terminalDurationThresholdSeconds: Int {
        get { settings.terminalDurationThresholdSeconds }
        set { modify { $0.terminalDurationThresholdSeconds = max(0, newValue) } }
    }

    public var agentDurationThresholdSeconds: Int {
        get { settings.agentDurationThresholdSeconds }
        set { modify { $0.agentDurationThresholdSeconds = max(0, newValue) } }
    }

    public func isBrandEnabled(_ brand: BrandKind) -> Bool {
        settings.isBrandEnabled(brand)
    }

    public func setBrand(_ brand: BrandKind, enabled: Bool) {
        modify { $0.setBrand(brand, enabled: enabled) }
    }

    public func isTerminalEnabled(_ terminal: TerminalAppKind) -> Bool {
        settings.isTerminalEnabled(terminal)
    }

    public func setTerminal(_ terminal: TerminalAppKind, enabled: Bool) {
        modify { $0.setTerminal(terminal, enabled: enabled) }
    }

    public func isHostAppEnabled(_ hostApp: HostAppKind) -> Bool {
        settings.isHostAppEnabled(hostApp)
    }

    public func setHostApp(_ hostApp: HostAppKind, enabled: Bool) {
        modify { $0.setHostApp(hostApp, enabled: enabled) }
    }

    public func resetAllShortcuts() {
        modify { settings in
            settings.toggleShortcut = .defaultToggleIsland
            settings.expandShortcut = .defaultToggleExpand
            settings.returnShortcut = .defaultReturnToWork
            settings.nextPendingShortcut = .defaultNextPending
            settings.jumpShortcut = .defaultJumpToTerminal
            settings.switchWindowPrevShortcut = .defaultSwitchWindowPrev
            settings.switchWindowNextShortcut = .defaultSwitchWindowNext
            settings.switchTabPrevShortcut = .defaultSwitchTabPrev
            settings.switchTabNextShortcut = .defaultSwitchTabNext
        }
    }
}
