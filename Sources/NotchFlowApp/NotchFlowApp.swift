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
    private var socketServer: UnixSocketServer?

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
        NSApp.setActivationPolicy(.accessory)
        panelController.show()
        startIPCServer()
        bindGlobalHotKey()
        bindTerminalSyncSettings()
        if settingsStore.autoConnectNativeHooks {
            _ = try? IntegrationManager.autoConnectDetectedNativeHooks(cliBinaryPath: BundledCLI.path)
        }
        if settingsStore.terminalTrackingEnabled && settingsStore.syncExistingTerminalTabsOnLaunch {
            tabSyncMonitor.start()
        }
    }

    func stop() {
        tabSyncMonitor.stop()
        hotKeyManager.unregister()
        socketServer?.stop()
        socketServer = nil
        panelController.close()
    }

    func openSettings() {
        settingsWindowController.show()
    }

    private func bindTerminalSyncSettings() {
        settingsStore.onTerminalSyncSettingsChanged = { [weak self] in
            guard let self else { return }
            if self.settingsStore.terminalTrackingEnabled && self.settingsStore.syncExistingTerminalTabsOnLaunch {
                self.tabSyncMonitor.start()
                self.tabSyncMonitor.triggerReconcile(forceApply: true)
            } else {
                self.tabSyncMonitor.stop()
            }
        }
    }

    private func bindGlobalHotKey() {
        let register: (ShortcutBinding) -> Void = { [weak self] binding in
            guard let self else { return }
            self.hotKeyManager.register(binding: binding) { [weak self] in
                self?.settingsStore.toggleIslandEnabled()
            }
        }
        settingsStore.onShortcutChanged = register
        register(settingsStore.toggleShortcut)
    }

    private func startIPCServer() {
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
        } catch {
            store.setSocketStatus("Error", error: error.localizedDescription)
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
                hasAttention: appDelegate.coordinator.store.attentionCount > 0,
                isRunning: appDelegate.coordinator.store.runningCount > 0
            )
        }
        .menuBarExtraStyle(.menu)
    }
}

private struct MenuBarIconLabel: View {
    let islandEnabled: Bool
    let hasAttention: Bool
    let isRunning: Bool

    var body: some View {
        if hasAttention && islandEnabled {
            Image(systemName: "exclamationmark.bubble.fill")
                .accessibilityLabel("NotchFlow")
        } else if let icon = MenuBarIconLoader.image(hidden: !islandEnabled) {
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

private struct MenuBarContentView: View {
    let store: WorkflowStore
    let settingsStore: SettingsStore
    let onOpenSettings: () -> Void

    private var lang: AppLanguage { settingsStore.language }

    var body: some View {
        Group {
            Text(L10n.menuActiveSummary(
                active: store.activeWorkflows.count,
                running: store.runningCount,
                lang: lang
            ))

            Divider()

            Button("\(L10n.menuToggleIsland(visible: settingsStore.islandEnabled, lang: lang))  (\(settingsStore.toggleShortcut.displayLabel))") {
                settingsStore.toggleIslandEnabled()
            }

            if !store.activeWorkflows.isEmpty {
                Button(L10n.menuClearActive(lang)) {
                    store.clearAll()
                }
            }

            Button(L10n.menuSyncTabs(lang)) {
                settingsStore.islandEnabled = true
                _ = store.syncExistingITermTabs()
            }

            Button(L10n.menuRunDemo(lang)) {
                settingsStore.islandEnabled = true
                store.runBuiltInDemo()
            }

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
