import AppKit
import Darwin
import Foundation
import NotchFlowCore

/// Ultra-low-overhead continuous multi-terminal tab lifecycle monitor:
/// 1. Uses kernel `DispatchSource.makeProcessSource(..., eventMask: .exit)` on each open tab's shell
///    and foreground PIDs so closing a tab or exiting a CLI reconciles instantaneously (0% CPU).
/// 2. Runs a gentle background `.utility` timer (every 1.5s) with a zero-disk-read kernel + mtime
///    fingerprint fast path, dispatching to the main actor ONLY when the tab snapshot actually changes
///    or a running command crosses the user's duration threshold.
/// 3. Queries terminal window/tab layout ONLY on topology changes or terminal app activation (never polled),
///    and only when the user enables Window Automation.
@MainActor
public final class ITermTabSyncMonitor {
    private let store: WorkflowStore
    private let scanQueue = DispatchQueue(label: "com.notchflow.terminal.tabsync", qos: .utility)
    private let stateBox = ScanStateBox()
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

        triggerReconcile(forceApply: true, refreshWindows: true)

        let queue = scanQueue
        let box = stateBox
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + .milliseconds(1500), repeating: .milliseconds(1500), leeway: .milliseconds(300))
        t.setEventHandler(handler: Self.makeBackgroundScanBlock(
            monitor: self,
            stateBox: box,
            forceApply: false,
            refreshWindows: false
        ))
        t.resume()
        self.timer = t

        let nc = NSWorkspace.shared.notificationCenter
        let launchObs = nc.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let bundleId = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            let isTrackedTerminal = TerminalAppKind.from(bundleIdentifier: bundleId) != nil
            let isTrackedADE = bundleId.map { bid in
                HostAppKind.allCases.contains(where: { $0.bundleIdentifiers.contains(bid) })
            } ?? false
            if isTrackedTerminal || isTrackedADE {
                Task { @MainActor [weak self] in
                    self?.triggerReconcile(forceApply: true, refreshWindows: isTrackedTerminal)
                }
            }
        }
        let actObs = nc.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let bundleId = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            if TerminalAppKind.from(bundleIdentifier: bundleId) != nil {
                Task { @MainActor [weak self] in
                    self?.triggerReconcile(forceApply: false, refreshWindows: true)
                }
            }
        }
        let termObs = nc.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let bundleId = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            let isTrackedTerminal = TerminalAppKind.from(bundleIdentifier: bundleId) != nil
            let isTrackedADE = bundleId.map { bid in
                HostAppKind.allCases.contains(where: { $0.bundleIdentifiers.contains(bid) })
            } ?? false
            if isTrackedTerminal || isTrackedADE {
                Task { @MainActor [weak self] in
                    self?.triggerReconcile(forceApply: true, refreshWindows: isTrackedTerminal)
                }
            }
        }
        workspaceObservers = [launchObs, actObs, termObs]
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
        stateBox.clear()
        lastSnapshotSignature.removeAll()
    }

    public func triggerReconcile(forceApply: Bool = true, refreshWindows: Bool = true) {
        let box = stateBox
        scanQueue.async(execute: Self.makeBackgroundScanBlock(
            monitor: self,
            stateBox: box,
            forceApply: forceApply,
            refreshWindows: refreshWindows
        ))
    }

    private nonisolated static func makeBackgroundScanBlock(
        monitor: ITermTabSyncMonitor,
        stateBox: ScanStateBox,
        forceApply: Bool,
        refreshWindows: Bool
    ) -> @Sendable () -> Void {
        { [weak monitor] in
            guard let monitor else { return }
            Self.performBackgroundScan(
                monitor: monitor,
                stateBox: stateBox,
                forceApply: forceApply,
                refreshWindows: refreshWindows
            )
        }
    }

    private nonisolated static func performBackgroundScan(
        monitor: ITermTabSyncMonitor,
        stateBox: ScanStateBox,
        forceApply: Bool,
        refreshWindows: Bool
    ) {
        let settings = SettingsRepository.load()
        guard settings.terminalTrackingEnabled, settings.syncExistingTerminalTabsOnLaunch else {
            return
        }

        let enabledTerminals = settings.enabledTerminalSet
        let enabledHostApps = settings.enabledHostAppSet

        let fp = TerminalSessionDiscovery.quickTabFingerprint(
            enabledTerminals: enabledTerminals,
            enabledHostApps: enabledHostApps
        )
        let now = Date()
        let topologyChanged = !stateBox.isSameFingerprint(fp)
        let hasPendingThresholdCommand = stateBox.hasPendingThreshold(at: now)

        if !forceApply && !topologyChanged && !refreshWindows && !hasPendingThresholdCommand {
            return
        }
        let ttyTopologyChanged = !stateBox.isSameTTYTopology(fp)
        stateBox.setFingerprint(fp)

        // Event-driven window metadata query: ONLY when user opted in AND (TTY topology changed, window focus changed, or forced).
        // Claude session file mtime updates alone must not spawn AppleScript `osascript` polls.
        let windowMeta: [String: TerminalWindowTabMeta]
        if settings.enableWindowAutomation {
            let automationApps = enabledTerminals.filter(\.supportsWindowAutomation)
            if !automationApps.isEmpty && (ttyTopologyChanged || refreshWindows || forceApply) {
                let fresh = TerminalWindowInspector.inspectWindows(for: automationApps)
                stateBox.setWindowMeta(fresh)
                windowMeta = fresh
            } else {
                windowMeta = stateBox.windowMeta()
            }
        } else {
            stateBox.setWindowMeta([:])
            windowMeta = [:]
        }

        let tabs = TerminalSessionDiscovery.discoverExistingTabs(
            enabledTerminals: enabledTerminals,
            enabledHostApps: enabledHostApps,
            windowMetadata: windowMeta
        )

        // Track whether any non-agent running command is still younger than the duration threshold
        // so the background timer re-checks once it matures even without a process-table change.
        let threshold = Double(max(0, settings.terminalDurationThresholdSeconds))
        let nextMaturity: Date? = tabs.compactMap { tab -> Date? in
            guard !tab.brand.isAIAgent, !tab.isIdleShell, tab.isActivelyExecuting else { return nil }
            let matureAt = tab.startedAt.addingTimeInterval(threshold)
            return matureAt > now ? matureAt : nil
        }.min()
        stateBox.setNextPendingMaturity(nextMaturity)

        let signature = tabs.map { tab in
            let signalStamp: String
            switch tab.liveSignal {
            case .none:
                signalStamp = "none"
            case .running:
                signalStamp = "run"
            case .waiting(let kind, let action, let detail):
                signalStamp = "wait:\(kind.rawValue):\(action ?? ""):\(detail ?? "")"
            case .idle(let since):
                signalStamp = "idle:\(Int(since.timeIntervalSince1970))"
            }
            let matureFlag = (!tab.brand.isAIAgent && !tab.isIdleShell && tab.isActivelyExecuting)
                ? (now.timeIntervalSince(tab.startedAt) >= threshold ? "1" : "0")
                : "1"
            let winPart = "\(tab.windowId ?? ""):\(tab.windowIndex ?? 0):\(tab.tabIndex ?? 0):\(tab.isInFocusedWindow)"
            let hostPart = tab.terminalApp?.rawValue ?? tab.hostApp?.groupKey ?? "none"
            return "\(tab.workflowId)|\(hostPart)|\(tab.brand.rawValue)|\(tab.title)|\(tab.pid)|\(tab.shellPid)|\(tab.isActivelyExecuting)|\(tab.isIdleShell)|\(matureFlag)|\(winPart)|\(signalStamp)"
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

        for (pid, source) in processWatchers where !desiredPids.contains(pid) {
            source.cancel()
            processWatchers.removeValue(forKey: pid)
        }

        let queue = scanQueue
        let box = stateBox
        for pid in desiredPids where processWatchers[pid] == nil {
            let source = DispatchSource.makeProcessSource(
                identifier: pid,
                eventMask: .exit,
                queue: queue
            )
            source.setEventHandler(handler: Self.makeExitDebounceBlock(
                monitor: self,
                queue: queue,
                stateBox: box
            ))
            source.resume()
            processWatchers[pid] = source
        }
    }

    private nonisolated static func makeExitDebounceBlock(
        monitor: ITermTabSyncMonitor,
        queue: DispatchQueue,
        stateBox: ScanStateBox
    ) -> @Sendable () -> Void {
        { [weak monitor] in
            guard let monitor else { return }
            queue.asyncAfter(
                deadline: .now() + .milliseconds(120),
                execute: Self.makeBackgroundScanBlock(
                    monitor: monitor,
                    stateBox: stateBox,
                    forceApply: true,
                    refreshWindows: true
                )
            )
        }
    }
}

private final class ScanStateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var fingerprint: [String] = []
    private var cachedWindowMeta: [String: TerminalWindowTabMeta] = [:]
    private var nextPendingMaturity: Date?

    func isSameFingerprint(_ candidate: [String]) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return fingerprint == candidate
    }

    /// Compares only the TTY set (terminal app + tty dev) so subprocess churn or Claude session JSON
    /// mtime updates do not needlessly re-invoke AppleScript window inspection.
    func isSameTTYTopology(_ candidate: [String]) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return Self.ttyKeys(from: fingerprint) == Self.ttyKeys(from: candidate)
    }

    private static func ttyKeys(from fp: [String]) -> [String] {
        fp.compactMap { entry in
            guard !entry.hasPrefix("agent:") && !entry.hasPrefix("ade:") else { return nil }
            let parts = entry.split(separator: "|", maxSplits: 2)
            guard parts.count >= 2 else { return nil }
            return "\(parts[0])|\(parts[1])"
        }
    }

    func setFingerprint(_ newValue: [String]) {
        lock.lock()
        fingerprint = newValue
        lock.unlock()
    }

    func windowMeta() -> [String: TerminalWindowTabMeta] {
        lock.lock()
        defer { lock.unlock() }
        return cachedWindowMeta
    }

    func setWindowMeta(_ meta: [String: TerminalWindowTabMeta]) {
        lock.lock()
        cachedWindowMeta = meta
        lock.unlock()
    }

    func setNextPendingMaturity(_ date: Date?) {
        lock.lock()
        nextPendingMaturity = date
        lock.unlock()
    }

    func hasPendingThreshold(at now: Date) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let nextPendingMaturity else { return false }
        return now >= nextPendingMaturity
    }

    func clear() {
        lock.lock()
        fingerprint.removeAll()
        cachedWindowMeta.removeAll()
        nextPendingMaturity = nil
        lock.unlock()
    }
}
