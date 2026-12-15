import Foundation
import NotchFlowCore
import Observation

public enum IslandPresentationState: Equatable, Sendable {
    case idle
    case compact
    case expanded
}

@MainActor
@Observable
public final class WorkflowStore {
    public let settingsStore: SettingsStore
    public private(set) var engine = WorkflowEngine(maxHistoryCount: 10)
    public private(set) var isExpanded = false
    public private(set) var isHovered = false
    public private(set) var socketStatus: String = "未启动"
    public private(set) var lastError: String?
    public var measuredExpandedHeight: CGFloat?

    private var dismissTasks: [String: Task<Void, Never>] = [:]
    private var hoverExpandTask: Task<Void, Never>?
    private var hoverCollapseTask: Task<Void, Never>?
    /// Terminal workflow IDs the user manually closed via the tab's `×` button, so background sync
    /// does not immediately re-add them until a new live IPC event starts on that session.
    private var manuallyDismissedTerminalIds: Set<String> = []

    public init(settingsStore: SettingsStore = SettingsStore()) {
        self.settingsStore = settingsStore
        self.engine = WorkflowEngine(maxHistoryCount: settingsStore.maxHistoryCount)
    }

    public var activeWorkflows: [WorkflowState] {
        engine.activeWorkflows
    }

    public var recentHistory: [WorkflowState] {
        engine.recentHistory
    }

    public var primaryWorkflow: WorkflowState? {
        engine.primaryWorkflow
    }

    public var selectedWorkflowId: String? {
        engine.selectedWorkflowId
    }

    public var runningCount: Int {
        engine.runningCount
    }

    public var attentionCount: Int {
        engine.attentionCount
    }

    public var presentationState: IslandPresentationState {
        guard settingsStore.islandEnabled, primaryWorkflow != nil else { return .idle }
        return isExpanded ? .expanded : .compact
    }

    public func setSocketStatus(_ status: String, error: String? = nil) {
        self.socketStatus = status
        self.lastError = error
    }

    public func handle(_ request: IPCRequest) -> IPCResponse {
        let now = Date()
        switch request {
        case .ping:
            return .success(activeCount: engine.activeWorkflows.count)

        case .start(let definition):
            guard !definition.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .failure("workflow.id must not be empty")
            }
            let isActivity = (definition.mode ?? (definition.steps.isEmpty ? .activity : .structured)) == .activity
            if isActivity {
                guard settingsStore.terminalTrackingEnabled else {
                    return .success(activeCount: engine.activeWorkflows.count)
                }
                if let brand = definition.brand, !settingsStore.isBrandEnabled(brand) {
                    return .success(activeCount: engine.activeWorkflows.count)
                }
            }
            cancelDismissTimer(for: definition.id)
            manuallyDismissedTerminalIds.remove(definition.id)
            _ = engine.start(
                definition,
                now: now,
                autoFocusRunning: settingsStore.autoFocusRunningWorkflow
            )
            return .success(activeCount: engine.activeWorkflows.count)

        case .step(let workflowId, let stepId, let status, let progress, let detail, let title):
            guard engine.updateStep(
                workflowId: workflowId,
                stepId: stepId,
                status: status,
                progress: progress,
                detail: detail,
                title: title,
                now: now,
                autoFocusRunning: settingsStore.autoFocusRunningWorkflow && !isExpanded
            ) != nil else {
                return .failure("Unknown workflowId '\(workflowId)' or stepId '\(stepId)'")
            }
            return .success(activeCount: engine.activeWorkflows.count)

        case .upsertSteps(let workflowId, let steps):
            guard engine.upsertSteps(workflowId: workflowId, steps: steps, now: now) != nil else {
                return .failure("Unknown workflowId '\(workflowId)'")
            }
            return .success(activeCount: engine.activeWorkflows.count)

        case .activity(let workflowId, let entryId, let action, let detail, let status, let attentionKind):
            guard engine.recordActivity(
                workflowId: workflowId,
                entryId: entryId,
                action: action,
                detail: detail,
                status: status ?? .running,
                attentionKind: attentionKind,
                now: now,
                autoFocusRunning: settingsStore.autoFocusRunningWorkflow && !isExpanded
            ) != nil else {
                return .failure("Unknown workflowId '\(workflowId)'")
            }
            return .success(activeCount: engine.activeWorkflows.count)

        case .finish(let workflowId, let message):
            guard let updated = engine.complete(
                workflowId: workflowId,
                status: .succeeded,
                message: message,
                now: now,
                autoFocusNextRunning: settingsStore.autoFocusRunningWorkflow && !isExpanded
            ) else {
                return .failure("Unknown workflowId '\(workflowId)'")
            }
            scheduleAutoDismissIfConfigured(for: updated)
            return .success(activeCount: engine.activeWorkflows.count)

        case .fail(let workflowId, let message):
            guard let updated = engine.complete(
                workflowId: workflowId,
                status: .failed,
                message: message,
                now: now,
                autoFocusNextRunning: settingsStore.autoFocusRunningWorkflow && !isExpanded
            ) else {
                return .failure("Unknown workflowId '\(workflowId)'")
            }
            scheduleAutoDismissIfConfigured(for: updated)
            return .success(activeCount: engine.activeWorkflows.count)

        case .cancel(let workflowId, let message):
            guard let updated = engine.complete(
                workflowId: workflowId,
                status: .cancelled,
                message: message,
                now: now,
                autoFocusNextRunning: settingsStore.autoFocusRunningWorkflow && !isExpanded
            ) else {
                return .failure("Unknown workflowId '\(workflowId)'")
            }
            scheduleAutoDismissIfConfigured(for: updated)
            return .success(activeCount: engine.activeWorkflows.count)

        case .dismiss(let workflowId):
            dismiss(workflowId: workflowId)
            return .success(activeCount: engine.activeWorkflows.count)
        }
    }

    public func select(workflowId: String) {
        engine.select(workflowId: workflowId)
    }

    public func dismiss(workflowId: String) {
        cancelDismissTimer(for: workflowId)
        if WorkflowEngine.isManagedTerminalWorkflowId(workflowId) {
            manuallyDismissedTerminalIds.insert(workflowId)
        }
        _ = engine.dismiss(workflowId: workflowId)
        if engine.activeWorkflows.isEmpty {
            isExpanded = false
            isHovered = false
            cancelHoverTasks()
        }
    }

    public func dismissCompleted() {
        let terminalIds = engine.activeWorkflows.filter { $0.status.isTerminal }.map(\.id)
        for id in terminalIds {
            cancelDismissTimer(for: id)
            if WorkflowEngine.isManagedTerminalWorkflowId(id) {
                manuallyDismissedTerminalIds.insert(id)
            }
        }
        engine.dismissCompleted()
        if engine.activeWorkflows.isEmpty {
            isExpanded = false
            isHovered = false
            cancelHoverTasks()
        }
    }

    public func clearAll() {
        for wf in engine.activeWorkflows where WorkflowEngine.isManagedTerminalWorkflowId(wf.id) {
            manuallyDismissedTerminalIds.insert(wf.id)
        }
        for task in dismissTasks.values {
            task.cancel()
        }
        dismissTasks.removeAll()
        engine.clearAll()
        isExpanded = false
        isHovered = false
        cancelHoverTasks()
    }

    @discardableResult
    public func syncExistingITermTabs() -> Int {
        guard settingsStore.terminalTrackingEnabled else { return 0 }
        // Manual sync resets user-dismissed exclusions so all open iTerm2 tabs reappear
        manuallyDismissedTerminalIds.removeAll()
        let tabs = ITermSessionDiscovery.discoverExistingTabs()
        let result = reconcileITermTabs(tabs)
        return result.added
    }

    @discardableResult
    public func reconcileITermTabs(_ tabs: [DiscoveredTerminalTab]) -> (added: Int, removed: Int) {
        guard settingsStore.terminalTrackingEnabled else { return (0, 0) }
        let liveIds = Set(tabs.map(\.workflowId))
        // Clean up dismissed memory for tabs that have actually been closed in iTerm2
        manuallyDismissedTerminalIds = manuallyDismissedTerminalIds.intersection(liveIds)

        let result = engine.reconcileDiscoveredTabs(
            tabs,
            enabledBrand: { [settingsStore] brand in settingsStore.isBrandEnabled(brand) },
            ignoredWorkflowIds: manuallyDismissedTerminalIds,
            now: Date()
        )
        if engine.activeWorkflows.isEmpty {
            isExpanded = false
            isHovered = false
            cancelHoverTasks()
        }
        return result
    }

    public func toggleExpanded() {
        guard primaryWorkflow != nil else { return }
        cancelHoverTasks()
        isExpanded.toggle()
    }

    public func collapse() {
        cancelHoverTasks()
        isExpanded = false
        if settingsStore.autoFocusRunningWorkflow {
            engine.focusNextRunningIfCurrentTerminal()
        }
    }

    public func setHovered(_ hovering: Bool) {
        guard settingsStore.islandEnabled, primaryWorkflow != nil else {
            isHovered = false
            isExpanded = false
            cancelHoverTasks()
            return
        }

        isHovered = hovering
        cancelHoverTasks()

        if hovering {
            guard settingsStore.hoverToExpand, !isExpanded else { return }
            let delayMs = max(0, settingsStore.hoverExpandDelayMs)
            hoverExpandTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(delayMs))
                guard !Task.isCancelled else { return }
                if let self, self.isHovered, self.settingsStore.islandEnabled, self.primaryWorkflow != nil {
                    self.isExpanded = true
                }
            }
        } else {
            guard isExpanded else { return }
            hoverCollapseTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(260))
                guard !Task.isCancelled else { return }
                if let self, !self.isHovered {
                    self.isExpanded = false
                    if self.settingsStore.autoFocusRunningWorkflow {
                        self.engine.focusNextRunningIfCurrentTerminal()
                    }
                }
            }
        }
    }

    private func cancelHoverTasks() {
        hoverExpandTask?.cancel()
        hoverExpandTask = nil
        hoverCollapseTask?.cancel()
        hoverCollapseTask = nil
    }

    private func cancelDismissTimer(for workflowId: String) {
        dismissTasks[workflowId]?.cancel()
        dismissTasks.removeValue(forKey: workflowId)
    }

    private func scheduleAutoDismissIfConfigured(for workflow: WorkflowState) {
        cancelDismissTimer(for: workflow.id)
        let configuredDelay: Double?
        if let explicit = workflow.autoDismissSeconds, explicit > 0 {
            configuredDelay = explicit
        } else if !settingsStore.retainCompletedWorkflows {
            configuredDelay = max(1.0, settingsStore.defaultAutoDismissSeconds)
        } else {
            configuredDelay = nil
        }

        guard let delay = configuredDelay, delay > 0 else {
            return
        }
        let workflowId = workflow.id
        dismissTasks[workflowId] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            guard let self else { return }
            while self.isHovered && self.isExpanded {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
            }
            self.dismiss(workflowId: workflowId)
        }
    }
}
