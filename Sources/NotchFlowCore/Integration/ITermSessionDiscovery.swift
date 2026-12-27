import Darwin
import Foundation

public struct DiscoveredTerminalTab: Sendable, Equatable {
    public let workflowId: String
    /// A workflow ID may be truncated in old hook caches. Always watch the
    /// native conversation filename obtained by the adapter's full scan.
    public let antigravityConversationID: String?
    public let tty: String
    /// Process ID of the tab's root shell (or foreground process) for lifecycle exit monitoring.
    public let shellPid: pid_t
    public let pid: pid_t
    public let brand: BrandKind
    public let title: String
    public let subtitle: String?
    public let currentAction: String
    public let currentDetail: String?
    public let recentActivities: [ActivityEntry]
    public let subagents: [SubagentState]
    public let isActivelyExecuting: Bool
    /// Unified host-published real-time signal (`.waiting`, `.running`, `.idle`, or `.none`).
    public let signalAt: Date?
    public let liveSignal: HostLiveSignal
    /// Optional terminal completion status persisted from hook state (`.succeeded`, `.failed`, `.cancelled`).
    public let terminalStatus: WorkflowStatus?
    /// Optional turn completion/cancellation summary shown when settled.
    public let statusMessage: String?
    /// True when the foreground process is an idle interactive shell (zsh/bash/fish) or prompt helper.
    public let isIdleShell: Bool
    /// Raw foreground command line (e.g. `git status`, `cargo build --release`), nil for idle shells.
    public let rawCommand: String?
    /// Host terminal application that owns this TTY (nil for headless ADE-hosted sessions such as Orca).
    public let terminalApp: TerminalAppKind?
    /// Optional ADE / IDE host application owning a headless agent session (e.g. Orca).
    public let hostApp: HostAppKind?
    /// Optional window/tab topology metadata (populated when window automation is enabled and granted).
    public let windowId: String?
    public let windowTitle: String?
    public let windowIndex: Int?
    public let tabIndex: Int?
    public let isInFocusedWindow: Bool
    /// Start timestamp of the current/last task (not terminal tab open time).
    public let startedAt: Date
    /// End timestamp of the last completed task (nil while actively running).
    public let finishedAt: Date?

    /// Convenience accessor derived from `liveSignal` for callers/tests inspecting waiting attention kind.
    public var attentionKind: AttentionKind? {
        if case .waiting(let kind, _, _) = liveSignal {
            return kind
        }
        return nil
    }

    /// Convenience accessor derived from `liveSignal` for callers/tests inspecting host idle timestamp.
    public var hostIdleAt: Date? {
        if case .idle(let since) = liveSignal {
            return since
        }
        return nil
    }

    public init(
        workflowId: String,
        tty: String,
        shellPid: pid_t = 0,
        pid: pid_t,
        brand: BrandKind,
        title: String,
        subtitle: String?,
        currentAction: String,
        currentDetail: String?,
        recentActivities: [ActivityEntry] = [],
        subagents: [SubagentState] = [],
        isActivelyExecuting: Bool,
        liveSignal: HostLiveSignal? = nil,
        signalAt: Date? = nil,
        attentionKind: AttentionKind? = nil,
        terminalStatus: WorkflowStatus? = nil,
        statusMessage: String? = nil,
        isIdleShell: Bool = false,
        rawCommand: String? = nil,
        terminalApp: TerminalAppKind? = .iterm2,
        hostApp: HostAppKind? = nil,
        windowId: String? = nil,
        windowTitle: String? = nil,
        windowIndex: Int? = nil,
        tabIndex: Int? = nil,
        isInFocusedWindow: Bool = true,
        hostIdleAt: Date? = nil,
        startedAt: Date,
        finishedAt: Date? = nil,
        antigravityConversationID: String? = nil
    ) {
        self.workflowId = workflowId
        self.antigravityConversationID = brand == .antigravity && terminalApp != nil ? antigravityConversationID : nil
        self.tty = tty
        self.shellPid = shellPid > 0 ? shellPid : pid
        self.pid = pid
        self.brand = brand
        self.title = title
        self.subtitle = subtitle
        self.currentAction = currentAction
        self.currentDetail = currentDetail
        self.recentActivities = recentActivities
        self.subagents = subagents
        self.isActivelyExecuting = isActivelyExecuting
        self.signalAt = signalAt
        if let liveSignal {
            self.liveSignal = liveSignal
        } else if let attentionKind {
            self.liveSignal = .waiting(kind: attentionKind, action: currentAction, detail: currentDetail)
        } else if let hostIdleAt {
            self.liveSignal = .idle(since: hostIdleAt)
        } else {
            self.liveSignal = .none
        }
        self.terminalStatus = terminalStatus
        self.statusMessage = statusMessage
        self.isIdleShell = isIdleShell
        self.rawCommand = rawCommand
        self.terminalApp = terminalApp
        self.hostApp = hostApp
        self.windowId = windowId
        self.windowTitle = windowTitle
        self.windowIndex = windowIndex
        self.tabIndex = tabIndex
        self.isInFocusedWindow = isInFocusedWindow
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }

    public func withWindowMeta(_ meta: TerminalWindowTabMeta?) -> DiscoveredTerminalTab {
        guard let meta else { return self }
        return DiscoveredTerminalTab(
            workflowId: workflowId,
            tty: tty,
            shellPid: shellPid,
            pid: pid,
            brand: brand,
            title: title,
            subtitle: subtitle,
            currentAction: currentAction,
            currentDetail: currentDetail,
            recentActivities: recentActivities,
            subagents: subagents,
            isActivelyExecuting: isActivelyExecuting,
            liveSignal: liveSignal,
            signalAt: signalAt,
            terminalStatus: terminalStatus,
            statusMessage: statusMessage,
            isIdleShell: isIdleShell,
            rawCommand: rawCommand,
            terminalApp: terminalApp,
            hostApp: hostApp,
            windowId: meta.windowId,
            windowTitle: meta.windowTitle,
            windowIndex: meta.windowIndex,
            tabIndex: meta.tabIndex,
            isInFocusedWindow: meta.isFocusedWindow,
            startedAt: startedAt,
            finishedAt: finishedAt,
            antigravityConversationID: antigravityConversationID
        )
    }
}

/// Coalesce a burst of shell and foreground process exits into one scan.
@MainActor
package final class ProcessExitDebouncer {
    private var pending: Task<Void, Never>?

    package init() {}

    package func schedule(_ scan: @escaping @MainActor () -> Void) {
        cancel()
        pending = Task {
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            guard !Task.isCancelled else { return }
            scan()
        }
    }

    package func cancel() {
        pending?.cancel()
        pending = nil
    }
}

/// Discovers open terminal tabs and their foreground processes across supported macOS terminals
/// directly from the kernel process table (`sysctl` + `libproc`) with zero polling overhead.
/// Brand-specific session inspection is delegated exclusively to `AgentAdapterRegistry`.
public enum TerminalSessionDiscovery {
    private struct ProcRecord {
        let pid: pid_t
        let ppid: pid_t
        let pgid: pid_t
        let tpgid: pid_t
        let ttyDev: dev_t
        let startTime: Date
        let comm: String
    }

    /// Lightweight representation used by unit tests to verify nested PTY / background daemon filtering.
    internal struct ProcessTreeNode: Sendable {
        let pid: pid_t
        let ppid: pid_t
        let ttyDev: dev_t
        let comm: String
    }

    internal static func resolveOwnerTerminal(
        pid: pid_t,
        ttyDev: dev_t,
        nodes: [ProcessTreeNode],
        enabledTerminals: Set<TerminalAppKind> = Set(TerminalAppKind.allCases)
    ) -> TerminalAppKind? {
        let now = Date()
        let procs = nodes.map {
            ProcRecord(pid: $0.pid, ppid: $0.ppid, pgid: $0.pid, tpgid: $0.pid, ttyDev: $0.ttyDev, startTime: now, comm: $0.comm)
        }
        let byPid = Dictionary(uniqueKeysWithValues: procs.map { ($0.pid, $0) })
        let roots = terminalRootPids(from: procs, enabledTerminals: enabledTerminals)
        return ancestorTerminal(pid: pid, ttyDev: ttyDev, roots: roots, byPid: byPid)
    }

    // Internal test-forwarding helpers pointing to adapter implementations
    internal static func isBackgroundClaudeSessionJSON(_ data: Data) -> Bool {
        ClaudeAdapter.isBackgroundSessionJSON(data)
    }

    internal static func parsePiTranscriptText(
        _ text: String,
        dropLeadingPartialLine: Bool = false
    ) -> (title: String?, summary: String?, activities: [ActivityEntry])? {
        PiAdapter.parseTranscriptText(text, dropLeadingPartialLine: dropLeadingPartialLine)
    }

    internal static func inspectAntigravityWaitingState(
        conversationId: String,
        conversationsDir: URL? = nil
    ) -> AntigravityAdapter.WaitingStep? {
        AntigravityAdapter.inspectWaitingState(
            conversationId: conversationId,
            conversationsDir: conversationsDir
        )
    }

    /// Ultra-lightweight fingerprint of open terminal TTYs and their foreground PIDs (single `sysctl`,
    /// zero file reads, zero `readProcessArgs`/`readProcessCwd`). Adapter watch fingerprints are
    /// collected ONLY for brands with an active terminal process (short-circuited when idle).
    /// Also includes stat-only fingerprints for running ADE hosts (e.g. Orca).
    public static func quickTabFingerprint(
        enabledTerminals: Set<TerminalAppKind> = Set(TerminalAppKind.allCases),
        enabledHostApps: Set<HostAppKind> = Set(HostAppKind.allCases),
        resolvedAgents: [pid_t: BrandKind] = [:],
        activeAntigravityIDs: Set<String> = []
    ) -> [String] {
        guard !enabledTerminals.isEmpty || !enabledHostApps.isEmpty else { return [] }
        let procs = listAllUserProcesses()
        guard !procs.isEmpty else { return [] }

        var ttyEntries: [String] = []
        var activeComms: [String] = []
        var nodePids: [pid_t] = []
        var activeBrands = Set<BrandKind>()
        var antigravityTabs = 0

        if !enabledTerminals.isEmpty {
            let roots = terminalRootPids(from: procs, enabledTerminals: enabledTerminals)
            if !roots.isEmpty {
                let byPid = Dictionary(uniqueKeysWithValues: procs.map { ($0.pid, $0) })
                var byTTY: [dev_t: (TerminalAppKind, [ProcRecord])] = [:]
                for p in procs where p.ttyDev != 0 && p.ttyDev != -1 && p.comm != "login" {
                    if let app = ancestorTerminal(pid: p.pid, ttyDev: p.ttyDev, roots: roots, byPid: byPid) {
                        byTTY[p.ttyDev, default: (app, [])].1.append(p)
                        activeComms.append(p.comm)
                        if let brand = resolvedAgents[p.pid] {
                            activeBrands.insert(brand)
                            if brand == .antigravity { antigravityTabs += 1 }
                        }
                        if p.comm.lowercased() == "node" { nodePids.append(p.pid) }
                    }
                }
                ttyEntries = byTTY.keys.sorted().map { dev in
                    let (app, group) = byTTY[dev]!
                    let fgPids = group
                        .filter { $0.tpgid > 0 && $0.pgid == $0.tpgid }
                        .map { "\($0.pid):\($0.comm)" }
                        .sorted()
                        .joined(separator: ",")
                    return "\(app.rawValue)|\(dev)|\(group.count)|\(fgPids)"
                }
            }
        }

        activeBrands.formUnion(AgentAdapterRegistry.activeBrands(forProcessComms: activeComms))
        // A generic node process is insufficient evidence to scan every agent.
        // A newly registered Claude PID is detectable even before the next full scan.
        for pid in nodePids {
            if !activeBrands.contains(.claude) {
                let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/sessions/\(pid).json")
                if FileManager.default.fileExists(atPath: file.path) { activeBrands.insert(.claude) }
            }
        }
        // Keep full coverage if a second live tab has no matched hook state yet.
        let ids = antigravityTabs > activeAntigravityIDs.count ? [] : activeAntigravityIDs
        let adapterEntries = AgentAdapterRegistry.watchFingerprints(
            activeBrands: activeBrands, activeSessionIDs: [.antigravity: ids]
        )
        guard !enabledHostApps.isEmpty else { return ttyEntries + adapterEntries }
        let hostSnapshots = procs.map { HostProcessSnapshot(pid: $0.pid, ppid: $0.ppid, comm: $0.comm) }
        let adeEntries = HostAppAdapterRegistry.watchFingerprints(in: hostSnapshots, enabledHostApps: enabledHostApps)
        return ttyEntries + adapterEntries + adeEntries
    }

    public static func discoverExistingTabs(
        enabledTerminals: Set<TerminalAppKind> = Set(TerminalAppKind.allCases),
        enabledHostApps: Set<HostAppKind> = Set(HostAppKind.allCases),
        windowMetadata: [String: TerminalWindowTabMeta] = [:]
    ) -> [DiscoveredTerminalTab] {
        discoverSnapshot(enabledTerminals: enabledTerminals, enabledHostApps: enabledHostApps,
                         windowMetadata: windowMetadata)?.tabs ?? []
    }

    public static func discoverSnapshot(
        enabledTerminals: Set<TerminalAppKind>,
        enabledHostApps: Set<HostAppKind>,
        windowMetadata: [String: TerminalWindowTabMeta]
    ) -> (tabs: [DiscoveredTerminalTab], unavailableHosts: Set<HostAppKind>)? {
        let procs = listAllUserProcesses()
        guard !procs.isEmpty else { return nil }

        let byPid = Dictionary(uniqueKeysWithValues: procs.map { ($0.pid, $0) })
        let homeDir = FileManager.default.homeDirectoryForCurrentUser
        let homePath = homeDir.standardizedFileURL.path
        let now = Date()

        var discovered: [DiscoveredTerminalTab] = []
        var claimedWorkflowIds = Set<String>()

        if !enabledTerminals.isEmpty {
            let roots = terminalRootPids(from: procs, enabledTerminals: enabledTerminals)
            if !roots.isEmpty {
                var byTTY: [dev_t: (TerminalAppKind, [ProcRecord])] = [:]
                for p in procs where p.ttyDev != 0 && p.ttyDev != -1 && p.comm != "login" {
                    if let app = ancestorTerminal(pid: p.pid, ttyDev: p.ttyDev, roots: roots, byPid: byPid) {
                        byTTY[p.ttyDev, default: (app, [])].1.append(p)
                    }
                }

                if !byTTY.isEmpty {
                    var authoritativeTTYsByApp: [TerminalAppKind: Set<String>] = [:]
                    for (tty, meta) in windowMetadata {
                        authoritativeTTYsByApp[meta.terminalApp, default: []].insert(tty)
                    }

                    // Collect known session PIDs across registered adapters once per scan
                    var knownPidToBrand: [pid_t: BrandKind] = [:]
                    var adapters: [BrandKind: any AgentAdapter] = [:]
                    for registered in AgentAdapterRegistry.allAdapters {
                        let adapter = registered.preparedForScan(homeDir: homeDir)
                        adapters[adapter.brand] = adapter
                        for pid in adapter.knownSessionPids(homeDir: homeDir) {
                            knownPidToBrand[pid] = adapter.brand
                        }
                    }
                    let allKnownSessionPids = Set(knownPidToBrand.keys)

                    let sortedTTYs = byTTY.keys.sorted()

                    for ttyDev in sortedTTYs {
                        guard let (terminalApp, group) = byTTY[ttyDev], !group.isEmpty else { continue }
                        let ttyName = formatTTYName(ttyDev)

                        if let liveAppTTYs = authoritativeTTYsByApp[terminalApp], !liveAppTTYs.contains(ttyName) {
                            continue
                        }

                        let shellProc = group.first(where: { isIdleShell($0.comm) })
                        let foreground = selectForegroundProcess(from: group, knownSessionPids: allKnownSessionPids)
                        let rawArgs = readProcessArgs(pid: foreground.pid) ?? foreground.comm

                        let brand: BrandKind = knownPidToBrand[foreground.pid]
                            ?? BrandKind.detect(fromCommand: rawArgs)
                            ?? BrandKind.detect(fromCommand: foreground.comm)
                            ?? .terminal

                        if let adapter = adapters[brand],
                           adapter.isBackgroundWorker(pid: foreground.pid, homeDir: homeDir) {
                            continue
                        }

                        let procCwd = readProcessCwd(pid: foreground.pid)
                            ?? shellProc.flatMap { readProcessCwd(pid: $0.pid) }
                            ?? group.compactMap { readProcessCwd(pid: $0.pid) }.first
                        let normalizedCwd = procCwd.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
                        let dirName: String? = {
                            guard let normalizedCwd, normalizedCwd != homePath else { return nil }
                            return URL(fileURLWithPath: normalizedCwd).lastPathComponent
                        }()

                        let isShell = isIdleShell(foreground.comm) || isShellPromptHelper(comm: foreground.comm, rawArgs: rawArgs)

                        var workflowId = "term-tty-\(ttyName)"
                        var isExecuting = false
                        var liveSignal: HostLiveSignal = .none
                        var signalAt: Date?
                        var taskStartedAt = now
                        var taskFinishedAt: Date? = now
                        var sessionTitle: String? = nil
                        var sessionSummary: String? = nil
                        var sessionDetail: String? = nil
                        var sessionActivities: [ActivityEntry] = []
                        var sessionSubagents: [SubagentState] = []
                        var sessionTerminalStatus: WorkflowStatus? = nil
                        var sessionStatusMessage: String? = nil
                        var conversationID: String?

                        if let adapter = adapters[brand] {
                            let ctx = AgentProcessObservationContext(
                                pid: foreground.pid,
                                startTime: foreground.startTime,
                                cwd: normalizedCwd,
                                terminalTTY: ttyName,
                                claimedWorkflowIds: claimedWorkflowIds,
                                homeDir: homeDir,
                                now: now
                            )
                            var obs = adapter.observeTab(context: ctx)
                            // A second TTY must not inherit another tab's title, tools or attention.
                            if let id = obs.workflowId, claimedWorkflowIds.contains(id) {
                                obs = AgentTabObservation()
                            }
                            if let wid = obs.workflowId, !wid.isEmpty {
                                workflowId = wid
                            }
                            isExecuting = obs.isActivelyExecuting
                            liveSignal = obs.liveSignal
                            signalAt = obs.signalAt
                            if let s = obs.startedAt {
                                taskStartedAt = s
                                taskFinishedAt = obs.finishedAt
                            }
                            sessionTitle = obs.title
                            sessionSummary = obs.summary
                            sessionDetail = obs.detail
                            sessionActivities = obs.activities
                            sessionSubagents = obs.subagents
                            sessionTerminalStatus = obs.terminalStatus
                            sessionStatusMessage = obs.statusMessage
                            conversationID = obs.nativeSessionID
                        } else if !isShell {
                            isExecuting = true
                            taskStartedAt = foreground.startTime
                            taskFinishedAt = nil
                        }

                        let displayTitle: String
                        let actionText: String
                        let detailText: String?

                        if brand.isAIAgent {
                            let cleanTitle = sessionTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
                            if let cleanTitle, !cleanTitle.isEmpty {
                                displayTitle = cleanTitle
                            } else if let dirName, !dirName.isEmpty {
                                displayTitle = dirName
                            } else {
                                displayTitle = brand.displayName
                            }

                            let cleanSummary = sessionSummary?.trimmingCharacters(in: .whitespacesAndNewlines)
                            if let cleanSummary, !cleanSummary.isEmpty {
                                actionText = AgentParsingHelpers.shortText(cleanSummary, limit: 72)
                                detailText = sessionDetail
                            } else {
                                actionText = dirName ?? displayTitle
                                detailText = nil
                            }
                        } else if isShell {
                            let shellName = (shellProc?.comm ?? foreground.comm).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
                            displayTitle = dirName ?? shellName
                            actionText = shellName
                            detailText = dirName
                        } else {
                            displayTitle = AgentParsingHelpers.shortText(rawArgs, limit: 30)
                            actionText = AgentParsingHelpers.shortText(rawArgs, limit: 30)
                            detailText = rawArgs != displayTitle ? rawArgs : dirName
                        }

                        let winMeta = windowMetadata[ttyName]
                        let tab = DiscoveredTerminalTab(
                            workflowId: workflowId,
                            tty: ttyName,
                            shellPid: shellProc?.pid ?? foreground.pid,
                            pid: foreground.pid,
                            brand: brand,
                            title: displayTitle,
                            subtitle: dirName,
                            currentAction: actionText,
                            currentDetail: detailText,
                            recentActivities: sessionActivities,
                            subagents: sessionSubagents,
                            isActivelyExecuting: isExecuting,
                            liveSignal: liveSignal,
                            signalAt: signalAt,
                            terminalStatus: sessionTerminalStatus,
                            statusMessage: sessionStatusMessage,
                            isIdleShell: isShell,
                            rawCommand: isShell ? nil : rawArgs,
                            terminalApp: terminalApp,
                            hostApp: nil,
                            windowId: winMeta?.windowId,
                            windowTitle: winMeta?.windowTitle,
                            windowIndex: winMeta?.windowIndex,
                            tabIndex: winMeta?.tabIndex,
                            isInFocusedWindow: winMeta?.isFocusedWindow ?? true,
                            startedAt: taskStartedAt,
                            finishedAt: taskFinishedAt,
                            antigravityConversationID: conversationID
                        )
                        claimedWorkflowIds.insert(tab.workflowId)
                        discovered.append(tab)
                    }
                }
            }
        }

        // Discover headless ADE-hosted sessions through `HostAppAdapterRegistry` (zero host-specific logic here).
        let hostSnapshots = procs.map { HostProcessSnapshot(pid: $0.pid, ppid: $0.ppid, comm: $0.comm) }
        let adeDiscovery = HostAppAdapterRegistry.snapshot(
            in: hostSnapshots,
            enabledHostApps: enabledHostApps,
            homeDir: homeDir,
            now: now
        )
        for tab in adeDiscovery.tabs where claimedWorkflowIds.insert(tab.workflowId).inserted {
            discovered.append(tab)
        }

        // Order tabs by stable app/host group first (prevents W1/W2 swapping horizontally when focus shifts),
        // then windowId, then tabIndex, then tty.
        let sorted = discovered.sorted { lhs, rhs in
            let lApp = lhs.terminalApp?.rawValue ?? lhs.hostApp?.groupKey ?? "zzz"
            let rApp = rhs.terminalApp?.rawValue ?? rhs.hostApp?.groupKey ?? "zzz"
            if lApp != rApp { return lApp < rApp }
            let lWin = lhs.windowId ?? ""
            let rWin = rhs.windowId ?? ""
            if lWin != rWin {
                return lWin.localizedStandardCompare(rWin) == .orderedAscending
            }
            let lt = lhs.tabIndex ?? Int.max
            let rt = rhs.tabIndex ?? Int.max
            if lt != rt { return lt < rt }
            return lhs.tty < rhs.tty
        }
        return (sorted, adeDiscovery.unavailable)
    }

    // MARK: - Process Table Inspection (Darwin sysctl + libproc)

    private static func terminalRootPids(
        from procs: [ProcRecord],
        enabledTerminals: Set<TerminalAppKind>
    ) -> [pid_t: TerminalAppKind] {
        var roots: [pid_t: TerminalAppKind] = [:]
        for p in procs {
            let name = p.comm.lowercased()
            let app: TerminalAppKind
            switch name {
            case "terminal": app = .appleTerminal
            case "kitty": app = .kitty
            case "ghostty": app = .ghostty
            case "stable", "warp": app = .warp
            default:
                // p_comm is a short executable name. Avoid a localized substring
                // search for each enabled terminal on every process-table scan.
                if name.hasPrefix("ghostty-") { app = .ghostty }
                else if name.hasPrefix("warp-") { app = .warp }
                else if let match = name.withCString({ comm -> TerminalAppKind? in
                    if strstr(comm, "iterm") != nil { return .iterm2 }
                    if strstr(comm, "wezterm") != nil { return .wezterm }
                    return nil
                }) { app = match }
                else { continue }
            }
            if enabledTerminals.contains(app) { roots[p.pid] = app }
        }
        return roots
    }

    private static func ancestorTerminal(
        pid: pid_t,
        ttyDev: dev_t,
        roots: [pid_t: TerminalAppKind],
        byPid: [pid_t: ProcRecord]
    ) -> TerminalAppKind? {
        var current = pid
        var hops = 0
        while hops < 16 {
            if let app = roots[current] { return app }
            guard let rec = byPid[current], rec.ppid > 1, rec.ppid != current else {
                return nil
            }
            // If an ancestor owns a *different* controlling TTY, `pid` belongs to a nested pseudo-terminal
            // spawned by a child tool rather than a top-level terminal tab owned by the terminal app.
            if rec.pid != pid && rec.ttyDev != 0 && rec.ttyDev != -1 && rec.ttyDev != ttyDev {
                return nil
            }
            current = rec.ppid
            hops += 1
        }
        return nil
    }

    private static func listAllUserProcesses() -> [ProcRecord] {
        // Terminal and iTerm2 launch shells through a setuid login process.
        // Its real uid belongs to the user, but its effective uid is root.
        // Keep login for ancestry only, never as a command to inspect.
        let uid = getuid()
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_RUID, Int32(bitPattern: uid)]
        var size: Int = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0, size > 0 else {
            return []
        }

        let count = size / MemoryLayout<kinfo_proc>.stride
        var buffer = Array(repeating: kinfo_proc(), count: count + 32)
        size = buffer.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, u_int(mib.count), &buffer, &size, nil, 0) == 0 else {
            return []
        }

        let actualCount = size / MemoryLayout<kinfo_proc>.stride
        var result: [ProcRecord] = []
        result.reserveCapacity(actualCount)

        for i in 0..<actualCount {
            let kp = buffer[i]
            let pid = kp.kp_proc.p_pid
            guard pid > 0 else { continue }
            let ppid = kp.kp_eproc.e_ppid
            let pgid = kp.kp_eproc.e_pgid
            let tpgid = kp.kp_eproc.e_tpgid
            let ttyDev = kp.kp_eproc.e_tdev
            let tv = kp.kp_proc.p_starttime
            let start = Date(timeIntervalSince1970: Double(tv.tv_sec) + Double(tv.tv_usec) / 1_000_000.0)
            var nameTuple = kp.kp_proc.p_comm
            let comm = withUnsafePointer(to: &nameTuple) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) + 1) {
                    String(cString: $0)
                }
            }
            guard kp.kp_eproc.e_ucred.cr_uid == uid || comm == "login" else { continue }
            result.append(ProcRecord(
                pid: pid,
                ppid: ppid,
                pgid: pgid,
                tpgid: tpgid,
                ttyDev: ttyDev,
                startTime: start,
                comm: comm
            ))
        }
        return result
    }

    private static func selectForegroundProcess(
        from group: [ProcRecord],
        knownSessionPids: Set<pid_t>
    ) -> ProcRecord {
        let candidates = group.filter { p in
            let low = p.comm.lowercased()
            return low != "login" && low != "shelllauncher"
        }
        let pool = candidates.isEmpty ? group : candidates

        let fgGroup = pool.filter { $0.tpgid > 0 && $0.pgid == $0.tpgid }
        let activePool = fgGroup.isEmpty ? pool : fgGroup

        if let knownSession = activePool.last(where: { knownSessionPids.contains($0.pid) }) {
            return knownSession
        }

        let nonShells = activePool.filter { p in
            !isIdleShell(p.comm) && !isShellPromptHelper(comm: p.comm, rawArgs: nil)
        }
        if !nonShells.isEmpty {
            if let branded = nonShells.last(where: { BrandKind.detect(fromCommand: $0.comm) != nil }) {
                return branded
            }
            return nonShells.max(by: { $0.startTime < $1.startTime }) ?? nonShells[0]
        }

        if let shell = pool.first(where: { isIdleShell($0.comm) }) {
            return shell
        }
        return activePool.max(by: { $0.startTime < $1.startTime }) ?? activePool[0]
    }

    private static func isIdleShell(_ comm: String) -> Bool {
        let cleaned = comm.trimmingCharacters(in: CharacterSet(charactersIn: "-")).lowercased()
        return ["zsh", "bash", "fish", "sh", "tcsh", "csh", "nu"].contains(cleaned)
    }

    private static func isShellPromptHelper(comm: String, rawArgs: String?) -> Bool {
        let lowComm = comm.trimmingCharacters(in: CharacterSet(charactersIn: "-")).lowercased()
        let alwaysIgnore: Set<String> = [
            "gitstatusd", "gitstatusd-darwin-arm64", "gitstatusd-darwin-x86_64",
            "starship", "powerlevel10k", "p10k", "oh-my-posh",
            "xcode-select", "xcrun", "sleep", "tput", "stty", "locale", "uname", "hostname", "id", "whoami"
        ]
        if alwaysIgnore.contains(lowComm) {
            return true
        }
        if lowComm == "git" {
            guard let args = rawArgs?.lowercased() else { return true }
            let promptGitSubcommands = [
                "git version", "git --version", "git rev-parse", "git status",
                "git symbolic-ref", "git config", "git diff-index", "git describe",
                "git branch", "git -c"
            ]
            if promptGitSubcommands.contains(where: { args.hasPrefix($0) }) {
                return true
            }
        }
        return false
    }

    private static func readProcessCwd(pid: pid_t) -> String? {
        var vnodeInfo = proc_vnodepathinfo()
        let size = MemoryLayout<proc_vnodepathinfo>.stride
        let ret = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vnodeInfo, Int32(size))
        guard ret == size else { return nil }
        return withUnsafePointer(to: vnodeInfo.pvi_cdir.vip_path) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) {
                let s = String(cString: $0)
                return s.isEmpty ? nil : s
            }
        }
    }

    private static func readProcessArgs(pid: pid_t) -> String? {
        var argmax: Int32 = 0
        var argmaxSize = MemoryLayout<Int32>.size
        var mibMax: [Int32] = [CTL_KERN, KERN_ARGMAX]
        guard sysctl(&mibMax, 2, &argmax, &argmaxSize, nil, 0) == 0, argmax > 0 else {
            return nil
        }

        var buf = [UInt8](repeating: 0, count: min(Int(argmax), 16384))
        var size = buf.count
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else {
            return nil
        }

        let argc = buf.withUnsafeBytes { $0.load(as: Int32.self) }
        guard argc > 0 else { return nil }

        var idx = MemoryLayout<Int32>.size
        while idx < size && buf[idx] != 0 { idx += 1 }
        while idx < size && buf[idx] == 0 { idx += 1 }

        var parts: [String] = []
        var collected = 0
        while idx < size && collected < min(Int(argc), 6) {
            let start = idx
            while idx < size && buf[idx] != 0 { idx += 1 }
            if idx > start, let token = String(bytes: buf[start..<idx], encoding: .utf8) {
                parts.append(token)
            }
            collected += 1
            idx += 1
        }
        guard !parts.isEmpty else { return nil }
        parts[0] = URL(fileURLWithPath: parts[0]).lastPathComponent
        return parts.joined(separator: " ")
    }

    /// Hook stdio may be piped. Read the kernel's controlling device instead.
    public static func controllingTTY() -> String? {
        var info = proc_bsdinfo()
        let size = MemoryLayout<proc_bsdinfo>.stride
        guard proc_pidinfo(getpid(), PROC_PIDTBSDINFO, 0, &info, Int32(size)) == size,
              info.e_tdev != 0, info.e_tdev != UInt32.max else { return nil }
        return formatTTYName(dev_t(bitPattern: info.e_tdev))
    }

    private static func formatTTYName(_ dev: dev_t) -> String {
        let minorNum = Int(dev & 0xFF_FFFF)
        return String(format: "ttys%03d", minorNum)
    }
}

/// Backward-compatible alias for earlier callers/tests.
public typealias ITermSessionDiscovery = TerminalSessionDiscovery
