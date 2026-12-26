import AppKit
import ApplicationServices
import NotchFlowCore
import Observation

/// Keep the initial origin through a chain of jumps. A jump from a different
/// foreground app starts a fresh chain. Failed jumps never overwrite the origin.
struct ReturnPath<Origin> {
    private(set) var origin: Origin?
    private var destinations: [String] = []

    func continues(from bundle: String?) -> Bool {
        guard let bundle else { return false }
        return origin != nil && destinations.contains(bundle)
    }

    mutating func arrived(from bundle: String?, origin candidate: Origin?, at apps: [String]) {
        if !continues(from: bundle) { origin = candidate }
        destinations = apps
    }

    mutating func take() -> Origin? {
        defer { self = Self() }
        return origin
    }
}

@MainActor
@Observable
final class WorkReturn {
    struct Origin {
        let app: NSRunningApplication
        let window: AXUIElement?
        var tab: TerminalWindowTabMeta?
    }

    struct FollowUp: Equatable {
        let workflowID: String
        let request: UInt64
        let turn: Date
        let app: TerminalAppKind
        let tty: String

        func canReturn(item: WorkflowState?, pending: [AttentionEvent]) -> Bool {
            guard let item else { return false }
            return item.id == workflowID && item.startedAt == turn && item.status == .running && item.terminalApp == app &&
                item.terminalTTY == tty && pending.isEmpty
        }
    }

    private var path = ReturnPath<Origin>()
    private var followUp: FollowUp?
    @ObservationIgnored private var confirmation: Task<Void, Never>?

    func disarm() {
        confirmation?.cancel()
        confirmation = nil
        followUp = nil
    }

    func arm(_ request: FollowUp) {
        disarm()
        followUp = request
    }

    func checkResume(in store: WorkflowStore) {
        guard let target = followUp else { return }
        guard store.settingsStore.attention.autoReturn, store.settingsStore.enableWindowAutomation,
              !store.attention.suspended, !store.isExpanded else { disarm(); return }
        if store.pending.contains(where: { $0.id == target.request }) { return }
        guard target.canReturn(item: store.workflow(target.workflowID), pending: store.pending),
              TerminalAppKind.from(bundleIdentifier: NSWorkspace.shared.frontmostApplication?.bundleIdentifier) == target.app
        else { disarm(); return }
        guard confirmation == nil else { return }
        confirmation = Task { [weak self, weak store] in
            let tab = await Task.detached(priority: .userInitiated) {
                TerminalWindowInspector.inspectWindows(for: [target.app])[target.tty]
            }.value
            guard let self, let store, !Task.isCancelled, self.followUp == target else { return }
            self.disarm()
            guard AttentionController.matches(tab, app: target.app, tty: target.tty),
                  TerminalAppKind.from(bundleIdentifier: NSWorkspace.shared.frontmostApplication?.bundleIdentifier) == target.app,
                  target.canReturn(item: store.workflow(target.workflowID), pending: store.pending) else { return }
            store.returnToWork()
        }
    }
    var name: String? { path.origin?.app.localizedName }

    func capture() -> Origin? {
        guard let app = NSWorkspace.shared.frontmostApplication, app != .current else { return nil }
        var window: AXUIElement?
        // Never prompt for Accessibility. Activation remains available without it.
        if AXIsProcessTrusted() {
            let target = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(target, 0.15)
            var focused: CFTypeRef?
            if AXUIElementCopyAttributeValue(target, kAXFocusedWindowAttribute as CFString, &focused) == .success,
               let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() {
                window = (focused as! AXUIElement)
            }
        }
        return Origin(app: app, window: window)
    }

    func arrived(from origin: Origin?, at destinations: [String]) {
        path.arrived(from: origin?.app.bundleIdentifier, origin: origin, at: destinations)
    }

    func restore(automation: Bool) {
        disarm()
        guard let origin = path.take(), !origin.app.isTerminated else { return }
        origin.app.activate()
        if let window = origin.window, AXIsProcessTrusted() {
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }
        if automation, let tab = origin.tab {
            Task {
                let live = await Task.detached(priority: .userInitiated) {
                    TerminalWindowInspector.inspectWindows(for: [tab.terminalApp])[tab.tty]
                }.value
                guard live?.windowId == tab.windowId, origin.app.isActive else { return }
                _ = await Task.detached(priority: .userInitiated) {
                    TerminalWindowInspector.focusTab(app: tab.terminalApp, tty: tab.tty)
                }.value
            }
        }
    }
}
