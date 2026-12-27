import AppKit
import NotchFlowCore
import SwiftUI

@MainActor
final class AppCoordinator {
    let settingsStore = SettingsStore()
    let store: WorkflowStore
    private let panelController: NotchPanelController
    private let hotKeyManager = GlobalHotKeyManager()
    private let settingsWindowController: SettingsWindowController
    private let tabSyncMonitor: ITermTabSyncMonitor
    private let alerts = AlertDelivery()
    private var socketServer: UnixSocketServer?
    private var hostExitObserver: NSObjectProtocol?
    private var cacheMaintenance: DispatchSourceTimer?

    init() {
        self.store = WorkflowStore(settingsStore: settingsStore)
        self.panelController = NotchPanelController(store: store)
        self.tabSyncMonitor = ITermTabSyncMonitor(store: store)
        self.settingsWindowController = SettingsWindowController(
            store: store,
            cliBinaryPath: BundledCLI.path
        )
    }

    func start() {
        guard socketServer == nil else { return }
        NSApp.setActivationPolicy(.accessory)
        settingsStore.retryConnection = { [weak self] in self?.start() }
        // Only the instance owning the socket may register global shortcuts,
        // install hooks or write integration files.
        guard startIPCServer() else { return }
        settingsStore.reloadIfChanged()
        settingsStore.integrationWritesAllowed = true
        settingsStore.openAttentionSettings = { [weak self] in
            self?.store.collapse()
            self?.settingsStore.selectedSection = .attention
            self?.openSettings()
        }
        alerts.start { [weak store] token in
            guard let store, let event = store.attention.queue.allEvents.first(where: { $0.id == token }) else { return }
            store.visit(event)
        }
        store.attention.deliver = { [weak alerts] new, valid, policy, language in
            alerts?.update(new, valid: valid, preferences: policy, language: language)
        }
        store.attention.loadStatistics(.standard)
        store.attention.start()
        panelController.show()
        let maintenance = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        maintenance.schedule(deadline: .now(), repeating: .seconds(86400), leeway: .seconds(600))
        maintenance.setEventHandler { @Sendable in
            _ = try? HookSessionCache.prune()
        }
        maintenance.resume()
        cacheMaintenance = maintenance
        bindGlobalHotKey()
        bindTerminalSyncSettings()
        // Hook-only desktop hosts still need exit cleanup with terminal discovery disabled.
        hostExitObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let host = HostAppKind.fromApplicationPath(app.bundleURL?.path), host != .orca else { return }
            Task { @MainActor [weak self] in
                guard !NSWorkspace.shared.runningApplications.contains(where: {
                    HostAppKind.fromApplicationPath($0.bundleURL?.path) == host && !$0.isTerminated
                }) else { return }
                self?.store.hostExited(host)
            }
        }
        settingsStore.refreshIntegrations(cliBinaryPath: BundledCLI.path, autoConnect: settingsStore.autoConnectNativeHooks)
        if settingsStore.terminalTrackingEnabled && settingsStore.syncExistingTerminalTabsOnLaunch {
            tabSyncMonitor.start()
        }
    }

    func stop() {
        settingsStore.integrationWritesAllowed = false
        if let hostExitObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(hostExitObserver)
            self.hostExitObserver = nil
        }
        tabSyncMonitor.stop()
        store.attention.stop()
        alerts.stop()
        hotKeyManager.unregisterAll()
        cacheMaintenance?.cancel()
        cacheMaintenance = nil
        socketServer?.stop()
        socketServer = nil
        panelController.close()
    }

    func openSettings() {
        settingsWindowController.show()
    }

    private func bindTerminalSyncSettings() {
        store.onTrackingChanged = { [weak self] in
            guard let self else { return }
            self.tabSyncMonitor.stop()
            if self.settingsStore.terminalTrackingEnabled && self.settingsStore.syncExistingTerminalTabsOnLaunch {
                self.tabSyncMonitor.start()
            }
        }
    }

    private func bindGlobalHotKey() {
        hotKeyManager.onRegistrationResult = { [weak self] action, failure in
            self?.settingsStore.shortcutFailures[action] = failure
        }
        let registerToggleIsland: (ShortcutBinding) -> Void = { [weak self] binding in
            guard let self else { return }
            self.hotKeyManager.register(action: .toggleIsland, binding: binding) { [weak self] in
                self?.settingsStore.toggleIslandEnabled()
                self?.panelController.syncPointerStateImmediately()
            }
        }
        let registerToggleExpand: (ShortcutBinding) -> Void = { [weak self] binding in
            guard let self else { return }
            self.hotKeyManager.register(action: .toggleExpand, binding: binding) { [weak self] in
                guard let self else { return }
                self.store.toggleExpandedViaShortcut()
                self.panelController.syncPointerStateImmediately()
            }
        }
        let registerJumpToTerminal: (ShortcutBinding) -> Void = { [weak self] binding in
            guard let self else { return }
            self.hotKeyManager.register(action: .jumpToTerminal, binding: binding) { [weak self] in
                guard let self else { return }
                withAnimation(.spring(response: 0.32, dampingFraction: 0.96)) {
                    self.store.focusPrimaryTerminalTab()
                }
                self.panelController.syncPointerStateImmediately()
            }
        }
        let registerSwitchWindowPrev: (ShortcutBinding) -> Void = { [weak self] binding in
            guard let self else { return }
            self.hotKeyManager.register(action: .switchWindowPrev, binding: binding) { [weak self] in
                guard let self else { return }
                withAnimation(.spring(response: 0.26, dampingFraction: 0.96)) {
                    self.store.cycleWindowViaShortcut(step: -1)
                }
                self.panelController.syncPointerStateImmediately()
            }
        }
        let registerSwitchWindowNext: (ShortcutBinding) -> Void = { [weak self] binding in
            guard let self else { return }
            self.hotKeyManager.register(action: .switchWindowNext, binding: binding) { [weak self] in
                guard let self else { return }
                withAnimation(.spring(response: 0.26, dampingFraction: 0.96)) {
                    self.store.cycleWindowViaShortcut(step: 1)
                }
                self.panelController.syncPointerStateImmediately()
            }
        }
        let registerSwitchTabPrev: (ShortcutBinding) -> Void = { [weak self] binding in
            guard let self else { return }
            self.hotKeyManager.register(action: .switchTabPrev, binding: binding) { [weak self] in
                guard let self else { return }
                withAnimation(.spring(response: 0.26, dampingFraction: 0.96)) {
                    self.store.cycleTabViaShortcut(step: -1)
                }
                self.panelController.syncPointerStateImmediately()
            }
        }
        let registerSwitchTabNext: (ShortcutBinding) -> Void = { [weak self] binding in
            guard let self else { return }
            self.hotKeyManager.register(action: .switchTabNext, binding: binding) { [weak self] in
                guard let self else { return }
                withAnimation(.spring(response: 0.26, dampingFraction: 0.96)) {
                    self.store.cycleTabViaShortcut(step: 1)
                }
                self.panelController.syncPointerStateImmediately()
            }
        }
        let registerNext: (ShortcutBinding) -> Void = { [weak self] binding in
            self?.hotKeyManager.register(action: .nextPending, binding: binding) { [weak self] in
                self?.store.nextPending()
                self?.panelController.syncPointerStateImmediately()
            }
        }
        settingsStore.onReturnShortcutChanged = { [weak self] binding in
            self?.hotKeyManager.register(action: .returnToWork, binding: binding) { [weak self] in
                self?.store.returnToWork()
            }
        }
        settingsStore.onNextPendingShortcutChanged = registerNext
        settingsStore.onShortcutChanged = registerToggleIsland
        settingsStore.onExpandShortcutChanged = registerToggleExpand
        settingsStore.onJumpShortcutChanged = registerJumpToTerminal
        settingsStore.onSwitchWindowPrevShortcutChanged = registerSwitchWindowPrev
        settingsStore.onSwitchWindowNextShortcutChanged = registerSwitchWindowNext
        settingsStore.onSwitchTabPrevShortcutChanged = registerSwitchTabPrev
        settingsStore.onSwitchTabNextShortcutChanged = registerSwitchTabNext
        registerToggleIsland(settingsStore.toggleShortcut)
        registerToggleExpand(settingsStore.expandShortcut)
        registerJumpToTerminal(settingsStore.jumpShortcut)
        registerSwitchWindowPrev(settingsStore.switchWindowPrevShortcut)
        registerSwitchWindowNext(settingsStore.switchWindowNextShortcut)
        registerSwitchTabPrev(settingsStore.switchTabPrevShortcut)
        registerSwitchTabNext(settingsStore.switchTabNextShortcut)
        registerNext(settingsStore.nextPendingShortcut)
        settingsStore.onReturnShortcutChanged?(settingsStore.returnShortcut)
    }

    private func startIPCServer() -> Bool {
        let socketPath = NotchFlowIPC.defaultSocketPath
        let store = self.store
        let server = UnixSocketServer(socketPath: socketPath) { request in
            await MainActor.run {
                store.handle(request)
            }
        }

        do {
            try server.start()
            self.socketServer = server
            store.setSocketStatus(socketPath)
            return true
        } catch {
            store.setSocketStatus("Error", error: error.localizedDescription)
            return false
        }
    }
}

@main
struct NotchFlowAppMain: App {
    @NSApplicationDelegateAdaptor(NotchFlowAppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarContentView(
                store: appDelegate.coordinator.store,
                settingsStore: appDelegate.coordinator.settingsStore,
                onOpenSettings: { appDelegate.coordinator.openSettings() }
            )
        } label: {
            MenuBarIconLabel(
                islandEnabled: appDelegate.coordinator.settingsStore.islandEnabled,
                isRunning: appDelegate.coordinator.store.runningCount > 0
            )
        }
        .menuBarExtraStyle(.menu)
    }
}

private struct MenuBarIconLabel: View {
    let islandEnabled: Bool
    let isRunning: Bool

    var body: some View {
        if let icon = MenuBarIconLoader.image(hidden: !islandEnabled) {
            Image(nsImage: icon)
                .renderingMode(.template)
                .accessibilityLabel("NotchFlow")
        } else {
            Image(systemName: !islandEnabled ? "eye.slash" : (isRunning ? "dot.radiowaves.left.and.right" : "rectangle.topthird.inset.filled"))
                .accessibilityLabel("NotchFlow")
        }
    }
}

private enum MenuBarIconLoader {
    @MainActor
    private static var cache: [Bool: NSImage] = [:]

    @MainActor
    static func image(hidden: Bool) -> NSImage? {
        if let cached = cache[hidden] {
            return cached
        }
        let baseName = hidden ? "MenuBarHiddenTemplate" : "MenuBarTemplate"
        guard let url1x = resolveURL(name: baseName) ?? resolveURL(name: "\(baseName)@2x") else {
            return nil
        }

        let image = NSImage(size: NSSize(width: 18, height: 18))
        if let rep1x = NSImageRep(contentsOf: url1x) {
            rep1x.size = NSSize(width: 18, height: 18)
            image.addRepresentation(rep1x)
        }
        if let url2x = resolveURL(name: "\(baseName)@2x"), url2x != url1x,
           let rep2x = NSImageRep(contentsOf: url2x) {
            rep2x.size = NSSize(width: 18, height: 18)
            image.addRepresentation(rep2x)
        }
        guard !image.representations.isEmpty else { return nil }
        image.isTemplate = true
        cache[hidden] = image
        return image
    }

    private static func resolveURL(name: String) -> URL? {
        let candidates: [URL?] = [
            Bundle.main.resourceURL?.appendingPathComponent("MenuBar/\(name).png"),
            Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "MenuBar"),
            Bundle.main.resourceURL?.appendingPathComponent("NotchFlow_NotchFlowApp.bundle/MenuBar/\(name).png")
        ]
        for candidate in candidates {
            if let url = candidate, FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        return nil
    }
}

@MainActor
final class NotchFlowAppDelegate: NSObject, NSApplicationDelegate {
    let coordinator = AppCoordinator()

    func applicationDidFinishLaunching(_ notification: Notification) {
        coordinator.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator.stop()
    }
}

private enum BundledCLI {
    static var path: String {
        let insideApp = Bundle.main.bundleURL
            .appendingPathComponent("Contents/MacOS/notchflow").path
        if FileManager.default.isExecutableFile(atPath: insideApp) {
            return insideApp
        }
        let sibling = URL(fileURLWithPath: ProcessInfo.processInfo.arguments[0])
            .deletingLastPathComponent()
            .appendingPathComponent("notchflow").path
        if FileManager.default.isExecutableFile(atPath: sibling) {
            return sibling
        }
        return IntegrationManager.cliLinkPath
    }
}

private struct WaitSummary: View {
    let store: WorkflowStore

    var body: some View {
        let zh = store.settingsStore.language == .zhHans
        let stats = store.attention.statistics.including(store.pending, now: Date())
        Text(zh ? "今日等待 · \(stats.count) 次" : "Today · \(stats.count) requests")
        Text((zh ? "累计  " : "Total  ") + DurationFormatter.compact(stats.total))
        Text((zh ? "平均  " : "Average  ") + DurationFormatter.compact(stats.average))
        Text((zh ? "最长  " : "Longest  ") + DurationFormatter.compact(stats.longest))
        Divider()
        Text(zh ? "含未处理请求，并行等待分别计时" : "Includes open requests. Parallel waits count separately.")
    }
}

private struct TaskAlertCommands: View {
    let store: WorkflowStore
    let item: WorkflowState

    var body: some View {
        let zh = store.settingsStore.language == .zhHans
        let controller = store.attention
        let policy = controller.queue.policy(for: item.id)
        let pinned = controller.queue.pinned.contains(item.id)
        Button(pinned ? (zh ? "取消置顶" : "Unpin") : (zh ? "置顶" : "Pin")) { controller.togglePin(item.id) }
        if let event = controller.queue.allEvents.first(where: { $0.workflowID == item.id && !$0.isResult }) {
            if event.snoozedUntil != nil {
                Button(zh ? "取消稍后提醒" : "Cancel snooze") { controller.snooze(event.id, minutes: nil) }
            }
            ForEach([5, 15, 30], id: \.self) { minutes in
                Button(zh ? "\(minutes) 分钟后提醒" : "Remind in \(minutes) min") {
                    controller.snooze(event.id, minutes: minutes)
                }
            }
            Divider()
        }
        if policy != .normal {
            Button(zh ? "恢复提醒" : "Resume alerts") { controller.setPolicy(.normal, for: item.id) }
        }
        if policy != .resultsOnly {
            Button(zh ? "仅提醒完成和失败" : "Only results") { controller.setPolicy(.resultsOnly, for: item.id) }
        }
        if policy != .muted {
            Button(zh ? "静音此会话" : "Mute session") { controller.setPolicy(.muted, for: item.id) }
        }
    }
}

private struct MenuBarContentView: View {
    let store: WorkflowStore
    let settingsStore: SettingsStore
    let onOpenSettings: () -> Void

    private var lang: AppLanguage { settingsStore.language }
    private func hint(_ binding: ShortcutBinding) -> String {
        binding.isEnabled ? "  " + binding.displayLabel : ""
    }

    var body: some View {
        Group {
            Text(L10n.menuActiveSummary(
                active: store.activeWorkflows.count,
                running: store.runningCount,
                lang: lang
            ))

            Divider()

            if let error = store.lastError {
                Text(error)
                Button(lang == .zhHans ? "重试连接" : "Retry connection") { settingsStore.retryConnection?() }
            }
            if let issue = settingsStore.configurationIssue { Text(issue) }
            Button(L10n.menuToggleIsland(visible: settingsStore.islandEnabled, lang: lang) + hint(settingsStore.toggleShortcut)) {
                settingsStore.toggleIslandEnabled()
            }

            Button(settingsStore.attention.enabled
                   ? (lang == .zhHans ? "暂停主动提醒" : "Pause alerts")
                   : (lang == .zhHans ? "恢复主动提醒" : "Resume alerts")) {
                settingsStore.attention.enabled.toggle()
            }

            if !store.activeWorkflows.isEmpty {
                Button((lang == .zhHans ? "任务总览" : "Overview") + hint(settingsStore.expandShortcut)) {
                    store.openQueue()
                }
            }
            if let name = store.workReturn.name {
                Button((lang == .zhHans ? "返回 \(name)" : "Back to \(name)") + hint(settingsStore.returnShortcut)) {
                    store.returnToWork()
                }
            }
            if store.attention.queue.next(after: nil) != nil {
                Button((lang == .zhHans ? "下一个待办" : "Next request") + hint(settingsStore.nextPendingShortcut)) {
                    store.nextPending()
                }
            }

            if !store.activeWorkflows.isEmpty {
                Menu(lang == .zhHans ? "会话提醒" : "Session alerts") {
                    ForEach(Array(store.activeWorkflows.enumerated()), id: \.element.id) { index, item in
                        let title = store.identity(item).isEmpty ? (item.brand?.displayName ?? L10n.status(item.status, lang: lang)) : store.identity(item)
                        Menu("\(index + 1) · \(title)") {
                            TaskAlertCommands(store: store, item: item)
                        }
                    }
                }
            }

            Menu(lang == .zhHans ? "今日等待统计" : "Today's wait times") {
                WaitSummary(store: store)
            }

            Button(store.syncInProgress ? (lang == .zhHans ? "同步中…" : "Syncing…") : L10n.menuSyncTabs(lang)) {
                Task { await store.syncNow() }
            }
            .disabled(store.syncInProgress || store.lastError != nil || !settingsStore.terminalTrackingEnabled)
            if let feedback = store.syncFeedback { Text(feedback) }

            Divider()

            Button(L10n.menuSettings(lang)) {
                onOpenSettings()
            }
            .keyboardShortcut(",")

            Button(L10n.menuQuit(lang)) {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
    }
}
