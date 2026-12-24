import Foundation

/// Minimal process snapshot passed from `TerminalSessionDiscovery` to `HostAppAdapter`s
/// so every host adapter shares a single `sysctl` pass with zero extra process scans.
public struct HostProcessSnapshot: Sendable, Equatable {
    public let pid: pid_t
    public let ppid: pid_t
    public let comm: String

    public init(pid: pid_t, ppid: pid_t, comm: String) {
        self.pid = pid
        self.ppid = ppid
        self.comm = comm
    }
}

/// Canonical per-ADE / IDE host integration contract mirroring `AgentAdapter`.
/// Isolates host-specific process detection, stat-only change fingerprinting, session discovery,
/// and quit-eviction authority behind a single protocol so `TerminalSessionDiscovery`,
/// `WorkflowEngine`, and `ITermTabSyncMonitor` never hardcode host-specific logic.
public protocol HostAppAdapter: Sendable {
    var hostApp: HostAppKind { get }

    /// Returns true if the host application is currently running (used to decide whether its sessions
    /// should be surfaced or evicted on quit).
    func isHostRunning(in processes: [HostProcessSnapshot]) -> Bool

    /// Returns the primary host PID(s) that `ITermTabSyncMonitor` should watch with
    /// `DispatchSource.makeProcessSource(.exit)` for instantaneous quit reconciliation (0% CPU).
    func hostWatchPids(in processes: [HostProcessSnapshot]) -> [pid_t]

    /// Stat-only fingerprint entries for `quickTabFingerprint` (zero DB/file content reads when idle).
    /// Entries are automatically prefixed with `"ade:<host>:"` by `HostAppAdapterRegistry`.
    func watchFingerprint(in processes: [HostProcessSnapshot], homeDir: URL) -> [String]

    /// Discovers currently open sessions belonging to this host.
    /// Returning `[]` when `isHostRunning` is `false` causes `WorkflowEngine` to evict stale cards
    /// for this authoritative host cleanly.
    func discoverTabs(
        in processes: [HostProcessSnapshot],
        homeDir: URL,
        stateDir: URL,
        now: Date
    ) -> [DiscoveredTerminalTab]

    /// nil means no authoritative snapshot was available. An empty array confirms closure.
    func tabSnapshot(in processes: [HostProcessSnapshot], homeDir: URL, stateDir: URL,
                     now: Date) -> [DiscoveredTerminalTab]?
}

public extension HostAppAdapter {
    func tabSnapshot(in processes: [HostProcessSnapshot], homeDir: URL, stateDir: URL,
                     now: Date) -> [DiscoveredTerminalTab]? {
        discoverTabs(in: processes, homeDir: homeDir, stateDir: stateDir, now: now)
    }
}

/// Central registry of ADE / IDE host adapters (parallel to `AgentAdapterRegistry`).
/// Hosts registered here are authoritative during reconciliation: when a registered host exits
/// or closes all tabs, its cards are automatically evicted; hosts without a registered adapter
/// (e.g. Cursor/VS Code/Zed receiving hook IPC only) stay preserved during reconciliation.
public enum HostAppAdapterRegistry {
    public static let allAdapters: [any HostAppAdapter] = [
        OrcaHostAdapter()
    ]

    /// Host kinds that have a registered discovery adapter and can authoritatively report open/closed state.
    public static var authoritativeHosts: Set<HostAppKind> {
        Set(allAdapters.map(\.hostApp))
    }

    public static func adapter(for hostApp: HostAppKind) -> (any HostAppAdapter)? {
        allAdapters.first(where: { $0.hostApp == hostApp })
    }

    public static func watchFingerprints(
        in processes: [HostProcessSnapshot],
        enabledHostApps: Set<HostAppKind> = Set(HostAppKind.allCases),
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [String] {
        var result: [String] = []
        for adapter in allAdapters {
            let enabled = enabledHostApps.contains(adapter.hostApp)
            let running = enabled && adapter.isHostRunning(in: processes)
            result.append("ade:\(adapter.hostApp.rawValue):running:\(running ? 1 : 0)")
            guard running else { continue }
            for entry in adapter.watchFingerprint(in: processes, homeDir: homeDir) {
                result.append("ade:\(adapter.hostApp.rawValue):\(entry)")
            }
        }
        return result
    }

    public static func discoverAllTabs(
        in processes: [HostProcessSnapshot],
        enabledHostApps: Set<HostAppKind> = Set(HostAppKind.allCases),
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser,
        stateDir: URL = HookBridgeProcessor.defaultStateDir,
        now: Date = Date()
    ) -> (tabs: [DiscoveredTerminalTab], watchPids: [pid_t]) {
        let result = snapshot(in: processes, enabledHostApps: enabledHostApps, homeDir: homeDir,
                              stateDir: stateDir, now: now)
        return (result.tabs, result.watchPids)
    }

    static func snapshot(
        in processes: [HostProcessSnapshot], enabledHostApps: Set<HostAppKind>, homeDir: URL,
        stateDir: URL = HookBridgeProcessor.defaultStateDir, now: Date
    ) -> (tabs: [DiscoveredTerminalTab], watchPids: [pid_t], unavailable: Set<HostAppKind>) {
        var unavailable = Set<HostAppKind>()
        var allTabs: [DiscoveredTerminalTab] = []
        var allWatchPids: [pid_t] = []
        for adapter in allAdapters {
            guard enabledHostApps.contains(adapter.hostApp),
                  adapter.isHostRunning(in: processes) else { continue }
            allWatchPids.append(contentsOf: adapter.hostWatchPids(in: processes))
            if let tabs = adapter.tabSnapshot(
                in: processes,
                homeDir: homeDir,
                stateDir: stateDir,
                now: now
            ) {
                allTabs.append(contentsOf: tabs)
            } else {
                unavailable.insert(adapter.hostApp)
            }
        }
        return (allTabs, allWatchPids, unavailable)
    }
}
