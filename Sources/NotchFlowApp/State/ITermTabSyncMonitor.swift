import AppKit
import Darwin
import Foundation
import NotchFlowCore

/// Ultra-low-overhead continuous iTerm2 tab lifecycle monitor:
/// 1. Uses kernel `DispatchSource.makeProcessSource(..., eventMask: .exit)` on each open tab's shell
///    and foreground PIDs so closing an iTerm2 tab or exiting an AI CLI reconciles instantaneously (0% CPU).
/// 2. Runs a gentle background `.utility` timer (every 3.5s) with a zero-disk-IO kernel fingerprint fast path
///    and reacts to app focus changes to detect newly opened iTerm2 tabs or newly launched CLI brands,
///    dispatching to the main actor ONLY when the tab snapshot actually changes.
@MainActor
public final class ITermTabSyncMonitor {
    private let store: WorkflowStore
    private let scanQueue = DispatchQueue(label: "com.notchflow.iterm.tabsync", qos: .utility)
    private let fingerprintBox = FingerprintBox()
    private var timer: DispatchSourceTimer?
    private var processWatchers: [pid_t: DispatchSourceProcess] = [:]
    private var workspaceObservers: [NSObjectProtocol] = []
    private var lastSnapshotSignature: [String] = []
    private var isRunning = false

    public init(store: WorkflowStore) {
        self.store = store
    }

    public func start() {
        guard !isRunning else { return }
        isRunning = true

        // Immediate sync on start
        triggerReconcile(forceApply: true)

        // Low-frequency background timer (1.5s) using a zero-disk-read kernel + mtime fingerprint fast path
        let queue = scanQueue
        let fpBox = fingerprintBox
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + .milliseconds(1500), repeating: .milliseconds(1500), leeway: .milliseconds(300))
        t.setEventHandler(handler: Self.makeBackgroundScanBlock(monitor: self, fingerprintBox: fpBox, forceApply: false))
        t.resume()
        self.timer = t

        // Reconcile immediately when switching to iTerm2 or when iTerm2 terminates
        let nc = NSWorkspace.shared.notificationCenter
        let actObs = nc.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let bundleId = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            if bundleId == "com.googlecode.iterm2" {
                Task { @MainActor [weak self] in
                    self?.triggerReconcile(forceApply: false)
                }
            }
        }
        let termObs = nc.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let bundleId = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            if bundleId == "com.googlecode.iterm2" {
                Task { @MainActor [weak self] in
                    self?.triggerReconcile(forceApply: true)
                }
            }
        }
        workspaceObservers = [actObs, termObs]
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        timer?.cancel()
        timer = nil
        for source in processWatchers.values {
            source.cancel()
        }
        processWatchers.removeAll()
        let nc = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers {
            nc.removeObserver(obs)
        }
        workspaceObservers.removeAll()
        fingerprintBox.clear()
        lastSnapshotSignature.removeAll()
    }

    public func triggerReconcile(forceApply: Bool = true) {
        let fpBox = fingerprintBox
        scanQueue.async(execute: Self.makeBackgroundScanBlock(monitor: self, fingerprintBox: fpBox, forceApply: forceApply))
    }

    private nonisolated static func makeBackgroundScanBlock(
        monitor: ITermTabSyncMonitor,
        fingerprintBox: FingerprintBox,
        forceApply: Bool
    ) -> @Sendable () -> Void {
        { [weak monitor] in
            guard let monitor else { return }
            Self.performBackgroundScan(monitor: monitor, fingerprintBox: fingerprintBox, forceApply: forceApply)
        }
    }

    private nonisolated static func performBackgroundScan(
        monitor: ITermTabSyncMonitor,
        fingerprintBox: FingerprintBox,
        forceApply: Bool
    ) {
        // Fast path: single-sysctl TTY + foreground PID fingerprint (zero file I/O, zero argv/cwd lookups)
        let fp = ITermSessionDiscovery.quickTabFingerprint()
        if !forceApply && fingerprintBox.isSame(as: fp) {
            return
        }
        fingerprintBox.set(fp)

        let tabs = ITermSessionDiscovery.discoverExistingTabs()
        let signature = tabs.map {
            let idleStamp = $0.hostIdleAt.map { Int($0.timeIntervalSince1970) } ?? 0
            return "\($0.workflowId)|\($0.brand.rawValue)|\($0.title)|\($0.pid)|\($0.shellPid)|\($0.isActivelyExecuting)|\(idleStamp)"
        }

        Task { @MainActor [weak monitor] in
            guard let monitor, monitor.isRunning else { return }
            guard monitor.store.settingsStore.terminalTrackingEnabled,
                  monitor.store.settingsStore.syncExistingTerminalTabsOnLaunch else {
                return
            }

            if forceApply || signature != monitor.lastSnapshotSignature {
                monitor.lastSnapshotSignature = signature
                monitor.store.reconcileITermTabs(tabs)
                monitor.syncProcessExitWatchers(for: tabs)
            }
        }
    }

    private func syncProcessExitWatchers(for tabs: [DiscoveredTerminalTab]) {
        var desiredPids = Set<pid_t>()
        for tab in tabs {
            if tab.shellPid > 1 { desiredPids.insert(tab.shellPid) }
            if tab.pid > 1 { desiredPids.insert(tab.pid) }
        }

        // Cancel watchers for PIDs no longer present
        for (pid, source) in processWatchers where !desiredPids.contains(pid) {
            source.cancel()
            processWatchers.removeValue(forKey: pid)
        }

        // Attach zero-CPU kernel exit watchers for newly discovered PIDs
        let queue = scanQueue
        let fpBox = fingerprintBox
        for pid in desiredPids where processWatchers[pid] == nil {
            let source = DispatchSource.makeProcessSource(
                identifier: pid,
                eventMask: .exit,
                queue: queue
            )
            source.setEventHandler(handler: Self.makeExitDebounceBlock(
                monitor: self,
                queue: queue,
                fingerprintBox: fpBox
            ))
            source.resume()
            processWatchers[pid] = source
        }
    }

    private nonisolated static func makeExitDebounceBlock(
        monitor: ITermTabSyncMonitor,
        queue: DispatchQueue,
        fingerprintBox: FingerprintBox
    ) -> @Sendable () -> Void {
        { [weak monitor] in
            guard let monitor else { return }
            // Brief 120ms debounce so child + shell exits settle together when closing a tab
            queue.asyncAfter(
                deadline: .now() + .milliseconds(120),
                execute: Self.makeBackgroundScanBlock(monitor: monitor, fingerprintBox: fingerprintBox, forceApply: true)
            )
        }
    }
}

private final class FingerprintBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: [String] = []

    func isSame(as candidate: [String]) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return value == candidate
    }

    func set(_ newValue: [String]) {
        lock.lock()
        value = newValue
        lock.unlock()
    }

    func clear() {
        lock.lock()
        value.removeAll()
        lock.unlock()
    }
}
