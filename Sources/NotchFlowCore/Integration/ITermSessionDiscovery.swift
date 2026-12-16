import Darwin
import Foundation

public struct DiscoveredTerminalTab: Sendable, Equatable {
    public let workflowId: String
    public let tty: String
    /// Process ID of the tab's root shell (or foreground process) for lifecycle exit monitoring.
    public let shellPid: pid_t
    public let pid: pid_t
    public let brand: BrandKind
    public let title: String
    public let subtitle: String?
    public let currentAction: String
    public let currentDetail: String?
    public let isActivelyExecuting: Bool
    /// True when the foreground process is an idle interactive shell (zsh/bash/fish) or prompt helper.
    public let isIdleShell: Bool
    /// Raw foreground command line (e.g. `git status`, `cargo build --release`), nil for idle shells.
    public let rawCommand: String?
    /// Host terminal application that owns this TTY.
    public let terminalApp: TerminalAppKind
    /// Optional window/tab topology metadata (populated when window automation is enabled and granted).
    public let windowId: String?
    public let windowTitle: String?
    public let windowIndex: Int?
    public let tabIndex: Int?
    public let isInFocusedWindow: Bool
    /// When the CLI host itself publishes authoritative session liveness (e.g. Claude `sessions/<pid>.json` `status: "idle"`),
    /// this timestamp records when the host reported the session settled to idle.
    public let hostIdleAt: Date?
    /// Start timestamp of the current/last task (not terminal tab open time).
    public let startedAt: Date
    /// End timestamp of the last completed task (nil while actively running).
    public let finishedAt: Date?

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
        isActivelyExecuting: Bool,
        isIdleShell: Bool = false,
        rawCommand: String? = nil,
        terminalApp: TerminalAppKind = .iterm2,
        windowId: String? = nil,
        windowTitle: String? = nil,
        windowIndex: Int? = nil,
        tabIndex: Int? = nil,
        isInFocusedWindow: Bool = true,
        hostIdleAt: Date? = nil,
        startedAt: Date,
        finishedAt: Date? = nil
    ) {
        self.workflowId = workflowId
        self.tty = tty
        self.shellPid = shellPid > 0 ? shellPid : pid
        self.pid = pid
        self.brand = brand
        self.title = title
        self.subtitle = subtitle
        self.currentAction = currentAction
        self.currentDetail = currentDetail
        self.isActivelyExecuting = isActivelyExecuting
        self.isIdleShell = isIdleShell
        self.rawCommand = rawCommand
        self.terminalApp = terminalApp
        self.windowId = windowId
        self.windowTitle = windowTitle
        self.windowIndex = windowIndex
        self.tabIndex = tabIndex
        self.isInFocusedWindow = isInFocusedWindow
        self.hostIdleAt = hostIdleAt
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
            isActivelyExecuting: isActivelyExecuting,
            isIdleShell: isIdleShell,
            rawCommand: rawCommand,
            terminalApp: terminalApp,
            windowId: meta.windowId,
            windowTitle: meta.windowTitle,
            windowIndex: meta.windowIndex,
            tabIndex: meta.tabIndex,
            isInFocusedWindow: meta.isFocusedWindow,
            hostIdleAt: hostIdleAt,
            startedAt: startedAt,
            finishedAt: finishedAt
        )
    }
}

/// Discovers open terminal tabs and their foreground processes across supported macOS terminals
/// directly from the kernel process table (`sysctl` + `libproc`) with zero polling overhead.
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

    private struct GrokActiveSession: Decodable {
        let session_id: String
        let pid: pid_t
        let cwd: String?
        let opened_at: String?
    }

    private struct GrokSessionMeta: Decodable {
        let title: String?
    }

    private struct ClaudeSessionMeta: Decodable {
        let pid: pid_t
        let sessionId: String
        let cwd: String?
        let startedAt: Double?
        let name: String?
        let status: String?
        let statusUpdatedAt: Double?
        let updatedAt: Double?
    }

    private struct HookBridgeSessionState: Decodable {
        let turn: Int
        let workflowId: String
        let started: Bool
        let stepSeq: Int
        let initialTitle: String?
        let lastTurnStartedAt: Double?
        let lastTurnFinishedAt: Double?
    }

    /// Ultra-lightweight fingerprint of open terminal TTYs and their foreground PIDs (single `sysctl`,
    /// zero file reads, zero `readProcessArgs`/`readProcessCwd`). Used by `TerminalTabSyncMonitor` to skip
    /// full discovery whenever no tab opened, closed, or changed foreground process.
    public static func quickTabFingerprint(
        enabledTerminals: Set<TerminalAppKind> = Set(TerminalAppKind.allCases)
    ) -> [String] {
        guard !enabledTerminals.isEmpty else { return [] }
        let procs = listAllUserProcesses()
        guard !procs.isEmpty else { return [] }
        let byPid = Dictionary(uniqueKeysWithValues: procs.map { ($0.pid, $0) })
        let roots = terminalRootPids(from: procs, enabledTerminals: enabledTerminals)
        guard !roots.isEmpty else { return [] }

        var byTTY: [dev_t: (TerminalAppKind, [ProcRecord])] = [:]
        for p in procs where p.ttyDev != 0 && p.ttyDev != -1 {
            if let app = ancestorTerminal(pid: p.pid, roots: roots, byPid: byPid) {
                var entry = byTTY[p.ttyDev] ?? (app, [])
                entry.1.append(p)
                byTTY[p.ttyDev] = entry
            }
        }
        return byTTY.keys.sorted().map { dev in
            let (app, group) = byTTY[dev]!
            let fgPids = group
                .filter { $0.tpgid > 0 && $0.pgid == $0.tpgid }
                .map { "\($0.pid):\($0.comm)" }
                .sorted()
                .joined(separator: ",")
            return "\(app.rawValue)|\(dev)|\(group.count)|\(fgPids)"
        } + claudeSessionStateFingerprint()
    }

    /// Lightweight mtime-based fingerprint of `~/.claude/sessions/*.json` so Claude's live status
    /// transitions (e.g. declining `AskUserQuestion` -> `status: "idle"` without firing Stop)
    /// trigger reconciliation promptly with negligible I/O (stat-only).
    private static func claudeSessionStateFingerprint() -> [String] {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/sessions")
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return urls
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { url in
                let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
                return "cs:\(url.lastPathComponent):\(Int(mtime * 10))"
            }
    }

    public static func discoverExistingTabs(
        enabledTerminals: Set<TerminalAppKind> = Set(TerminalAppKind.allCases),
        windowMetadata: [String: TerminalWindowTabMeta] = [:]
    ) -> [DiscoveredTerminalTab] {
        guard !enabledTerminals.isEmpty else { return [] }
        let procs = listAllUserProcesses()
        guard !procs.isEmpty else { return [] }

        let byPid = Dictionary(uniqueKeysWithValues: procs.map { ($0.pid, $0) })
        let roots = terminalRootPids(from: procs, enabledTerminals: enabledTerminals)
        guard !roots.isEmpty else { return [] }

        // Group processes that descend from any enabled terminal app by their controlling TTY
        var byTTY: [dev_t: (TerminalAppKind, [ProcRecord])] = [:]
        for p in procs where p.ttyDev != 0 && p.ttyDev != -1 {
            if let app = ancestorTerminal(pid: p.pid, roots: roots, byPid: byPid) {
                var entry = byTTY[p.ttyDev] ?? (app, [])
                entry.1.append(p)
                byTTY[p.ttyDev] = entry
            }
        }
        guard !byTTY.isEmpty else { return [] }

        let grokSessionsByPid = loadGrokSessionsByPid()
        let claudeSessionsByPid = loadClaudeSessionsByPid()
        let homePath = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path

        var discovered: [DiscoveredTerminalTab] = []
        let sortedTTYs = byTTY.keys.sorted()

        for ttyDev in sortedTTYs {
            guard let (terminalApp, group) = byTTY[ttyDev], !group.isEmpty else { continue }
            let ttyName = formatTTYName(ttyDev)

            let shellProc = group.first(where: { isIdleShell($0.comm) })
            let foreground = selectForegroundProcess(
                from: group,
                grokPids: Set(grokSessionsByPid.keys),
                claudePids: Set(claudeSessionsByPid.keys)
            )
            let rawArgs = readProcessArgs(pid: foreground.pid) ?? foreground.comm

            let brand: BrandKind
            if grokSessionsByPid[foreground.pid] != nil {
                brand = .grok
            } else if claudeSessionsByPid[foreground.pid] != nil {
                brand = .claude
            } else {
                brand = BrandKind.detect(fromCommand: rawArgs)
                    ?? BrandKind.detect(fromCommand: foreground.comm)
                    ?? .terminal
            }

            let procCwd = readProcessCwd(pid: foreground.pid)
                ?? shellProc.flatMap { readProcessCwd(pid: $0.pid) }
                ?? group.compactMap { readProcessCwd(pid: $0.pid) }.first
            let normalizedCwd = procCwd.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
            let dirName: String? = {
                guard let normalizedCwd, normalizedCwd != homePath else { return nil }
                return URL(fileURLWithPath: normalizedCwd).lastPathComponent
            }()

            let now = Date()
            // Stable workflowId: native hooks match their session ID; general terminal tabs stay anchored by TTY.
            var workflowId = "term-tty-\(ttyName)"
            var isExecuting = false
            var hostIdleAt: Date? = nil
            var taskStartedAt = now
            var taskFinishedAt: Date? = now
            var sessionTitle: String? = nil
            var sessionSummary: String? = nil

            let isShell = isIdleShell(foreground.comm) || isShellPromptHelper(comm: foreground.comm, rawArgs: rawArgs)

            if brand == .grok, let session = grokSessionsByPid[foreground.pid] {
                workflowId = "grok-\(String(session.session_id.prefix(16)))"
                let meta = loadGrokSessionTitleAndSummary(sessionId: session.session_id)
                sessionTitle = meta.title
                sessionSummary = meta.summary
                if let hookState = loadHookSessionState(brand: .grok, sessionId: session.session_id) {
                    isExecuting = hookState.started
                    if sessionTitle == nil {
                        sessionTitle = hookState.initialTitle
                    }
                    if let s = hookState.lastTurnStartedAt {
                        taskStartedAt = Date(timeIntervalSince1970: s)
                        taskFinishedAt = hookState.started ? nil : hookState.lastTurnFinishedAt.map { Date(timeIntervalSince1970: $0) } ?? now
                    }
                }
            } else if brand == .claude, let session = claudeSessionsByPid[foreground.pid] {
                workflowId = "claude-\(String(session.sessionId.prefix(16)))"
                if let name = session.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                    sessionTitle = name
                }
                let claudeStatus = session.status?.lowercased()
                let claudeStatusDate: Date? = (session.statusUpdatedAt ?? session.updatedAt).map {
                    Date(timeIntervalSince1970: $0 > 10_000_000_000 ? $0 / 1000.0 : $0)
                }
                if claudeStatus == "idle" {
                    hostIdleAt = claudeStatusDate ?? now
                }
                if let hookState = loadHookSessionState(brand: .claude, sessionId: session.sessionId) {
                    isExecuting = hookState.started
                    if sessionTitle == nil {
                        sessionTitle = hookState.initialTitle
                    }
                    if let s = hookState.lastTurnStartedAt {
                        taskStartedAt = Date(timeIntervalSince1970: s)
                        taskFinishedAt = hookState.started ? nil : hookState.lastTurnFinishedAt.map { Date(timeIntervalSince1970: $0) } ?? now
                    }
                    if isExecuting, let idleAt = hostIdleAt, idleAt >= taskStartedAt {
                        isExecuting = false
                        taskFinishedAt = idleAt
                    }
                }
            } else if brand == .pi {
                workflowId = "pi-pi-\(foreground.pid)"
                if let hookState = loadHookSessionState(brand: .pi, sessionId: "pi-\(foreground.pid)") {
                    isExecuting = hookState.started
                    sessionTitle = hookState.initialTitle
                    if let s = hookState.lastTurnStartedAt {
                        taskStartedAt = Date(timeIntervalSince1970: s)
                        taskFinishedAt = hookState.started ? nil : hookState.lastTurnFinishedAt.map { Date(timeIntervalSince1970: $0) } ?? now
                    }
                }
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
                    actionText = shortText(cleanSummary, limit: 48)
                    detailText = nil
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
                displayTitle = shortText(rawArgs, limit: 30)
                actionText = shortText(rawArgs, limit: 30)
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
                subtitle: (dirName != nil && dirName != displayTitle) ? dirName : nil,
                currentAction: actionText,
                currentDetail: detailText,
                isActivelyExecuting: isExecuting,
                isIdleShell: isShell,
                rawCommand: isShell ? nil : rawArgs,
                terminalApp: terminalApp,
                windowId: winMeta?.windowId,
                windowTitle: winMeta?.windowTitle,
                windowIndex: winMeta?.windowIndex,
                tabIndex: winMeta?.tabIndex,
                isInFocusedWindow: winMeta?.isFocusedWindow ?? true,
                hostIdleAt: hostIdleAt,
                startedAt: taskStartedAt,
                finishedAt: taskFinishedAt
            )
            discovered.append(tab)
        }

        // Order tabs by stable windowId first (prevents W1/W2 swapping horizontally when focus shifts),
        // then tabIndex, then tty.
        return discovered.sorted { lhs, rhs in
            let lApp = lhs.terminalApp.rawValue
            let rApp = rhs.terminalApp.rawValue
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
    }

    // MARK: - Process Table Inspection (Darwin sysctl + libproc)

    private static func terminalRootPids(
        from procs: [ProcRecord],
        enabledTerminals: Set<TerminalAppKind>
    ) -> [pid_t: TerminalAppKind] {
        var roots: [pid_t: TerminalAppKind] = [:]
        for p in procs {
            let low = p.comm.lowercased()
            for app in enabledTerminals {
                if matchesRootProcess(commLower: low, app: app) {
                    roots[p.pid] = app
                    break
                }
            }
        }
        return roots
    }

    private static func matchesRootProcess(commLower: String, app: TerminalAppKind) -> Bool {
        switch app {
        case .iterm2:
            return commLower.contains("iterm")
        case .appleTerminal:
            return commLower == "terminal"
        case .ghostty:
            return commLower == "ghostty" || commLower.hasPrefix("ghostty-")
        case .wezterm:
            return commLower.contains("wezterm")
        case .kitty:
            return commLower == "kitty"
        case .warp:
            return commLower == "stable" || commLower == "warp" || commLower.hasPrefix("warp-")
        }
    }

    private static func ancestorTerminal(
        pid: pid_t,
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
            current = rec.ppid
            hops += 1
        }
        return nil
    }

    private static func listAllUserProcesses() -> [ProcRecord] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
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
        grokPids: Set<pid_t>,
        claudePids: Set<pid_t>
    ) -> ProcRecord {
        let candidates = group.filter { p in
            let low = p.comm.lowercased()
            return low != "login" && low != "shelllauncher"
        }
        let pool = candidates.isEmpty ? group : candidates

        let fgGroup = pool.filter { $0.tpgid > 0 && $0.pgid == $0.tpgid }
        let activePool = fgGroup.isEmpty ? pool : fgGroup

        if let knownSession = activePool.last(where: { grokPids.contains($0.pid) || claudePids.contains($0.pid) }) {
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

    private static func formatTTYName(_ dev: dev_t) -> String {
        let minorNum = Int(dev & 0xFF_FFFF)
        return String(format: "ttys%03d", minorNum)
    }

    // MARK: - CLI Session Metadata Alignment

    private static func loadGrokSessionsByPid() -> [pid_t: GrokActiveSession] {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".grok/active_sessions.json")
        guard let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([GrokActiveSession].self, from: data) else {
            return [:]
        }
        var map: [pid_t: GrokActiveSession] = [:]
        for item in list {
            if let existing = map[item.pid] {
                if (item.opened_at ?? "") >= (existing.opened_at ?? "") {
                    map[item.pid] = item
                }
            } else {
                map[item.pid] = item
            }
        }
        return map
    }

    private static func loadGrokSessionTitleAndSummary(sessionId: String) -> (title: String?, summary: String?) {
        let sessionDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".grok/agent-host/sessions/\(sessionId)")
        var title: String?
        if let data = try? Data(contentsOf: sessionDir.appendingPathComponent("meta.json")),
           let meta = try? JSONDecoder().decode(GrokSessionMeta.self, from: data),
           let raw = meta.title?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            title = raw
        }
        var summary: String?
        if let rawSummary = try? String(contentsOf: sessionDir.appendingPathComponent("grok-last-turn-summary"), encoding: .utf8) {
            let cleaned = rawSummary
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                summary = cleaned
            }
        }
        return (title, summary)
    }

    private static func loadClaudeSessionsByPid() -> [pid_t: ClaudeSessionMeta] {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/sessions")
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return [:]
        }
        var map: [pid_t: ClaudeSessionMeta] = [:]
        for file in files where file.pathExtension == "json" {
            if let data = try? Data(contentsOf: file),
               let meta = try? JSONDecoder().decode(ClaudeSessionMeta.self, from: data) {
                map[meta.pid] = meta
            }
        }
        return map
    }

    private static func loadHookSessionState(brand: BrandKind, sessionId: String) -> HookBridgeSessionState? {
        let rawKey = "\(brand.rawValue)-\(sessionId)"
        let safe = String(rawKey.map { ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") ? $0 : "_" }.prefix(56))
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/NotchFlow/agent-sessions/\(safe).json")
        guard let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(HookBridgeSessionState.self, from: data) else {
            return nil
        }
        return state
    }

    private static func shortText(_ text: String, limit: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        return String(trimmed.prefix(max(1, limit - 1))) + "…"
    }
}

/// Backward-compatible alias for earlier callers/tests.
public typealias ITermSessionDiscovery = TerminalSessionDiscovery
