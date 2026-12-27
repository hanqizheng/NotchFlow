import AppKit
import Darwin
import Foundation
import NotchFlowCore

/// Only the serial discovery queue touches process and window APIs. Each scan
/// works from a value snapshot. Stopping or reconfiguring invalidates its result.
@MainActor
public final class ITermTabSyncMonitor {
    private let store: WorkflowStore
    private let scanQueue = DispatchQueue(label: "com.notchflow.terminal.tabsync", qos: .utility)
    typealias Snapshot = (tabs: [DiscoveredTerminalTab], unavailableHosts: Set<HostAppKind>)
    typealias Discover = @Sendable (Set<TerminalAppKind>, Set<HostAppKind>, [String: TerminalWindowTabMeta]) -> Snapshot?
    private let discover: Discover
    private var state = ScanState()
    private var generation: UInt64 = 0
    private var scanning = false
    private var pendingForce = false
    private var pendingWindows = false
    private var timer: DispatchSourceTimer?
    private var processWatchers: [pid_t: DispatchSourceProcess] = [:]
    private var workspaceObservers: [NSObjectProtocol] = []
    private var lastSnapshot: [DiscoveredTerminalTab]?
    private var lastUnavailableHosts = Set<HostAppKind>()
    private var isRunning = false
    private let exitDebouncer = ProcessExitDebouncer()

    public convenience init(store: WorkflowStore) {
        self.init(store: store, discover: TerminalSessionDiscovery.discoverSnapshot)
    }

    init(store: WorkflowStore, discover: @escaping Discover) {
        self.store = store
        self.discover = discover

        store.manualSync = { [weak self] in
            guard let self else { return "—" }
            return await self.scan(manual: true, force: true, windows: true)
        }
    }

    public func start() {
        guard !isRunning else { return }
        isRunning = true

        triggerReconcile(forceApply: true, refreshWindows: true)

        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + .milliseconds(1500), repeating: .milliseconds(1500), leeway: .milliseconds(300))
        t.setEventHandler { [weak self] in
            self?.triggerReconcile(forceApply: false, refreshWindows: false)
        }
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
        generation &+= 1
        isRunning = false
        scanning = false
        pendingForce = false
        pendingWindows = false
        exitDebouncer.cancel()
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
        state = ScanState()
        lastSnapshot = nil
        lastUnavailableHosts.removeAll()
    }

    public func triggerReconcile(forceApply: Bool = true, refreshWindows: Bool = true) {
        guard isRunning else { return }
        if scanning {
            pendingForce = pendingForce || forceApply
            pendingWindows = pendingWindows || refreshWindows
            return
        }
        let token = generation
        scanning = true
        Task { [weak self] in
            guard let self, self.generation == token else { return }
            _ = await self.scan(manual: false, force: forceApply, windows: refreshWindows)
        }
    }

    private func scan(manual: Bool, force: Bool, windows: Bool) async -> String {
        let settingsStore = store.settingsStore
        let zh = settingsStore.language == .zhHans
        let cancelled = zh ? "同步已取消，设置已更改" : "Sync cancelled after a settings change"
        let previous = generation
        settingsStore.reloadIfChanged()
        guard previous == generation else { return cancelled }
        if manual { generation &+= 1 } // supersede a queued automatic scan
        let token = generation
        scanning = true
        defer {
            if generation == token {
                scanning = false
                let forceAgain = pendingForce, inspectAgain = pendingWindows
                pendingForce = false
                pendingWindows = false
                if forceAgain || inspectAgain {
                    triggerReconcile(forceApply: forceAgain, refreshWindows: inspectAgain)
                }
            }
        }
        let settings = settingsStore.settings
        guard settings.terminalTrackingEnabled, manual || (isRunning && settings.syncExistingTerminalTabsOnLaunch)
        else { return cancelled }
        let started = Date()
        let result = await withCheckedContinuation { continuation in
            scanQueue.async { [state, discover] in
                var worker = state
                let outcome = worker.scan(settings, force: force, windows: windows, discover: discover)
                continuation.resume(returning: (worker, outcome))
            }
        }
        guard generation == token, settingsStore.terminalTrackingEnabled else { return cancelled }
        state = result.0
        switch result.1 {
        case .unchanged: return ""
        case .failed: return zh ? "读取进程失败，已保留当前任务" : "Process scan failed. Current tasks kept."
        case let .ready(snapshot, due):
            let tabs = snapshot.tabs, unavailable = snapshot.unavailableHosts
            guard force || due || tabs != lastSnapshot || unavailable != lastUnavailableHosts else {
                if let date = store.engine.nextHostRecheck {
                    state.deadline = min(date, state.deadline ?? date)
                }
                return ""
            }
            lastSnapshot = tabs
            lastUnavailableHosts = unavailable
            let before = manual ? store.activeWorkflows : []
            let counts = store.reconcileITermTabs(tabs, unavailableHosts: unavailable, manual: manual,
                                                  snapshotStartedAt: started)
            if isRunning { syncProcessExitWatchers(for: tabs) }
            if let date = store.engine.nextHostRecheck {
                state.deadline = min(date, state.deadline ?? date)
            }
            guard manual else { return "" }
            if unavailable.isEmpty && before == store.activeWorkflows {
                return zh ? "已同步，任务无变化" : "Synced · No changes"
            }
            let changes = zh ? "已同步，新增 \(counts.added)，移除 \(counts.removed)"
                             : "Synced · \(counts.added) added, \(counts.removed) removed"
            guard !unavailable.isEmpty else { return changes }
            return changes + (zh ? "，\(unavailable.count) 个来源暂不可用" : " · \(unavailable.count) sources unavailable")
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
        for pid in desiredPids where processWatchers[pid] == nil {
            let source = DispatchSource.makeProcessSource(
                identifier: pid,
                eventMask: .exit,
                queue: queue
            )
            source.setEventHandler { @Sendable [weak self] in
                Task { @MainActor [weak self] in self?.scheduleExitScan() }
            }
            source.resume()
            processWatchers[pid] = source
        }
    }

    private func scheduleExitScan() {
        guard isRunning else { return }
        exitDebouncer.schedule { [weak self] in
            self?.triggerReconcile(forceApply: true, refreshWindows: false)
        }
    }
}

private struct ScanState: Sendable {
    private var fingerprint: [String] = []
    private var metadata: [String: TerminalWindowTabMeta] = [:]
    private var agents: [pid_t: BrandKind] = [:]
    private var conversations = Set<String>()
    var deadline: Date?

    enum Outcome: Sendable {
        case unchanged, failed
        case ready(ITermTabSyncMonitor.Snapshot, due: Bool)
    }

    mutating func scan(_ settings: NotchFlowSettings, force: Bool, windows: Bool,
                       discover: ITermTabSyncMonitor.Discover) -> Outcome {
        let terminals = settings.enabledTerminalSet, hosts = settings.enabledHostAppSet
        let next = TerminalSessionDiscovery.quickTabFingerprint(
            enabledTerminals: terminals, enabledHostApps: hosts, resolvedAgents: agents,
            activeAntigravityIDs: conversations
        )
        let now = Date()
        let due = deadline.map { now >= $0 } ?? false
        guard force || windows || due || next != fingerprint else { return .unchanged }

        if settings.enableWindowAutomation {
            let apps = terminals.filter(\.supportsWindowAutomation)
            if !apps.isEmpty && (windows || Self.ttyKeys(from: next) != Self.ttyKeys(from: fingerprint)) {
                metadata = TerminalWindowInspector.inspectWindows(for: apps)
            }
        } else { metadata = [:] }
        fingerprint = next
        guard let snapshot = discover(terminals, hosts, metadata) else {
            deadline = now.addingTimeInterval(5)
            return .failed
        }

        agents.removeAll(keepingCapacity: true)
        conversations.removeAll(keepingCapacity: true)
        var nextCheck: Date? = snapshot.unavailableHosts.isEmpty ? nil : now.addingTimeInterval(15)
        for tab in snapshot.tabs {
            if let id = tab.antigravityConversationID { conversations.insert(id) }
            if tab.brand.isAIAgent, tab.terminalApp != nil { agents[tab.pid] = tab.brand }
            guard !tab.brand.isAIAgent, !tab.isIdleShell, tab.isActivelyExecuting else { continue }
            let matureAt = tab.startedAt.addingTimeInterval(Double(settings.terminalDurationThresholdSeconds))
            if matureAt > now { nextCheck = min(nextCheck ?? matureAt, matureAt) }
        }
        deadline = nextCheck
        return .ready(snapshot, due: due)
    }

    private static func ttyKeys(from fp: [String]) -> [String] {
        fp.compactMap { entry in
            guard !entry.hasPrefix("agent:"), !entry.hasPrefix("ade:") else { return nil }
            let parts = entry.split(separator: "|", maxSplits: 2)
            guard parts.count >= 2 else { return nil }
            return "\(parts[0])|\(parts[1])"
        }
    }
}
