import Foundation

public struct WorkflowEngine: Sendable, Equatable {
    public private(set) var activeWorkflows: [WorkflowState] = []
    public private(set) var recentHistory: [WorkflowState] = []
    public private(set) var selectedWorkflowId: String?

    public let maxHistoryCount: Int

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
        if let idx = activeWorkflows.firstIndex(where: { $0.id == definition.id }) {
            activeWorkflows[idx].applyDefinitionUpdate(definition, now: now)
            if autoFocusRunning {
                selectedWorkflowId = definition.id
            }
            return activeWorkflows[idx]
        }

        let state = WorkflowState(from: definition, now: now)
        activeWorkflows.insert(state, at: 0)
        if autoFocusRunning || selectedWorkflowId == nil {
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
        if status == .waitingForInput {
            // Waiting for user decision / permission prompt is urgent: always bring it to focus
            // unless the user is already focused on another waiting-for-input task.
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
            // Prioritize any workflow waiting for user input, then the most recently updated still-running workflow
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

    /// Imports currently open iTerm2 tabs and their foreground CLI states without overwriting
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
            steps: []
        )
        var state = WorkflowState(from: def, now: now)
        state.startedAt = tab.startedAt
        state.updatedAt = now
        if !tab.isActivelyExecuting {
            state.status = .succeeded
            state.finishedAt = tab.finishedAt ?? tab.startedAt
            for idx in state.activityLog.indices {
                state.activityLog[idx].status = .succeeded
            }
        }
        activeWorkflows.append(state)
        if selectedWorkflowId == nil {
            selectedWorkflowId = state.id
        } else if tab.isActivelyExecuting {
            focusIfCurrentNotRunning(targetId: state.id)
        }
        return true
    }

    /// Reconciles live iTerm2 tabs against currently tracked activity workflows:
    /// - Seeds newly opened tabs (when their brand is enabled and not manually dismissed).
    /// - Removes tracked iTerm2 activity workflows whose tab / session has closed (or whose brand was disabled).
    /// - Preserves all structured workflows and non-terminal workflows untouched.
    @discardableResult
    public mutating func reconcileDiscoveredTabs(
        _ tabs: [DiscoveredTerminalTab],
        enabledBrand: (BrandKind) -> Bool,
        ignoredWorkflowIds: Set<String> = [],
        now: Date = Date()
    ) -> (added: Int, removed: Int) {
        let filteredTabs = tabs.filter { enabledBrand($0.brand) }
        let liveIds = Set(filteredTabs.map(\.workflowId))

        var removed = 0
        // Prune tracked terminal activity workflows that no longer exist in iTerm2
        // (recognized by their iTerm/native-hook workflowId prefixes)
        let staleIds = activeWorkflows.compactMap { wf -> String? in
            guard wf.isActivityMode, Self.isManagedTerminalWorkflowId(wf.id) else { return nil }
            return liveIds.contains(wf.id) ? nil : wf.id
        }
        for staleId in staleIds {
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
        for tab in filteredTabs {
            guard !ignoredWorkflowIds.contains(tab.workflowId) else { continue }
            if let existingIdx = activeWorkflows.firstIndex(where: { $0.id == tab.workflowId }) {
                // Upgrade a generic placeholder title (e.g. brand name or directory fallback) once the
                // CLI writes its real session title (e.g. Grok meta.json / Claude session name).
                let currentTitle = activeWorkflows[existingIdx].title
                let brandName = activeWorkflows[existingIdx].brand?.displayName
                let isGenericCurrent = currentTitle == brandName
                    || currentTitle.hasPrefix("ttys")
                    || (brandName != nil && currentTitle.hasPrefix("\(brandName!) ·"))
                if isGenericCurrent && tab.title != currentTitle && tab.title != brandName {
                    activeWorkflows[existingIdx].title = tab.title
                }

                // If the host CLI itself transitioned to authoritative idle AFTER our latest update
                // (e.g. user declined AskUserQuestion or pressed Esc in Claude Code where Stop hook does not fire),
                // settle the stuck waiting/running card automatically so UI stays in sync.
                if let idleAt = tab.hostIdleAt,
                   !activeWorkflows[existingIdx].status.isTerminal,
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
            } else if seedDiscoveredTab(tab, now: now) {
                added += 1
            }
        }
        return (added, removed)
    }

    public static func isManagedTerminalWorkflowId(_ id: String) -> Bool {
        id.hasPrefix("iterm-tty-")
            || id.hasPrefix("iterm-")
            || id.hasPrefix("grok-")
            || id.hasPrefix("claude-")
            || id.hasPrefix("pi-")
    }

    public mutating func focusNextRunningIfCurrentTerminal() {
        guard let currentId = selectedWorkflowId,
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
        if selectedWorkflowId == targetId { return }
        if let currentId = selectedWorkflowId,
           let current = activeWorkflows.first(where: { $0.id == currentId }),
           !current.status.isTerminal {
            // Current selection is also actively running; don't yank focus mid-flight.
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
        recordHistory(removed)
        reconcileSelection()
        return removed
    }

    public mutating func select(workflowId: String) {
        guard activeWorkflows.contains(where: { $0.id == workflowId }) else { return }
        selectedWorkflowId = workflowId
    }

    public mutating func dismissCompleted() {
        let completed = activeWorkflows.filter { $0.status.isTerminal }
        for workflow in completed {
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
        selectedWorkflowId = nil
    }

    private mutating func recordHistory(_ workflow: WorkflowState) {
        recentHistory.removeAll { $0.id == workflow.id }
        recentHistory.insert(workflow, at: 0)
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
