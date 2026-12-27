import AppKit
import NotchFlowCore
import Observation

/// Drives the queue from engine transitions, workspace events and one-shot deadlines.
@MainActor
@Observable
final class AttentionController {
    private(set) var queue = AttentionQueue()
    // Advances on model changes and one-shot deadlines (including result expiry).
    private(set) var displayRevision: UInt64 = 0
    @ObservationIgnored var onVisibilityChanged: (() -> Void)?
    private(set) var suspended = false
    private(set) var reminders: [AttentionEvent] = []
    private(set) var statistics = WaitStatistics()
    @ObservationIgnored var onProgressDeadline: (() -> Void)?
    @ObservationIgnored private var saveStatistics: ((WaitStatistics) -> Void)?

    func loadStatistics(_ defaults: UserDefaults) {
        let key = "NotchFlow.dailyWait"
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode(WaitStatistics.self, from: data) {
            statistics = saved
        }
        saveStatistics = { stats in
            if let data = try? JSONEncoder().encode(stats) { defaults.set(data, forKey: key) }
        }
    }

    func togglePin(_ id: String) {
        queue.togglePin(id)
        refresh()
    }

    func setPolicy(_ policy: TaskAlerts, for id: String) {
        queue.setPolicy(policy, for: id)
        refresh()
    }

    func snooze(_ token: UInt64, minutes: Int?) {
        guard let current = queue.allEvents.first(where: { $0.id == token && !$0.isResult }) else { return }
        if minutes != nil { queue.setPolicy(.normal, for: current.workflowID) }
        queue.snooze(token, until: minutes.map { Date().addingTimeInterval(Double($0) * 60) })
        refresh()
    }

    @ObservationIgnored private var watchingIdle = false
    @ObservationIgnored var onSuspend: (() -> Void)?
    @ObservationIgnored var idleDuration: () -> Double = { AttentionController.idleSeconds }
    @ObservationIgnored var deliver: (([AttentionEvent], Set<UInt64>, AttentionPreferences, AppLanguage) -> Void)?
    @ObservationIgnored private var language: AppLanguage = .en
    @ObservationIgnored private var preferences = AttentionPreferences()
    @ObservationIgnored private var paused = false
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var deadline: Date?
    @ObservationIgnored private var tabChange: Task<Void, Never>?
    @ObservationIgnored private var inspections: Task<Void, Never>?
    @ObservationIgnored private var context: [String: Session] = [:]
    @ObservationIgnored private var foreground = Set<String>()
    @ObservationIgnored private var frontBundle: String?
    @ObservationIgnored private var hosts: [String: [String]] = [:]
    @ObservationIgnored private var inactiveTabs = Set<String>()
    @ObservationIgnored private var onAnotherDisplay = false
    @ObservationIgnored var inspectTabs: @Sendable (TerminalAppKind) -> [String: TerminalWindowTabMeta] = {
        TerminalWindowInspector.inspectWindows(for: [$0])
    }
    private var frontApp: TerminalAppKind? { TerminalAppKind.from(bundleIdentifier: frontBundle) }
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    @ObservationIgnored private var interruptions = Set<String>()
    @ObservationIgnored private var checking = false
    @ObservationIgnored private var recheck: Date?

    private struct Session: Equatable {
        let app: TerminalAppKind
        let tty: String
        let event: UInt64
    }

    func start(initiallyLocked: Bool? = nil) {
        watchingIdle = true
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
        // A login item or an upgrade can start after the lock notification.
        let locked = initiallyLocked ?? ((CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false)
        if locked { interrupt("lock", active: true) }
        else { activationChanged() }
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
        tabChange?.cancel()
        inspections?.cancel()
        deadline = nil
        queue.hide()
        queue.dismissRecap()
        watchingIdle = false
        reminders = []
        displayRevision &+= 1
    }

    func interrupt(_ key: String, active: Bool) {
        let wasSuspended = suspended
        if active { interruptions.insert(key) } else { interruptions.remove(key) }
        suspended = !interruptions.isEmpty
        guard wasSuspended != suspended else {
            refresh()
            return
        }
        if suspended {
            queue.beginAbsence()
            onSuspend?()
        } else {
            queue.endAbsence(now: Date(), preferences: preferences)
        }
        if !suspended { onProgressDeadline?() }
        activationChanged()
    }

    func update(_ workflows: [WorkflowState], settings: NotchFlowSettings, expanded: Bool) {
        preferences = settings.attention
        language = settings.language
        if !settings.islandEnabled && !preferences.whileHidden { preferences.enabled = false }
        paused = expanded
        if watchingIdle && preferences.recap && preferences.enabled && !suspended &&
            workflows.contains(where: { $0.status != .running && $0.status != .cancelled }) && idleDuration() >= 120 {
            interrupt("idle", active: true)
        }
        let now = Date()
        let previous = queue.pending
        queue.reconcile(workflows, now: now, monitorProgress: preferences.progressAlerts)
        let active = Set(queue.pending.map(\.id))
        let ended = previous.filter { !active.contains($0.id) }
        if !ended.isEmpty {
            statistics.record(ended: ended, now: now)
            saveStatistics?(statistics)
        }
        var targets: [String: Session] = [:]
        hosts.removeAll(keepingCapacity: true)
        if !paused && preferences.enabled && (preferences.suppressFrontmost || preferences.prominentWhenUnfocused) {
            let requests = Dictionary(uniqueKeysWithValues: queue.allEvents.filter {
                !$0.seen && preferences.allows($0) && (!$0.isResult || $0.since.timeIntervalSinceNow > -AttentionQueue.resultLifetime)
            }.map { ($0.workflowID, $0.id) })
            for item in workflows {
                guard let token = requests[item.id] else { continue }
                // App focus needs no scripting permission. Never infer a host from the agent brand.
                hosts[item.id] = item.terminalApp?.bundleIdentifiers ?? item.hostApp?.focusIdentifiers
                guard settings.enableWindowAutomation, let app = item.terminalApp, app.supportsWindowAutomation,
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

    // Query elapsed time only; no key contents, event taps or input monitoring permission.
    private static var idleSeconds: Double {
        let kinds: [CGEventType] = [.keyDown, .mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel]
        return kinds.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
    }

    func userReturned() {
        if interruptions.contains("idle") { interrupt("idle", active: false) }
    }

    /// A keyboard shortcut may arrive before the idle timer notices a return.
    /// Delayed actions must never reopen the panel through a lock or sleep.
    func allowInteraction() -> Bool {
        if interruptions == ["idle"], idleDuration() < 120 { userReturned() }
        return !suspended
    }

    func closeRecap() {
        queue.dismissRecap()
        refresh()
    }

    private func activationChanged() {
        let front = NSWorkspace.shared.frontmostApplication
        focusChanged(to: HostAppKind.focusIdentifier(bundle: front?.bundleIdentifier, path: front?.bundleURL?.path))
    }

    func focusChanged(to bundle: String?) {
        frontBundle = bundle
        onAnotherDisplay = false
        inspectForeground()
    }

    func workingDisplayChanged(awayFromFrontWindow value: Bool) {
        guard onAnotherDisplay != value else { return }
        onAnotherDisplay = value
        refresh()
    }

    /// A click can change the active tab without changing the foreground process.
    /// Inspect only when there is a matching, unresolved request, after the click settles.
    func terminalClicked() {
        guard preferences.prominentWhenUnfocused || preferences.suppressFrontmost,
              !suspended, !paused,
              let app = frontApp, context.values.contains(where: { $0.app == app }) else { return }
        tabChange?.cancel()
        tabChange = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            guard let self, self.frontApp == app, !self.suspended, !self.paused else { return }
            self.inspectForeground()
        }
    }

    private var backgroundHosts: Set<String> {
        guard preferences.prominentWhenUnfocused, let frontBundle, !frontBundle.isEmpty,
              frontBundle != "com.apple.loginwindow", frontBundle != "com.notchflow.app" else { return [] }
        return Set(hosts.compactMap { id, bundles in
            guard !bundles.isEmpty else { return nil }
            let away = !bundles.contains(frontBundle) || inactiveTabs.contains(id) ||
                (preferences.followDisplay && onAnotherDisplay)
            return away ? id : nil
        })
    }

    /// Never suppress an entire app or assume the first window's other tabs are visible.
    static func matches(_ meta: TerminalWindowTabMeta?, app: TerminalAppKind, tty: String) -> Bool {
        guard let meta, meta.terminalApp == app, meta.tty == tty else { return false }
        return meta.isFocusedWindow && meta.isActiveTab
    }

    private func inspectForeground(allowRecheck: Bool = true) {
        tabChange?.cancel()
        inspections?.cancel()
        checking = false
        foreground = []
        recheck = nil
        guard !suspended, let app = frontApp, context.values.contains(where: { $0.app == app }) else {
            inactiveTabs = []
            refresh()
            return
        }
        // Allow a bounded grace period for a fresh snapshot, including an Automation prompt.
        let alreadyVisible = Set(queue.peek.map(\.workflowID))
        inactiveTabs.formIntersection(alreadyVisible)
        foreground = Set(context.filter { $0.value.app == app }.keys).subtracting(alreadyVisible)
        checking = true
        recheck = Date().addingTimeInterval(1)
        refresh()
        let inspect = inspectTabs
        inspections = Task { [weak self] in
            let metadata = await Task.detached(priority: .utility) { inspect(app) }.value
            guard let self, !Task.isCancelled else { return }
            self.checking = false
            self.foreground = Set(self.context.compactMap { id, target in
                guard target.app == app, Self.matches(metadata[target.tty], app: app, tty: target.tty) else { return nil }
                return id
            })
            // Missing metadata is not proof of focus loss. Require a confirmed active
            // tab and the actual target in the same snapshot before upgrading.
            self.inactiveTabs = []
            if metadata.values.contains(where: { $0.terminalApp == app && $0.isActiveTab && $0.isFocusedWindow }) {
                self.inactiveTabs = Set(self.context.compactMap { id, target in
                    guard target.app == app, let tab = metadata[target.tty],
                          tab.terminalApp == app, tab.tty == target.tty,
                          !self.foreground.contains(id) else { return nil }
                    return id
                })
            }
            // Bound the recheck to one snapshot, never a polling loop.
            self.recheck = allowRecheck && (!self.foreground.isEmpty || !self.inactiveTabs.isEmpty)
                ? Date().addingTimeInterval(60) : nil
            self.refresh()
        }
    }

    func hidePreview() {
        queue.hide()
        refresh()
    }

    func viewed(_ id: UInt64) {
        queue.acknowledge(id)
        context = context.filter { $0.value.event != id }
        if context.isEmpty {
            inspections?.cancel()
            recheck = nil
            checking = false
            foreground = []
            inactiveTabs = []
        }
        refresh()
    }

    func hold(_ value: Bool) {
        queue.hold(value, now: Date())
        refresh()
    }

    private func refresh() {
        let now = Date()
        if !suspended, watchingIdle, preferences.recap, preferences.enabled,
           !queue.pending.isEmpty, idleDuration() >= 120 {
            interrupt("idle", active: true)
            return
        }
        let previous = Set(queue.peek.map(\.id))
        let background = backgroundHosts
        let suppressed = preferences.suppressFrontmost ? foreground.subtracting(background) : []
        let next = queue.advance(now: now, preferences: preferences, foreground: suppressed,
                                 background: background, paused: paused || suspended)
        let waiting = preferences.persistent && !paused && !suspended ? queue.pending.filter {
            queue.permits($0, at: now) && preferences.allows($0) && ($0.wasShown || $0.seen) && !suppressed.contains($0.workflowID)
        } : []
        if waiting != reminders { reminders = waiting }
        displayRevision &+= 1
        onVisibilityChanged?()
        if let deliver {
            let valid = queue.allEvents.filter {
                queue.permits($0, at: now) && !$0.seen && preferences.allows($0) && !suspended && !suppressed.contains($0.workflowID)
            }
            deliver(queue.peek.filter { !previous.contains($0.id) }, Set(valid.map(\.id)), preferences, language)
        }
        // Only wake while a user who was idle could have missed a request.
        let idleWake = interruptions == ["idle"]
            ? min(deadline ?? .distantFuture, now.addingTimeInterval(4)) : nil
        let progressWake = suspended || onProgressDeadline == nil ? nil : queue.nextProgressCheck
        let snoozeWake = suspended ? nil : queue.nextSnooze
        // Retained terminal tabs should not keep the compact island alive.
        let resultWake = queue.allEvents.lazy.filter(\.isResult)
            .map { $0.since.addingTimeInterval(AttentionQueue.resultLifetime) }.filter { $0 > now }.min()
        let wake = [next, recheck, idleWake, progressWake, snoozeWake, resultWake].compactMap { $0 }.min()
        guard wake != deadline else { return }
        deadline = wake
        timer?.cancel()
        guard let wake else { return }
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, wake.timeIntervalSinceNow))) }
            catch { return }
            guard let self, !Task.isCancelled else { return }
            self.deadline = nil
            if self.interruptions.contains("idle"), self.idleDuration() < 120 {
                self.userReturned()
                return
            }
            if let due = self.queue.nextProgressCheck, due <= Date(), let update = self.onProgressDeadline {
                update()
                return
            }
            if let recheck = self.recheck, recheck <= Date() {
                self.recheck = nil
                if !self.checking {
                    self.inspectForeground(allowRecheck: false)
                    return
                }
                self.inspections?.cancel()
                self.checking = false
                self.foreground = []
                self.inactiveTabs = []
            }
            self.refresh()
        }
    }
}
