import AppKit
import NotchFlowCore
import Observation

/// Drives the queue from engine transitions, workspace events and one-shot deadlines.
@MainActor
@Observable
final class AttentionController {
    private(set) var queue = AttentionQueue()
    private(set) var suspended = false
    @ObservationIgnored private var preferences = AttentionPreferences()
    @ObservationIgnored private var paused = false
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var deadline: Date?
    @ObservationIgnored private var inspections: Task<Void, Never>?
    @ObservationIgnored private var context: [String: Session] = [:]
    @ObservationIgnored private var foreground = Set<String>()
    @ObservationIgnored private var frontApp: TerminalAppKind?
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    @ObservationIgnored private var interruptions = Set<String>()
    @ObservationIgnored private var checking = false
    @ObservationIgnored private var recheck: Date?

    private struct Session: Equatable {
        let app: TerminalAppKind
        let tty: String
        let event: UInt64
    }

    func start() {
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.didActivateApplicationNotification) { $0.activationChanged() }
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification) { $0.activationChanged() }
        let distributed = DistributedNotificationCenter.default()
        for (center, key, off, on) in [
            (workspace, "session", NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification),
            (workspace, "screens", NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification),
            (workspace, "sleep", NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification),
            (distributed, "lock", Notification.Name("com.apple.screenIsLocked"), Notification.Name("com.apple.screenIsUnlocked"))
        ] {
            observe(center, off) { $0.interrupt(key, active: true) }
            observe(center, on) { $0.interrupt(key, active: false) }
        }
        activationChanged()
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name,
                         action: @escaping @MainActor @Sendable (AttentionController) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                if let self { action(self) }
            }
        }
        observers.append((center, token))
    }

    func stop() {
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        timer?.cancel()
        inspections?.cancel()
        deadline = nil
        queue.hide()
    }

    func interrupt(_ key: String, active: Bool) {
        if active { interruptions.insert(key) } else { interruptions.remove(key) }
        suspended = !interruptions.isEmpty
        activationChanged()
    }

    func update(_ workflows: [WorkflowState], settings: NotchFlowSettings, expanded: Bool) {
        queue.reconcile(workflows, now: Date())
        preferences = settings.attention
        paused = expanded || !settings.islandEnabled
        var targets: [String: Session] = [:]
        if !paused && settings.enableWindowAutomation && preferences.suppressFrontmost && preferences.enabled {
            let requests = Dictionary(uniqueKeysWithValues: queue.allEvents.filter {
                !$0.seen && preferences.allows($0) && (!$0.failed || $0.since.timeIntervalSinceNow > -10)
            }.map { ($0.workflowID, $0.id) })
            for item in workflows {
                guard let token = requests[item.id], let app = item.terminalApp, app.supportsWindowAutomation,
                      let tty = item.terminalTTY, !tty.isEmpty else { continue }
                targets[item.id] = Session(app: app, tty: tty, event: token)
            }
        }
        if context != targets {
            context = targets
            inspectForeground()
        } else {
            refresh()
        }
    }

    private func activationChanged() {
        frontApp = TerminalAppKind.from(bundleIdentifier: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        inspectForeground()
    }

    /// Never suppress an entire app or assume the first window's other tabs are visible.
    static func matches(_ meta: TerminalWindowTabMeta?, app: TerminalAppKind, tty: String) -> Bool {
        guard let meta, meta.terminalApp == app, meta.tty == tty else { return false }
        return meta.isFocusedWindow && meta.isActiveTab
    }

    private func inspectForeground(allowRecheck: Bool = true) {
        inspections?.cancel()
        checking = false
        foreground = []
        recheck = nil
        guard !suspended, let app = frontApp, context.values.contains(where: { $0.app == app }) else {
            refresh()
            return
        }
        // Allow a bounded grace period for a fresh snapshot, including an Automation prompt.
        let alreadyVisible = Set(queue.peek.map(\.workflowID))
        foreground = Set(context.filter { $0.value.app == app }.keys).subtracting(alreadyVisible)
        checking = true
        recheck = Date().addingTimeInterval(1)
        refresh()
        inspections = Task { [weak self] in
            let metadata = await Task.detached(priority: .utility) {
                TerminalWindowInspector.inspectWindows(for: [app])
            }.value
            guard let self, !Task.isCancelled else { return }
            self.checking = false
            self.foreground = Set(self.context.compactMap { id, target in
                guard target.app == app, Self.matches(metadata[target.tty], app: app, tty: target.tty) else { return nil }
                return id
            })
            // Catch a switch within the same terminal app without polling AppleScript.
            self.recheck = allowRecheck && !self.foreground.isEmpty ? Date().addingTimeInterval(60) : nil
            self.refresh()
        }
    }

    func viewed(_ id: UInt64) {
        queue.acknowledge(id)
        context = context.filter { $0.value.event != id }
        if context.isEmpty {
            inspections?.cancel()
            recheck = nil
            checking = false
            foreground = []
        }
        refresh()
    }

    func hold(_ value: Bool) {
        queue.hold(value, now: Date())
        refresh()
    }

    private func refresh() {
        let now = Date()
        let next = queue.advance(now: now, preferences: preferences, foreground: foreground,
                                 paused: paused || suspended)
        let wake = [next, recheck].compactMap { $0 }.min()
        guard wake != deadline else { return }
        deadline = wake
        timer?.cancel()
        guard let wake else { return }
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, wake.timeIntervalSinceNow))) }
            catch { return }
            guard let self, !Task.isCancelled else { return }
            self.deadline = nil
            if let recheck = self.recheck, recheck <= Date() {
                self.recheck = nil
                if !self.checking {
                    self.inspectForeground(allowRecheck: false)
                    return
                }
                self.inspections?.cancel()
                self.checking = false
                self.foreground = []
            }
            self.refresh()
        }
    }
}
