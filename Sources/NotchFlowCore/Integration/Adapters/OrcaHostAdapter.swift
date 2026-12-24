import Foundation
import SQLite3

/// `HostAppAdapter` for Orca (`Orca.app`).
/// Keeps all Orca-specific process detection, SQLite WAL fingerprinting, and open-tab discovery
/// strictly isolated behind the `HostAppAdapter` contract.
public struct OrcaHostAdapter: HostAppAdapter {
    public let hostApp: HostAppKind = .orca

    public init() {}

    /// Orca's GUI app (`Orca`) is the user-visible lifecycle anchor: once the user quits `Orca.app`,
    /// its background `Orca Agents` daemon may linger briefly before idle-shutting down, so checking
    /// for the GUI `Orca` process guarantees immediate cleanup in NotchFlow when Orca is closed.
    public func isHostRunning(in processes: [HostProcessSnapshot]) -> Bool {
        processes.contains { $0.comm.lowercased() == "orca" }
    }

    public func hostWatchPids(in processes: [HostProcessSnapshot]) -> [pid_t] {
        processes
            .filter { $0.comm.lowercased() == "orca" }
            .map(\.pid)
    }

    public func watchFingerprint(in processes: [HostProcessSnapshot], homeDir: URL) -> [String] {
        let relayPids = processes
            .filter { $0.comm.lowercased().hasPrefix("orca-provider") }
            .map { String($0.pid) }
            .sorted()
            .joined(separator: ",")
        return ["relays:\(relayPids)"] + OrcaSessionDiscovery.watchFingerprint(homeDir: homeDir)
    }

    public func discoverTabs(
        in processes: [HostProcessSnapshot],
        homeDir: URL,
        stateDir: URL,
        now: Date
    ) -> [DiscoveredTerminalTab] {
        tabSnapshot(in: processes, homeDir: homeDir, stateDir: stateDir, now: now) ?? []
    }

    public func tabSnapshot(in processes: [HostProcessSnapshot], homeDir: URL, stateDir: URL,
                            now: Date) -> [DiscoveredTerminalTab]? {
        let livePids = Set(processes.map(\.pid))
        let hostPid = hostWatchPids(in: processes).first ?? 0
        return OrcaSessionDiscovery.tabSnapshot(
            livePids: livePids,
            hostAppPid: hostPid,
            homeDir: homeDir,
            stateDir: stateDir,
            now: now
        )
    }
}

/// Reads open agent sessions managed by Orca (`Orca.app`) so headless ADE sessions
/// persist cleanly across NotchFlow restarts, idle relay recycling, and background reconciles.
public enum OrcaSessionDiscovery {
    public struct SessionTabRecord: Sendable, Equatable {
        public let position: Int
        public let sessionId: String
        public let provider: String
        public let brand: BrandKind
        public let workspacePath: String?
        public let ownerPid: pid_t?
        public let nativeTranscriptPath: String?
        public let lastTurnState: String?
        public let lastTurnOutcome: String?
        public let lastTurnPrompt: String?
        public let lastTurnReply: String?
        public let lastTurnAt: Date?
        public let createdAt: Date?
        public let updatedAt: Date?

        public init(
            position: Int,
            sessionId: String,
            provider: String,
            brand: BrandKind,
            workspacePath: String?,
            ownerPid: pid_t?,
            nativeTranscriptPath: String?,
            lastTurnState: String?,
            lastTurnOutcome: String?,
            lastTurnPrompt: String?,
            lastTurnReply: String?,
            lastTurnAt: Date?,
            createdAt: Date?,
            updatedAt: Date?
        ) {
            self.position = position
            self.sessionId = sessionId
            self.provider = provider
            self.brand = brand
            self.workspacePath = workspacePath
            self.ownerPid = ownerPid
            self.nativeTranscriptPath = nativeTranscriptPath
            self.lastTurnState = lastTurnState
            self.lastTurnOutcome = lastTurnOutcome
            self.lastTurnPrompt = lastTurnPrompt
            self.lastTurnReply = lastTurnReply
            self.lastTurnAt = lastTurnAt
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }
    }

    public static func databaseURL(homeDir: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        homeDir.appendingPathComponent("Library/Application Support/orca/agent-session-domain.db")
    }

    /// Stat-only fingerprint of Orca's SQLite DB and WAL so background scans stay zero-CPU when idle.
    public static func watchFingerprint(
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser,
        dbURL: URL? = nil
    ) -> [String] {
        let target = dbURL ?? databaseURL(homeDir: homeDir)
        let wal = URL(fileURLWithPath: target.path + "-wal")
        var entries: [String] = []
        for url in [target, wal] {
            guard let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) else {
                continue
            }
            let mtime = Int((vals.contentModificationDate?.timeIntervalSince1970 ?? 0) * 10)
            let size = vals.fileSize ?? 0
            entries.append("\(url.lastPathComponent):\(mtime):\(size)")
        }
        return entries
    }

    /// Reads currently open tabs from Orca's `agent_session_tabs` joined with `agent_session_records`.
    public static func loadOpenTabs(
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser,
        dbURL: URL? = nil
    ) -> [SessionTabRecord] {
        openTabSnapshot(homeDir: homeDir, dbURL: dbURL) ?? []
    }

    static func openTabSnapshot(homeDir: URL, dbURL: URL? = nil) -> [SessionTabRecord]? {
        let target = dbURL ?? databaseURL(homeDir: homeDir)
        guard FileManager.default.fileExists(atPath: target.path) else {
            return nil
        }

        var db: OpaquePointer?
        // Open readwrite + PRAGMA query_only=ON so SQLite can cleanly read WAL shared-memory frames without mutating.
        let openRC = sqlite3_open_v2(target.path, &db, SQLITE_OPEN_READWRITE, nil)
        if openRC != SQLITE_OK {
            if let db { sqlite3_close(db) }
            db = nil
            guard sqlite3_open_v2(target.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, db != nil else {
                if let db { sqlite3_close(db) }
                return nil
            }
        }
        guard let db else { return nil }
        defer { sqlite3_close(db) }

        sqlite3_busy_timeout(db, 100)
        sqlite3_exec(db, "PRAGMA query_only = ON;", nil, nil, nil)

        var stmt: OpaquePointer?
        let sql = """
        SELECT t.position, r.session_id, r.record_json, r.adopted_native_id
        FROM agent_session_tabs t
        LEFT JOIN agent_session_records r ON t.session_id = r.session_id
        ORDER BY t.position ASC;
        """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }

        var records: [SessionTabRecord] = []
        while true {
            let result = sqlite3_step(stmt)
            if result == SQLITE_DONE { return records }
            guard result == SQLITE_ROW else { return nil }
            let position = Int(sqlite3_column_int(stmt, 0))
            guard let sidPtr = sqlite3_column_text(stmt, 1),
                  let jsonPtr = sqlite3_column_text(stmt, 2) else {
                return nil
            }
            let sessionId = String(cString: sidPtr)
            let recordJSON = String(cString: jsonPtr)
            let adoptedNativeId = sqlite3_column_text(stmt, 3).map { String(cString: $0) }

            if let parsed = parseSessionRecord(
                position: position,
                sessionId: sessionId,
                recordJSON: recordJSON,
                adoptedNativeId: adoptedNativeId
            ) {
                records.append(parsed)
            } else {
                // Ignore genuinely unsupported providers, but never evict on corrupt records.
                guard let object = try? JSONSerialization.jsonObject(with: Data(recordJSON.utf8)) as? [String: Any],
                      let provider = object["provider"] as? String, !provider.isEmpty else { return nil }
            }
        }
    }

    /// Converts open Orca tabs into `DiscoveredTerminalTab` entries that reconcile cleanly alongside terminal tabs.
    public static func discoverTabs(
        livePids: Set<pid_t>,
        hostAppPid: pid_t = 0,
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser,
        stateDir: URL = HookBridgeProcessor.defaultStateDir,
        dbURL: URL? = nil,
        now: Date = Date()
    ) -> [DiscoveredTerminalTab] {
        tabSnapshot(livePids: livePids, hostAppPid: hostAppPid, homeDir: homeDir,
                    stateDir: stateDir, dbURL: dbURL, now: now) ?? []
    }

    static func tabSnapshot(
        livePids: Set<pid_t>, hostAppPid: pid_t = 0, homeDir: URL, stateDir: URL,
        dbURL: URL? = nil, now: Date
    ) -> [DiscoveredTerminalTab]? {
        guard let records = openTabSnapshot(homeDir: homeDir, dbURL: dbURL) else { return nil }
        guard !records.isEmpty else { return [] }

        let homePath = homeDir.standardizedFileURL.path
        var results: [DiscoveredTerminalTab] = []

        for record in records {
            let pidIsAlive = record.ownerPid.map { $0 > 1 && livePids.contains($0) } ?? false
            let livePid: pid_t = pidIsAlive ? (record.ownerPid ?? 0) : 0

            // Resolve a deterministic workflowId matching HookBridgeProcessor's ID convention:
            // - For Pi: prefer the stable Pi session UUID (from the JSONL filename/header) if cached or emitted,
            //   or the live `pi-pi-<pid>` hook session ID when an older extension instance emitted PID-based IDs.
            // - Fallback for any provider: `<brand>-<stableId>`.
            let piStableId = record.brand == .pi ? extractPiSessionUUID(from: record.nativeTranscriptPath) : nil
            let (workflowId, hookState) = resolveWorkflowIdAndHookState(
                record: record,
                piStableId: piStableId,
                livePid: livePid,
                stateDir: stateDir
            )

            // Parse native Pi transcript tail when available to enrich activities/title/summary
            var transcript: (title: String?, summary: String?, activities: [ActivityEntry])?
            if record.brand == .pi,
               let transcriptPath = record.nativeTranscriptPath,
               FileManager.default.fileExists(atPath: transcriptPath) {
                transcript = PiAdapter.loadTranscriptTail(fromFile: URL(fileURLWithPath: transcriptPath))
            }

            let normalizedWorkspace = record.workspacePath.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
                ?? hookState?.workspaceRoot
            let dirName: String? = {
                guard let normalizedWorkspace, !normalizedWorkspace.isEmpty, normalizedWorkspace != homePath else {
                    return nil
                }
                return URL(fileURLWithPath: normalizedWorkspace).lastPathComponent
            }()

            var isExecuting = false
            var terminalStatus: WorkflowStatus? = .succeeded
            var statusMessage: String?
            var title: String?
            var summary: String?
            var detail: String?
            var activities: [ActivityEntry] = []
            var subagents: [SubagentState] = []
            var startedAt = record.lastTurnAt ?? record.updatedAt ?? record.createdAt ?? now
            var finishedAt: Date? = record.lastTurnAt ?? record.updatedAt ?? now

            var signal = HostLiveSignal.none
            var signalAt: Date?
            let phase = record.lastTurnState?.lowercased() ?? ""
            let outcome = record.lastTurnOutcome?.lowercased() ?? ""
            let hostActive = ["running", "streaming", "active"].contains(phase)
            let failed = ["error", "failed"].contains(outcome) || phase == "failed"
            let cancelled = ["cancelled", "canceled", "aborted"].contains(outcome) || phase == "cancelled"
            let hostSettled = failed || cancelled || !outcome.isEmpty || ["settled", "completed"].contains(phase)
            let hookTime = hookState?.lastEventAt ?? hookState?.lastTurnFinishedAt ?? hookState?.lastTurnStartedAt
            let newerHostTurn = record.lastTurnAt.map { $0.timeIntervalSince1970 > (hookTime ?? 0) } ?? false
            if let hookState {
                var obs = AgentTabObservation(workflowId: workflowId)
                obs.applyHookState(hookState, now: now)
                title = obs.title
                activities = obs.activities
                subagents = obs.subagents
                summary = obs.summary
                detail = obs.detail
                statusMessage = obs.statusMessage
                startedAt = obs.startedAt ?? startedAt
                isExecuting = pidIsAlive && obs.isActivelyExecuting
                if isExecuting {
                    signal = obs.liveSignal == .none ? .running : obs.liveSignal
                    signalAt = hookTime.map(Date.init(timeIntervalSince1970:)) ?? obs.startedAt
                }
                terminalStatus = obs.terminalStatus ?? .succeeded
                finishedAt = isExecuting ? nil : (obs.finishedAt ?? now)
            }
            if hookState == nil || (newerHostTurn && (hostSettled || hostActive)) {
                isExecuting = pidIsAlive && hostActive
                if hostActive { startedAt = record.lastTurnAt ?? startedAt }
                signal = isExecuting ? .running : .none
                signalAt = record.lastTurnAt
                terminalStatus = failed ? .failed : (cancelled ? .cancelled : .succeeded)
                finishedAt = isExecuting ? nil : (record.lastTurnAt ?? record.updatedAt ?? now)
                summary = nil
                detail = nil
                statusMessage = nil
            }

            if title == nil {
                if let prompt = record.lastTurnPrompt?.trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty {
                    title = AgentParsingHelpers.shortText(prompt, limit: 36)
                } else if let tTitle = transcript?.title, !tTitle.isEmpty {
                    title = tTitle
                }
            }
            if activities.isEmpty, let tActs = transcript?.activities, !tActs.isEmpty {
                activities = tActs
            }
            if !isExecuting && statusMessage == nil {
                if let reply = record.lastTurnReply,
                   let firstLine = AgentParsingHelpers.extractMeaningfulSummaryLine(reply),
                   !firstLine.isEmpty {
                    statusMessage = firstLine
                    summary = firstLine
                    detail = nil
                } else if let tSummary = transcript?.summary, !tSummary.isEmpty {
                    statusMessage = tSummary
                    summary = tSummary
                    detail = nil
                }
            }

            let displayTitle: String
            if let cleanTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines), !cleanTitle.isEmpty {
                displayTitle = cleanTitle
            } else if let dirName, !dirName.isEmpty {
                displayTitle = dirName
            } else {
                displayTitle = record.brand.displayName
            }

            let actionText: String
            let detailText: String?
            if let cleanSummary = summary?.trimmingCharacters(in: .whitespacesAndNewlines), !cleanSummary.isEmpty {
                actionText = AgentParsingHelpers.shortText(cleanSummary, limit: 72)
                detailText = detail
            } else {
                actionText = dirName ?? displayTitle
                detailText = nil
            }

            // Use `hostAppPid` as `shellPid` so `ITermTabSyncMonitor` attaches a zero-CPU kernel
            // `DispatchSource.makeProcessSource(.exit)` watcher directly on Orca's GUI process.
            let tab = DiscoveredTerminalTab(
                workflowId: workflowId,
                tty: "orca-\(record.sessionId.prefix(8))",
                shellPid: hostAppPid > 1 ? hostAppPid : livePid,
                pid: livePid,
                brand: record.brand,
                title: displayTitle,
                subtitle: (dirName != nil && dirName != displayTitle) ? dirName : nil,
                currentAction: actionText,
                currentDetail: detailText,
                recentActivities: activities,
                subagents: subagents,
                isActivelyExecuting: isExecuting,
                liveSignal: signal,
                signalAt: signalAt,
                terminalStatus: isExecuting ? nil : terminalStatus,
                statusMessage: statusMessage,
                isIdleShell: false,
                rawCommand: record.provider,
                terminalApp: nil,
                hostApp: .orca,
                windowId: nil,
                windowTitle: HostAppKind.orca.displayName,
                windowIndex: nil,
                tabIndex: record.position,
                isInFocusedWindow: true,
                startedAt: startedAt,
                finishedAt: finishedAt
            )
            results.append(tab)
        }

        return results
    }

    // MARK: - Internal Helpers

    internal static func parseSessionRecord(
        position: Int,
        sessionId: String,
        recordJSON: String,
        adoptedNativeId: String?
    ) -> SessionTabRecord? {
        guard let data = recordJSON.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }

        let provider = ((obj["provider"] as? String) ?? "").lowercased()
        guard let brand = mapProviderToBrand(provider) else {
            return nil
        }

        let launchDirectory = (obj["launchDirectory"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let workspacePath = resolveWorkspacePath(
            launchDirectory: launchDirectory,
            location: obj["location"] as? [String: Any],
            nativeTranscriptPath: adoptedNativeId
        )

        var ownerPid: pid_t?
        if let lease = obj["lease"] as? [String: Any] {
            if let owner = lease["ownerProcess"] as? [String: Any],
               let pidNum = owner["pid"] as? NSNumber {
                ownerPid = pid_t(pidNum.int32Value)
            } else if let agent = lease["agent"] as? [String: Any],
                      let pidNum = agent["pid"] as? NSNumber {
                ownerPid = pid_t(pidNum.int32Value)
            }
        }

        var nativePath = adoptedNativeId
        if (nativePath == nil || nativePath?.isEmpty == true),
           let chain = obj["providerHandleChain"] as? [[String: Any]],
           let last = chain.last,
           let handle = last["handle"] as? [String: Any] {
            nativePath = (handle["nativeId"] as? String)
                ?? (handle["sessionId"] as? String)
                ?? (handle["threadId"] as? String)
        }

        let lastTurn = obj["lastTurn"] as? [String: Any]
        let lastTurnState = lastTurn?["state"] as? String
        let lastTurnOutcome = lastTurn?["outcome"] as? String
        let lastTurnPrompt = lastTurn?["prompt"] as? String
        let lastTurnReply = lastTurn?["reply"] as? String
        let lastTurnAt = parseMillisTimestamp(lastTurn?["at"])
        let createdAt = parseMillisTimestamp(obj["createdAt"])
        let updatedAt = parseMillisTimestamp(obj["updatedAt"])

        return SessionTabRecord(
            position: position,
            sessionId: sessionId,
            provider: provider,
            brand: brand,
            workspacePath: workspacePath,
            ownerPid: ownerPid,
            nativeTranscriptPath: nativePath,
            lastTurnState: lastTurnState,
            lastTurnOutcome: lastTurnOutcome,
            lastTurnPrompt: lastTurnPrompt,
            lastTurnReply: lastTurnReply,
            lastTurnAt: lastTurnAt,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    internal static func mapProviderToBrand(_ provider: String) -> BrandKind? {
        switch provider.lowercased() {
        case "pi": return .pi
        case "claude", "claude-code", "claudecode": return .claude
        case "grok", "grok-build": return .grok
        case "codex": return .codex
        case "antigravity", "gemini", "agy": return .antigravity
        default: return nil
        }
    }

    /// Extracts the Pi session UUID from a `.pi/agent/sessions/<slug>/<timestamp>_<uuid>.jsonl` filename.
    internal static func extractPiSessionUUID(from path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        let stem = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        guard !stem.isEmpty else { return nil }
        if let idx = stem.lastIndex(of: "_") {
            let candidate = String(stem[stem.index(after: idx)...])
            if candidate.count >= 8 {
                return candidate
            }
        }
        return stem
    }

    private static func resolveWorkflowIdAndHookState(
        record: SessionTabRecord,
        piStableId: String?,
        livePid: pid_t,
        stateDir: URL
    ) -> (workflowId: String, hookState: HookBridgeSessionState?) {
        // 1. Prefer stable native session ID (matches updated Pi extension `sessionManager.getSessionId()` & Claude/Codex/Grok native IDs).
        if let stableNativeId = piStableId ?? extractNonPathNativeId(record.nativeTranscriptPath),
           !stableNativeId.isEmpty {
            let stableWorkflowId = "\(record.brand.rawValue)-\(stableNativeId)"
            if let state = AgentParsingHelpers.loadHookSessionState(
                brand: record.brand,
                sessionId: stableNativeId,
                in: stateDir
            ) {
                return (state.workflowId.isEmpty ? stableWorkflowId : state.workflowId, state)
            }
            // Compatibility with already-running Pi processes started before the stable-ID extension update:
            // if a live PID hook cache file (`pi-pi-<pid>.json`) exists, reuse its exact workflowId so live IPC merges cleanly.
            if record.brand == .pi, livePid > 1,
               let pidState = AgentParsingHelpers.loadHookSessionState(
                   brand: .pi,
                   sessionId: "pi-\(livePid)",
                   in: stateDir
               ) {
                return (pidState.workflowId.isEmpty ? "pi-pi-\(livePid)" : pidState.workflowId, pidState)
            }
            return (stableWorkflowId, nil)
        }

        // 2. Fallback to live PID-scoped hook state for Pi processes without a persisted JSONL handle yet.
        if record.brand == .pi, livePid > 1 {
            let pidWorkflowId = "pi-pi-\(livePid)"
            let pidState = AgentParsingHelpers.loadHookSessionState(
                brand: .pi,
                sessionId: "pi-\(livePid)",
                in: stateDir
            )
            return (pidState?.workflowId.isEmpty == false ? pidState!.workflowId : pidWorkflowId, pidState)
        }

        // 3. Final fallback: Orca's own session ID.
        return ("\(record.brand.rawValue)-\(record.sessionId)", nil)
    }

    private static func extractNonPathNativeId(_ nativeId: String?) -> String? {
        guard let nativeId, !nativeId.isEmpty, !nativeId.contains("/") else { return nil }
        return nativeId
    }

    private static func resolveWorkspacePath(
        launchDirectory: String?,
        location: [String: Any]?,
        nativeTranscriptPath: String?
    ) -> String? {
        if let launchDirectory, !launchDirectory.isEmpty {
            return launchDirectory
        }
        if let workspaceId = location?["workspaceId"] as? String {
            // Orca git-worktree IDs have the format `<uuid>::/absolute/path/to/repo`.
            if let range = workspaceId.range(of: "::") {
                let candidate = String(workspaceId[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if candidate.hasPrefix("/") {
                    return candidate
                }
            } else if workspaceId.hasPrefix("/") {
                return workspaceId
            }
        }
        if let transcriptPath = nativeTranscriptPath,
           let cwd = readPiTranscriptCwd(at: transcriptPath) {
            return cwd
        }
        return nil
    }

    private static func readPiTranscriptCwd(at path: String) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 512),
              let text = String(data: data, encoding: .utf8),
              let firstLine = text.split(separator: "\n", maxSplits: 1).first,
              let lineData = firstLine.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any],
              let cwd = obj["cwd"] as? String,
              !cwd.isEmpty else {
            return nil
        }
        return cwd
    }

    private static func parseMillisTimestamp(_ value: Any?) -> Date? {
        if let num = value as? NSNumber {
            let ms = num.doubleValue
            if ms > 1_000_000_000_000 {
                return Date(timeIntervalSince1970: ms / 1000.0)
            } else if ms > 0 {
                return Date(timeIntervalSince1970: ms)
            }
        }
        return nil
    }
}
