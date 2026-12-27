import Foundation

public struct TerminalVisibilityPolicy: Sendable, Equatable {
    public let syncMode: TerminalSyncMode
    public let multiWindowPolicy: MultiWindowPolicy
    public let minDurationSeconds: Int
    public let agentMinDurationSeconds: Int
    public let ignoredCommands: [String]
    public let enabledBrands: [String: Bool]
    public let enabledHostApps: [String: Bool]

    public init(
        syncMode: TerminalSyncMode = .activeTasksOnly,
        multiWindowPolicy: MultiWindowPolicy = .flattenAll,
        minDurationSeconds: Int = 3,
        agentMinDurationSeconds: Int = 1,
        ignoredCommands: [String] = NotchFlowSettings.defaultIgnoredCommands,
        enabledBrands: [String: Bool] = NotchFlowSettings.defaultEnabledBrands,
        enabledHostApps: [String: Bool] = NotchFlowSettings.defaultEnabledHostApps
    ) {
        self.syncMode = syncMode
        self.multiWindowPolicy = multiWindowPolicy
        self.minDurationSeconds = max(0, minDurationSeconds)
        self.agentMinDurationSeconds = max(0, agentMinDurationSeconds)
        self.ignoredCommands = ignoredCommands
        self.enabledBrands = enabledBrands
        self.enabledHostApps = enabledHostApps
    }

    public init(settings: NotchFlowSettings) {
        self.init(
            syncMode: settings.terminalSyncMode,
            multiWindowPolicy: settings.multiWindowPolicy,
            minDurationSeconds: settings.terminalDurationThresholdSeconds,
            agentMinDurationSeconds: settings.agentDurationThresholdSeconds,
            ignoredCommands: settings.ignoredCommands,
            enabledBrands: settings.enabledBrands,
            enabledHostApps: settings.enabledHostApps
        )
    }

    public func isBrandEnabled(_ brand: BrandKind) -> Bool {
        enabledBrands[brand.rawValue] ?? (NotchFlowSettings.defaultEnabledBrands[brand.rawValue] ?? true)
    }

    public func isHostAppEnabled(_ hostApp: HostAppKind) -> Bool {
        enabledHostApps[hostApp.rawValue] ?? (NotchFlowSettings.defaultEnabledHostApps[hostApp.rawValue] ?? true)
    }

    public func isCommandIgnored(_ command: String?) -> Bool {
        guard let command, !command.isEmpty else { return false }
        var temp = NotchFlowSettings()
        temp.ignoredCommands = ignoredCommands
        return temp.isCommandIgnored(command)
    }

    /// Evaluates whether a discovered terminal tab should be visible in NotchFlow under the user's policy.
    public func shouldDisplay(
        _ tab: DiscoveredTerminalTab,
        existingState: WorkflowState?,
        hasWindowFocusInfo: Bool,
        now: Date
    ) -> Bool {
        if let hostApp = tab.hostApp, !isHostAppEnabled(hostApp) {
            return false
        }
        if tab.brand.isAIAgent, !isBrandEnabled(tab.brand) { return false }

        // Urgent user-attention prompts always surface regardless of window focus or duration filter.
        if existingState?.status.needsUserAttention == true || tab.attentionKind != nil {
            return true
        }

        // Focused-window-only policy filters background windows when window metadata is available.
        if multiWindowPolicy == .focusedWindowOnly && hasWindowFocusInfo && !tab.isInFocusedWindow {
            return false
        }

        switch syncMode {
        case .agentsOnly:
            return tab.brand.isAIAgent

        case .activeTasksOnly:
            if tab.brand.isAIAgent { return true }
            guard isBrandEnabled(tab.brand) else { return false }
            if tab.isIdleShell { return false }
            if isCommandIgnored(tab.rawCommand) { return false }
            guard tab.isActivelyExecuting else {
                // Keep already-visible completed cards until dismissed/pruned.
                return existingState != nil
            }
            let elapsed = now.timeIntervalSince(tab.startedAt)
            return elapsed >= Double(minDurationSeconds)

        case .mirrorAllTabs:
            if tab.brand.isAIAgent { return true }
            // Mirror mode shows every open tab (including idle shells), while still respecting brand toggles
            // for specialized non-shell runtimes and suppressing noise commands from flickering the title.
            if tab.isIdleShell {
                return isBrandEnabled(.terminal)
            }
            if isCommandIgnored(tab.rawCommand) {
                return existingState != nil || isBrandEnabled(.terminal)
            }
            return isBrandEnabled(tab.brand) || isBrandEnabled(.terminal)
        }
    }
}

public struct WorkflowEngine: Sendable, Equatable {
    public private(set) var activeWorkflows: [WorkflowState] = []
    public private(set) var recentHistory: [WorkflowState] = []
    public private(set) var selectedWorkflowId: String? {
        didSet {
            if oldValue != selectedWorkflowId { hasManualSelection = false }
        }
    }
    public private(set) var hasManualSelection = false

    /// A new IPC turn can precede its host's first persisted tab record.
    public private(set) var nextHostRecheck: Date?
    private var observedHostIds = Set<String>()
    public private(set) var maxHistoryCount: Int

    public init(maxHistoryCount: Int = 10) {
        self.maxHistoryCount = max(1, maxHistoryCount)
    }

    public var primaryWorkflow: WorkflowState? {
        if let selectedWorkflowId,
           let match = activeWorkflows.first(where: { $0.id == selectedWorkflowId }) {
            return match
        }
        return activeWorkflows.first(where: { $0.status.needsUserAttention })
            ?? activeWorkflows.first(where: { !$0.status.isTerminal })
            ?? activeWorkflows.first
    }

    /// The compact island, first expanded tab and jump shortcut share this target.
    public var presentationWorkflow: WorkflowState? {
        if hasManualSelection { return primaryWorkflow }
        guard let first = activeWorkflows.min(by: {
            $0.status.compactStackPriority < $1.status.compactStackPriority
        }) else { return nil }
        if let selected = primaryWorkflow, selected.status == first.status { return selected }
        return first
    }

    public mutating func setHistoryLimit(_ limit: Int) {
        maxHistoryCount = max(1, limit)
        trimHistory()
    }

    public var runningCount: Int {
        activeWorkflows.filter { !$0.status.isTerminal }.count
    }

    public var attentionCount: Int {
        activeWorkflows.filter { $0.status.needsUserAttention }.count
    }

    @discardableResult
    public mutating func start(
        _ definition: WorkflowDefinition,
        now: Date = Date(),
        autoFocusRunning: Bool = true
    ) -> WorkflowState {
        let canFocus = autoFocusRunning && !hasManualSelection && primaryWorkflow?.status.needsUserAttention != true
        if let idx = activeWorkflows.firstIndex(where: { $0.id == definition.id }) {
            activeWorkflows[idx].applyDefinitionUpdate(definition, now: now)
            if canFocus {
                selectedWorkflowId = definition.id
            }
            return activeWorkflows[idx]
        }

        let state = WorkflowState(from: definition, now: now)
        activeWorkflows.insert(state, at: 0)
        if canFocus || selectedWorkflowId == nil {
            selectedWorkflowId = state.id
        }
        return state
    }

    @discardableResult
    public mutating func updateStep(
        workflowId: String,
        stepId: String,
        status: StepStatus? = nil,
        progress: Double? = nil,
        detail: String? = nil,
        title: String? = nil,
        now: Date = Date(),
        autoFocusRunning: Bool = false
    ) -> WorkflowState? {
        guard let idx = activeWorkflows.firstIndex(where: { $0.id == workflowId }) else {
            return nil
        }
        guard activeWorkflows[idx].updateStep(
            stepId: stepId,
            status: status,
            progress: progress,
            detail: detail,
            title: title,
            now: now
        ) else {
            return nil
        }
        if autoFocusRunning, status == .running, activeWorkflows[idx].status == .running {
            focusIfCurrentNotRunning(targetId: workflowId)
        }
        return activeWorkflows[idx]
    }

    @discardableResult
    public mutating func upsertSteps(
        workflowId: String,
        steps: [WorkflowStepDefinition],
        now: Date = Date()
    ) -> WorkflowState? {
        guard let idx = activeWorkflows.firstIndex(where: { $0.id == workflowId }) else {
            return nil
        }
        activeWorkflows[idx].upsertSteps(steps, now: now)
        return activeWorkflows[idx]
    }

    @discardableResult
    public mutating func recordActivity(
        workflowId: String,
        entryId: String? = nil,
        action: String,
        detail: String? = nil,
        status: StepStatus = .running,
        attentionKind: AttentionKind? = nil,
        now: Date = Date(),
        autoFocusRunning: Bool = false
    ) -> WorkflowState? {
        guard let idx = activeWorkflows.firstIndex(where: { $0.id == workflowId }) else {
            return nil
        }
        activeWorkflows[idx].recordActivity(
            entryId: entryId,
            action: action,
            detail: detail,
            status: status,
            attentionKind: attentionKind,
            now: now
        )
        if status == .waitingForInput, activeWorkflows[idx].status == .waitingForInput {
            if let currentId = selectedWorkflowId,
               let current = activeWorkflows.first(where: { $0.id == currentId }),
               current.status.needsUserAttention {
                // Keep current urgent task
            } else {
                selectedWorkflowId = workflowId
            }
        } else if autoFocusRunning, activeWorkflows[idx].status == .running {
            focusIfCurrentNotRunning(targetId: workflowId)
        }
        return activeWorkflows[idx]
    }

    @discardableResult
    public mutating func upsertSubagent(
        workflowId: String,
        subagentId: String,
        agentType: String?,
        label: String?,
        action: String?,
        detail: String?,
        status: StepStatus,
        now: Date = Date()
    ) -> WorkflowState? {
        guard let idx = activeWorkflows.firstIndex(where: { $0.id == workflowId }) else {
            return nil
        }
        activeWorkflows[idx].upsertSubagent(
            subagentId: subagentId,
            agentType: agentType,
            label: label,
            action: action,
            detail: detail,
            status: status,
            now: now
        )
        return activeWorkflows[idx]
    }

    @discardableResult
    public mutating func complete(
        workflowId: String,
        status: WorkflowStatus,
        message: String? = nil,
        now: Date = Date(),
        autoFocusNextRunning: Bool = false
    ) -> WorkflowState? {
        guard let idx = activeWorkflows.firstIndex(where: { $0.id == workflowId }) else {
            return nil
        }
        activeWorkflows[idx].complete(status: status, message: message, now: now)
        if autoFocusNextRunning, selectedWorkflowId == workflowId {
            if let urgent = activeWorkflows
                .filter({ $0.status.needsUserAttention && $0.id != workflowId })
                .max(by: { $0.updatedAt < $1.updatedAt }) {
                selectedWorkflowId = urgent.id
            } else if let nextRunning = activeWorkflows
                .filter({ !$0.status.isTerminal && $0.id != workflowId })
                .max(by: { $0.updatedAt < $1.updatedAt }) {
                selectedWorkflowId = nextRunning.id
            }
        }
        return activeWorkflows[idx]
    }

    /// Imports currently open terminal tabs and their foreground CLI states without overwriting
    /// any workflow already tracked live via IPC.
    @discardableResult
    public mutating func seedDiscoveredTab(_ tab: DiscoveredTerminalTab, now: Date = Date()) -> Bool {
        guard !activeWorkflows.contains(where: { $0.id == tab.workflowId }) else {
            return false
        }

        let def = WorkflowDefinition(
            id: tab.workflowId,
            title: tab.title,
            subtitle: tab.subtitle,
            icon: "terminal.fill",
            brand: tab.brand,
            mode: .activity,
            accentColor: tab.brand.defaultAccentHex,
            autoDismissSeconds: nil,
            currentAction: tab.currentAction,
            currentDetail: tab.currentDetail,
            hostApp: tab.hostApp,
            steps: []
        )
        var state = WorkflowState(from: def, now: now)
        state.startedAt = tab.startedAt
        state.updatedAt = tab.signalAt ?? tab.finishedAt ?? now
        state.hostApp = tab.hostApp
        if tab.hostApp != nil { observedHostIds.insert(tab.workflowId) }
        state.terminalApp = tab.terminalApp
        state.terminalTTY = tab.terminalApp != nil ? tab.tty : nil
        state.terminalWindowId = tab.windowId
        state.terminalWindowTitle = tab.windowTitle
        state.terminalWindowIndex = tab.windowIndex
        state.terminalTabIndex = tab.tabIndex
        state.isInFocusedWindow = tab.isInFocusedWindow
        if !tab.recentActivities.isEmpty {
            state.restoreActivities(tab.recentActivities, since: tab.startedAt)
        }
        if !tab.subagents.isEmpty {
            state.subagents = Array(tab.subagents.suffix(WorkflowState.maxSubagents))
        }
        if let msg = tab.statusMessage, !msg.isEmpty {
            state.statusMessage = msg
        }
        if !tab.isActivelyExecuting {
            state.complete(status: tab.terminalStatus ?? .succeeded, message: nil, now: tab.finishedAt ?? tab.startedAt)
        } else if let attention = tab.attentionKind {
            state.status = .waitingForInput
            state.attentionKind = attention
            // An existing tool may have requested permission after a newer tool started.
            if !state.activityLog.contains(where: { $0.status == .waitingForInput }),
               let lastIdx = state.activityLog.indices.last, !state.activityLog[lastIdx].status.isTerminal {
                state.activityLog[lastIdx].status = .waitingForInput
            }
        }
        activeWorkflows.append(state)
        if selectedWorkflowId == nil {
            selectedWorkflowId = state.id
        } else if tab.attentionKind != nil {
            let currentNeedsAttention = selectedWorkflowId.flatMap { id in
                activeWorkflows.first(where: { $0.id == id })?.status.needsUserAttention
            } ?? false
            if !currentNeedsAttention {
                selectedWorkflowId = state.id
            }
        } else if tab.isActivelyExecuting {
            focusIfCurrentNotRunning(targetId: state.id)
        }
        return true
    }

    /// Legacy convenience wrapper preserving earlier callers/tests.
    @discardableResult
    public mutating func reconcileDiscoveredTabs(
        _ tabs: [DiscoveredTerminalTab],
        enabledBrand: (BrandKind) -> Bool,
        ignoredWorkflowIds: Set<String> = [],
        authoritativeHosts: Set<HostAppKind> = [],
        now: Date = Date()
    ) -> (added: Int, removed: Int) {
        var brandsMap: [String: Bool] = [:]
        for b in BrandKind.allCases {
            brandsMap[b.rawValue] = enabledBrand(b)
        }
        let policy = TerminalVisibilityPolicy(
            syncMode: .mirrorAllTabs,
            multiWindowPolicy: .flattenAll,
            minDurationSeconds: 0,
            agentMinDurationSeconds: 0,
            ignoredCommands: [],
            enabledBrands: brandsMap
        )
        return reconcileDiscoveredTabs(
            tabs,
            policy: policy,
            ignoredWorkflowIds: ignoredWorkflowIds,
            authoritativeHosts: authoritativeHosts,
            now: now
        )
    }

    /// Reconciles live terminal tabs against tracked activity workflows under the user's visibility & window policy:
    /// - Tab-centric: binds terminal metadata (app, tty, windowId, windowIndex, tabIndex) onto every live card.
    /// - Enforces `syncMode` (mirrorAllTabs / activeTasksOnly / agentsOnly), duration threshold, ignored commands, and multi-window policy.
    /// - Smoothly transitions a TTY-anchored tab between idle shell and running command without spawning duplicate cards.
    /// - Authoritative ADE hosts (`authoritativeHosts`, e.g. `HostAppAdapterRegistry.authoritativeHosts`) have their
    ///   cards removed automatically when the host quits or closes tabs; non-authoritative IPC-only hosts stay preserved.
    /// - Preserves all structured workflows and non-terminal workflows untouched.
    @discardableResult
    public mutating func reconcileDiscoveredTabs(
        _ tabs: [DiscoveredTerminalTab],
        policy: TerminalVisibilityPolicy,
        ignoredWorkflowIds: Set<String> = [],
        authoritativeHosts: Set<HostAppKind> = [],
        snapshotStartedAt: Date? = nil,
        now: Date = Date()
    ) -> (added: Int, removed: Int) {
        let hasWindowFocusInfo = tabs.contains(where: { $0.windowId != nil })
        let existingById = Dictionary(uniqueKeysWithValues: activeWorkflows.map { ($0.id, $0) })

        // Public callers can supply repeated discoveries. Apply the first visible
        // record once, keeping its TTY, window metadata and ordering consistent.
        var liveIds = Set<String>()
        let visibleTabs = tabs.filter { tab in
            policy.shouldDisplay(
                tab,
                existingState: existingById[tab.workflowId],
                hasWindowFocusInfo: hasWindowFocusInfo,
                now: now
            ) && liveIds.insert(tab.workflowId).inserted
        }

        let reconciledADEHosts = authoritativeHosts.union(tabs.compactMap(\.hostApp))
        var removed = 0
        var nextRecheck: Date?
        // A scan can spend seconds in window automation. An empty snapshot
        // and a timestamp-less idle signal must not undo IPC received meanwhile.
        func predatesUpdate(_ item: WorkflowState) -> Bool {
            guard let snapshotStartedAt, item.updatedAt >= snapshotStartedAt else { return false }
            let retry = now.addingTimeInterval(1.5)
            nextRecheck = min(nextRecheck ?? retry, retry)
            return true
        }
        let staleIds = activeWorkflows.compactMap { wf -> String? in
            guard wf.isTerminalManaged else { return nil }
            if liveIds.contains(wf.id) || predatesUpdate(wf) { return nil }
            // A disabled agent must not be retained by the grace period for new host sessions.
            if let brand = wf.brand, brand.isAIAgent, !policy.isBrandEnabled(brand) { return wf.id }
            // Headless ADE sessions (e.g. Orca) are reconciled against their own `HostAppAdapter`.
            // - For authoritative hosts (registered in `HostAppAdapterRegistry`), quitting the host or closing
            //   all of its tabs yields 0 tabs in the scan and evicts the host's cards cleanly.
            // - For non-authoritative ADEs (IPC-only without a discovery adapter), preserve cards during terminal sync.
            if let hostApp = wf.hostApp, wf.terminalApp == nil {
                if !policy.isHostAppEnabled(hostApp) {
                    return wf.id
                }
                guard reconciledADEHosts.contains(hostApp) else { return nil }
                // If the host is still alive and reporting other open tabs, don't evict a brand-new running/waiting
                // IPC turn whose record might not have flushed to disk yet; if the host returned 0 tabs (app closed),
                // evict unconditionally so quitting the ADE clears all of its cards immediately.
                let hostHasAnyTabInScan = tabs.contains(where: { $0.hostApp == hostApp })
                let deadline = wf.startedAt.addingTimeInterval(3)
                if hostHasAnyTabInScan, !wf.status.isTerminal, !observedHostIds.contains(wf.id), now < deadline {
                    nextRecheck = min(nextRecheck ?? deadline, deadline)
                    return nil
                }
                return wf.id
            }
            // Enabled waiting tabs already bypass timing and focus filters in shouldDisplay.
            return wf.id
        }
        defer { nextHostRecheck = nextRecheck }
        for staleId in staleIds {
            observedHostIds.remove(staleId)
            if let idx = activeWorkflows.firstIndex(where: { $0.id == staleId }) {
                let wf = activeWorkflows.remove(at: idx)
                recordHistory(wf)
                removed += 1
            }
        }
        if removed > 0 {
            reconcileSelection()
        }

        var added = 0
        for tab in visibleTabs {
            guard !ignoredWorkflowIds.contains(tab.workflowId) else { continue }
            if let existingIdx = activeWorkflows.firstIndex(where: { $0.id == tab.workflowId }) {
                guard !predatesUpdate(activeWorkflows[existingIdx]) else { continue }
                // Keep terminal & ADE host topology metadata synchronized in place
                if let hostApp = tab.hostApp {
                    activeWorkflows[existingIdx].hostApp = hostApp
                    observedHostIds.insert(tab.workflowId)
                }
                activeWorkflows[existingIdx].terminalApp = tab.terminalApp
                activeWorkflows[existingIdx].terminalTTY = tab.terminalApp != nil ? tab.tty : nil
                activeWorkflows[existingIdx].terminalWindowId = tab.windowId
                activeWorkflows[existingIdx].terminalWindowTitle = tab.windowTitle
                activeWorkflows[existingIdx].terminalWindowIndex = tab.windowIndex
                activeWorkflows[existingIdx].terminalTabIndex = tab.tabIndex
                activeWorkflows[existingIdx].isInFocusedWindow = tab.isInFocusedWindow

                // Keep topology, but never replay stale activities or results over newer IPC.
                let previous = activeWorkflows[existingIdx]
                let isHostTab = tab.hostApp != nil && tab.terminalApp == nil
                if let at = tab.signalAt, at < previous.updatedAt { continue }
                if isHostTab, !tab.isActivelyExecuting, let end = tab.finishedAt, end < previous.updatedAt { continue }
                if isHostTab, tab.isActivelyExecuting, previous.status.isTerminal,
                   tab.startedAt <= (previous.finishedAt ?? previous.updatedAt) { continue }

                // Upgrade generic placeholder title once CLI writes its real session title
                let currentTitle = activeWorkflows[existingIdx].title
                let brandName = activeWorkflows[existingIdx].brand?.displayName
                let isGenericCurrent = currentTitle == brandName
                    || currentTitle.hasPrefix("ttys")
                    || (brandName != nil && currentTitle.hasPrefix("\(brandName!) ·"))
                if isGenericCurrent && tab.title != currentTitle && tab.title != brandName {
                    activeWorkflows[existingIdx].title = tab.title
                }

                // Backfill sparse seeded activity details when richer transcript/hook context arrives
                if activeWorkflows[existingIdx].activityLog.count <= 1 && tab.recentActivities.count > activeWorkflows[existingIdx].activityLog.count {
                    activeWorkflows[existingIdx].restoreActivities(tab.recentActivities, since: tab.startedAt)
                }
                if !tab.subagents.isEmpty && !activeWorkflows[existingIdx].status.isTerminal {
                    Self.mergeDiscoveredSubagents(tab.subagents, into: &activeWorkflows[existingIdx].subagents)
                }
                if activeWorkflows[existingIdx].currentAction == activeWorkflows[existingIdx].subtitle
                    || activeWorkflows[existingIdx].currentAction == activeWorkflows[existingIdx].title {
                    if tab.currentAction != activeWorkflows[existingIdx].subtitle && tab.currentAction != activeWorkflows[existingIdx].title {
                        activeWorkflows[existingIdx].currentAction = tab.currentAction
                        activeWorkflows[existingIdx].currentDetail = tab.currentDetail
                    }
                }
                if activeWorkflows[existingIdx].status.isTerminal,
                   activeWorkflows[existingIdx].statusMessage == nil,
                   let discoveredSummary = tab.statusMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !discoveredSummary.isEmpty {
                    activeWorkflows[existingIdx].statusMessage = discoveredSummary
                    activeWorkflows[existingIdx].currentAction = discoveredSummary
                }

                // For TTY-anchored shell tabs in mirror mode, sync live shell <-> command transitions in place
                if Self.isTTYAnchoredWorkflowId(tab.workflowId) {
                    if tab.isIdleShell {
                        if !activeWorkflows[existingIdx].status.isTerminal {
                            activeWorkflows[existingIdx].complete(status: .succeeded, message: nil, now: now)
                        }
                        if activeWorkflows[existingIdx].brand != .terminal {
                            activeWorkflows[existingIdx].brand = .terminal
                            activeWorkflows[existingIdx].accentColorHex = BrandKind.terminal.defaultAccentHex
                        }
                        if activeWorkflows[existingIdx].title != tab.title {
                            activeWorkflows[existingIdx].title = tab.title
                        }
                        activeWorkflows[existingIdx].currentAction = tab.currentAction
                        activeWorkflows[existingIdx].currentDetail = tab.currentDetail
                    } else if tab.isActivelyExecuting && !policy.isCommandIgnored(tab.rawCommand) {
                        let elapsed = now.timeIntervalSince(tab.startedAt)
                        if elapsed >= Double(policy.minDurationSeconds) || policy.syncMode == .mirrorAllTabs {
                            if activeWorkflows[existingIdx].status.isTerminal {
                                activeWorkflows[existingIdx].status = .running
                                activeWorkflows[existingIdx].startedAt = tab.startedAt
                                activeWorkflows[existingIdx].finishedAt = nil
                            }
                            activeWorkflows[existingIdx].brand = tab.brand
                            activeWorkflows[existingIdx].accentColorHex = tab.brand.defaultAccentHex
                            activeWorkflows[existingIdx].title = tab.title
                            activeWorkflows[existingIdx].currentAction = tab.currentAction
                            activeWorkflows[existingIdx].currentDetail = tab.currentDetail
                            activeWorkflows[existingIdx].updatedAt = now
                        }
                    }
                }

                if isHostTab {
                    if !tab.isActivelyExecuting, let terminal = tab.terminalStatus, terminal.isTerminal {
                        let end = tab.finishedAt ?? now
                        if previous.status != terminal || previous.statusMessage != tab.statusMessage {
                            activeWorkflows[existingIdx].complete(status: terminal, message: tab.statusMessage, now: end)
                            if selectedWorkflowId == tab.workflowId { focusNextRunningIfCurrentTerminal() }
                        }
                        continue
                    }
                    if tab.isActivelyExecuting, previous.status.isTerminal {
                        activeWorkflows[existingIdx].status = .running
                        activeWorkflows[existingIdx].startedAt = tab.startedAt
                        activeWorkflows[existingIdx].updatedAt = tab.signalAt ?? tab.startedAt
                        activeWorkflows[existingIdx].finishedAt = nil
                        activeWorkflows[existingIdx].statusMessage = nil
                        activeWorkflows[existingIdx].currentAction = tab.currentAction
                        activeWorkflows[existingIdx].currentDetail = tab.currentDetail
                        activeWorkflows[existingIdx].subagents = Array(tab.subagents.suffix(WorkflowState.maxSubagents))
                        if !tab.recentActivities.isEmpty {
                            activeWorkflows[existingIdx].restoreActivities(tab.recentActivities, since: tab.startedAt)
                        }
                    }
                }

                // Reconcile host-published live signals uniformly across all adapters
                switch tab.liveSignal {
                case .idle(let idleAt):
                    if !activeWorkflows[existingIdx].status.isTerminal,
                       idleAt >= activeWorkflows[existingIdx].updatedAt.addingTimeInterval(-0.5) {
                        let wasWaiting = activeWorkflows[existingIdx].status == .waitingForInput
                        activeWorkflows[existingIdx].complete(
                            status: wasWaiting ? .cancelled : .succeeded,
                            message: nil,
                            now: idleAt
                        )
                        if selectedWorkflowId == tab.workflowId {
                            focusNextRunningIfCurrentTerminal()
                        }
                    }

                case .waiting(let attention, let signalAction, let signalDetail):
                    if tab.isActivelyExecuting {
                        if previous.status.isTerminal && tab.startedAt <= (previous.finishedAt ?? previous.updatedAt) {
                            continue
                        }
                        let resolvedAction = signalAction?.trimmingCharacters(in: .whitespacesAndNewlines)
                        let nextAction = (resolvedAction?.isEmpty == false) ? resolvedAction! : tab.currentAction
                        let nextDetail = signalDetail ?? tab.currentDetail
                        let pending = tab.recentActivities.last { $0.status == .waitingForInput }
                        let current = previous.activityLog.last { $0.status == .waitingForInput }
                        if activeWorkflows[existingIdx].status != .waitingForInput
                            || activeWorkflows[existingIdx].attentionKind != attention
                            || activeWorkflows[existingIdx].currentAction != nextAction
                            || activeWorkflows[existingIdx].currentDetail != nextDetail
                            || (pending != nil && pending?.id != current?.id) {
                            activeWorkflows[existingIdx].status = .waitingForInput
                            activeWorkflows[existingIdx].attentionKind = attention
                            activeWorkflows[existingIdx].finishedAt = nil
                            if !nextAction.isEmpty && nextAction != activeWorkflows[existingIdx].title {
                                activeWorkflows[existingIdx].currentAction = nextAction
                                activeWorkflows[existingIdx].currentDetail = nextDetail
                            }
                            if let pending {
                                activeWorkflows[existingIdx].recordActivity(
                                    entryId: pending.id, action: nextAction, detail: nextDetail,
                                    status: .waitingForInput, attentionKind: attention, now: tab.signalAt ?? now
                                )
                            } else if let lastIdx = activeWorkflows[existingIdx].activityLog.indices.last,
                                      !activeWorkflows[existingIdx].activityLog[lastIdx].status.isTerminal {
                                activeWorkflows[existingIdx].activityLog[lastIdx].status = .waitingForInput
                            }
                            activeWorkflows[existingIdx].updatedAt = tab.signalAt ?? now
                            let currentNeedsAttention = selectedWorkflowId.flatMap { id in
                                activeWorkflows.first(where: { $0.id == id })?.status.needsUserAttention
                            } ?? false
                            if !currentNeedsAttention {
                                selectedWorkflowId = tab.workflowId
                            }
                        }
                    }

                case .running:
                    if tab.isActivelyExecuting,
                       activeWorkflows[existingIdx].status == .waitingForInput {
                        activeWorkflows[existingIdx].status = .running
                        activeWorkflows[existingIdx].attentionKind = nil
                        if let waiting = activeWorkflows[existingIdx].activityLog.lastIndex(where: { $0.status == .waitingForInput }) {
                            activeWorkflows[existingIdx].activityLog[waiting].status = .running
                        }
                        activeWorkflows[existingIdx].updatedAt = tab.signalAt ?? now
                    }

                case .none:
                    break
                }
            } else if seedDiscoveredTab(tab, now: now) {
                added += 1
            }
        }

        // Align terminal tab ordering with discovered window/tab topology while keeping non-terminal workflows ahead
        if visibleTabs.count > 1 && hasWindowFocusInfo {
            let orderIndex = Dictionary(visibleTabs.enumerated().map { ($0.element.workflowId, $0.offset) }, uniquingKeysWith: min)
            activeWorkflows.sort { lhs, rhs in
                let lo = orderIndex[lhs.id]
                let ro = orderIndex[rhs.id]
                switch (lo, ro) {
                case let (l?, r?): return l < r
                case (nil, _?): return true
                case (_?, nil): return false
                case (nil, nil): return false
                }
            }
        }

        reconcileSelection()
        return (added, removed)
    }

    public static func isTTYAnchoredWorkflowId(_ id: String) -> Bool {
        id.hasPrefix("term-tty-") || id.hasPrefix("iterm-tty-")
    }

    public static func isManagedTerminalWorkflowId(_ id: String) -> Bool {
        id.hasPrefix("term-tty-")
            || id.hasPrefix("term-")
            || id.hasPrefix("iterm-tty-")
            || id.hasPrefix("iterm-")
            || AgentAdapterRegistry.isAdapterWorkflowId(id)
    }

    private static func mergeDiscoveredSubagents(
        _ discovered: [SubagentState],
        into existing: inout [SubagentState]
    ) {
        for sub in discovered {
            if let idx = existing.firstIndex(where: { $0.id == sub.id }) {
                if sub.updatedAt >= existing[idx].updatedAt && (!existing[idx].status.isTerminal || sub.status.isTerminal) {
                    existing[idx].status = sub.status
                    if !sub.agentType.isEmpty { existing[idx].agentType = sub.agentType }
                    if !sub.label.isEmpty { existing[idx].label = sub.label }
                    if let act = sub.currentAction, !act.isEmpty { existing[idx].currentAction = act }
                    if let det = sub.currentDetail { existing[idx].currentDetail = det }
                    existing[idx].updatedAt = max(existing[idx].updatedAt, sub.updatedAt)
                    existing[idx].finishedAt = sub.finishedAt ?? existing[idx].finishedAt
                }
            } else {
                existing.append(sub)
            }
        }
        if existing.count > WorkflowState.maxSubagents {
            let active = existing.filter { !$0.status.isTerminal }
            let done = existing.filter { $0.status.isTerminal }
                .sorted { $0.updatedAt > $1.updatedAt }
            let keepDone = Array(done.prefix(max(0, WorkflowState.maxSubagents - active.count)))
            existing = Array((active + keepDone).prefix(WorkflowState.maxSubagents))
        }
    }

    public mutating func focusNextRunningIfCurrentTerminal() {
        guard !hasManualSelection, let currentId = selectedWorkflowId,
              let current = activeWorkflows.first(where: { $0.id == currentId }),
              current.status.isTerminal else {
            return
        }
        if let urgent = activeWorkflows
            .filter({ $0.status.needsUserAttention })
            .max(by: { $0.updatedAt < $1.updatedAt }) {
            selectedWorkflowId = urgent.id
        } else if let nextRunning = activeWorkflows
            .filter({ !$0.status.isTerminal })
            .max(by: { $0.updatedAt < $1.updatedAt }) {
            selectedWorkflowId = nextRunning.id
        }
    }

    private mutating func focusIfCurrentNotRunning(targetId: String) {
        if hasManualSelection || selectedWorkflowId == targetId { return }
        if let currentId = selectedWorkflowId,
           let current = activeWorkflows.first(where: { $0.id == currentId }),
           !current.status.isTerminal {
            return
        }
        selectedWorkflowId = targetId
    }

    @discardableResult
    public mutating func dismiss(workflowId: String) -> WorkflowState? {
        guard let idx = activeWorkflows.firstIndex(where: { $0.id == workflowId }) else {
            return nil
        }
        let removed = activeWorkflows.remove(at: idx)
        observedHostIds.remove(removed.id)
        recordHistory(removed)
        reconcileSelection()
        return removed
    }

    public mutating func select(workflowId: String) {
        guard activeWorkflows.contains(where: { $0.id == workflowId }) else { return }
        selectedWorkflowId = workflowId
        hasManualSelection = true
    }

    public mutating func ensureValidSelection() {
        reconcileSelection()
    }

    public mutating func dismissCompleted() {
        let completed = activeWorkflows.filter { $0.status.isTerminal }
        for workflow in completed {
            observedHostIds.remove(workflow.id)
            recordHistory(workflow)
        }
        activeWorkflows.removeAll { $0.status.isTerminal }
        reconcileSelection()
    }

    public mutating func clearAll() {
        for workflow in activeWorkflows {
            recordHistory(workflow)
        }
        activeWorkflows.removeAll()
        observedHostIds.removeAll()
        nextHostRecheck = nil
        selectedWorkflowId = nil
    }

    private mutating func recordHistory(_ workflow: WorkflowState) {
        recentHistory.removeAll { $0.id == workflow.id }
        recentHistory.insert(workflow, at: 0)
        trimHistory()
    }

    private mutating func trimHistory() {
        if recentHistory.count > maxHistoryCount {
            recentHistory.removeLast(recentHistory.count - maxHistoryCount)
        }
    }

    private mutating func reconcileSelection() {
        if let selectedWorkflowId,
           activeWorkflows.contains(where: { $0.id == selectedWorkflowId }) {
            return
        }
        selectedWorkflowId = activeWorkflows.first(where: { !$0.status.isTerminal })?.id
            ?? activeWorkflows.first?.id
    }
}

extension WorkflowState {
    public var isTerminalManaged: Bool {
        guard isActivityMode else { return false }
        return isNativeHook == true || terminalTTY != nil || terminalApp != nil || hostApp != nil
            || WorkflowEngine.isTTYAnchoredWorkflowId(id)
    }
}
