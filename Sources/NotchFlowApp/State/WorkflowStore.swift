import AppKit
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
    public private(set) var isPinnedExpanded = false
    public private(set) var socketStatus: String = "未启动"
    public private(set) var lastError: String?
    public var measuredExpandedHeight: CGFloat?

    private var dismissTasks: [String: Task<Void, Never>] = [:]
    private var hoverExpandTask: Task<Void, Never>?
    private var hoverCollapseTask: Task<Void, Never>?
    private var suppressHoverExpandUntil: Date?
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
                if let hostApp = definition.hostApp, !settingsStore.isHostAppEnabled(hostApp) {
                    return .success(activeCount: engine.activeWorkflows.count)
                }
                if let brand = definition.brand {
                    if !settingsStore.isBrandEnabled(brand) {
                        return .success(activeCount: engine.activeWorkflows.count)
                    }
                    if settingsStore.terminalSyncMode == .agentsOnly && !brand.isAIAgent {
                        return .success(activeCount: engine.activeWorkflows.count)
                    }
                    if !brand.isAIAgent {
                        let cmdCandidate = definition.currentDetail ?? definition.currentAction ?? definition.title
                        if settingsStore.settings.isCommandIgnored(cmdCandidate) {
                            return .success(activeCount: engine.activeWorkflows.count)
                        }
                    }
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

        case .subagent(let workflowId, let subagentId, let agentType, let label, let action, let detail, let status):
            guard engine.upsertSubagent(
                workflowId: workflowId,
                subagentId: subagentId,
                agentType: agentType,
                label: label,
                action: action,
                detail: detail,
                status: status,
                now: now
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
            isPinnedExpanded = false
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
            isPinnedExpanded = false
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
        isPinnedExpanded = false
        isHovered = false
        cancelHoverTasks()
    }

    @discardableResult
    public func syncExistingITermTabs() -> Int {
        guard settingsStore.terminalTrackingEnabled else { return 0 }
        // Manual sync resets user-dismissed exclusions so all matching terminal tabs reappear
        manuallyDismissedTerminalIds.removeAll()
        let enabledTerminals = settingsStore.settings.enabledTerminalSet
        let enabledHostApps = settingsStore.settings.enabledHostAppSet
        let windowMeta: [String: TerminalWindowTabMeta] = settingsStore.enableWindowAutomation
            ? TerminalWindowInspector.inspectWindows(for: enabledTerminals.filter(\.supportsWindowAutomation))
            : [:]
        let tabs = TerminalSessionDiscovery.discoverExistingTabs(
            enabledTerminals: enabledTerminals,
            enabledHostApps: enabledHostApps,
            windowMetadata: windowMeta
        )
        let result = reconcileITermTabs(tabs)
        return result.added
    }

    @discardableResult
    public func reconcileITermTabs(_ tabs: [DiscoveredTerminalTab]) -> (added: Int, removed: Int) {
        guard settingsStore.terminalTrackingEnabled else { return (0, 0) }
        let liveIds = Set(tabs.map(\.workflowId))
        // Clean up dismissed memory for tabs that have actually been closed
        manuallyDismissedTerminalIds = manuallyDismissedTerminalIds.intersection(liveIds)

        let policy = TerminalVisibilityPolicy(settings: settingsStore.settings)
        let result = engine.reconcileDiscoveredTabs(
            tabs,
            policy: policy,
            ignoredWorkflowIds: manuallyDismissedTerminalIds,
            authoritativeHosts: HostAppAdapterRegistry.authoritativeHosts,
            now: Date()
        )
        if engine.activeWorkflows.isEmpty {
            isExpanded = false
            isPinnedExpanded = false
            isHovered = false
            cancelHoverTasks()
        }
        return result
    }

    public func focusTerminalTab(for workflow: WorkflowState) {
        if settingsStore.enableWindowAutomation,
           let app = workflow.terminalApp,
           app.supportsWindowAutomation,
           let tty = workflow.terminalTTY, !tty.isEmpty {
            if isExpanded {
                collapse()
            }
            DispatchQueue.global(qos: .userInitiated).async {
                _ = TerminalWindowInspector.focusTab(app: app, tty: tty)
            }
            return
        }

        if let hostApp = workflow.hostApp {
            if isExpanded {
                collapse()
            }
            Self.activateHostApp(hostApp)
        }
    }

    public func canFocusTerminalTab(for workflow: WorkflowState?) -> Bool {
        guard let workflow else { return false }
        if settingsStore.enableWindowAutomation,
           let app = workflow.terminalApp,
           app.supportsWindowAutomation,
           let tty = workflow.terminalTTY, !tty.isEmpty {
            return true
        }
        return workflow.hostApp != nil
    }

    private static func activateHostApp(_ hostApp: HostAppKind) {
        for bundleId in hostApp.bundleIdentifiers {
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first {
                running.activate()
                return
            }
        }
        for appPath in hostApp.appPaths where FileManager.default.fileExists(atPath: appPath) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: appPath), configuration: config)
            return
        }
    }

    public func focusPrimaryTerminalTab() {
        engine.ensureValidSelection()
        if let primary = primaryWorkflow, canFocusTerminalTab(for: primary) {
            focusTerminalTab(for: primary)
            return
        }
        if let fallback = WorkflowState.prioritizedForDisplay(activeWorkflows).first(where: { canFocusTerminalTab(for: $0) }) {
            focusTerminalTab(for: fallback)
        }
    }

    public func cycleTabViaShortcut(step: Int) {
        guard !activeWorkflows.isEmpty else { return }
        if !settingsStore.islandEnabled {
            settingsStore.islandEnabled = true
        }
        engine.ensureValidSelection()
        if let targetId = WorkflowState.adjacentTabWorkflowId(
            in: activeWorkflows,
            currentId: selectedWorkflowId ?? primaryWorkflow?.id,
            multiWindowPolicy: settingsStore.multiWindowPolicy,
            step: step
        ) {
            engine.select(workflowId: targetId)
        }
        // Keep the island pinned open across shortcut navigation even if the newly selected
        // tab is shorter than the previous one and moves the pointer below the bottom edge.
        cancelHoverTasks()
        isPinnedExpanded = true
        isExpanded = true
    }

    public func cycleWindowViaShortcut(step: Int) {
        guard !activeWorkflows.isEmpty else { return }
        if !settingsStore.islandEnabled {
            settingsStore.islandEnabled = true
        }
        engine.ensureValidSelection()
        if let targetId = WorkflowState.adjacentWindowWorkflowId(
            in: activeWorkflows,
            currentId: selectedWorkflowId ?? primaryWorkflow?.id,
            step: step
        ) {
            engine.select(workflowId: targetId)
        }
        cancelHoverTasks()
        isPinnedExpanded = true
        isExpanded = true
    }

    public func toggleExpanded() {
        guard primaryWorkflow != nil else { return }
        if !settingsStore.islandEnabled {
            settingsStore.islandEnabled = true
        }
        engine.ensureValidSelection()
        cancelHoverTasks()
        if isExpanded {
            collapse()
        } else {
            isPinnedExpanded = false
            isExpanded = true
        }
    }

    public func toggleExpandedViaShortcut() {
        guard primaryWorkflow != nil else { return }
        if !settingsStore.islandEnabled {
            settingsStore.islandEnabled = true
        }
        engine.ensureValidSelection()
        cancelHoverTasks()
        if isExpanded {
            collapse()
        } else {
            isPinnedExpanded = true
            isExpanded = true
        }
    }

    public func collapse() {
        cancelHoverTasks()
        isExpanded = false
        isPinnedExpanded = false
        suppressHoverExpandUntil = Date().addingTimeInterval(0.45)
        if settingsStore.autoFocusRunningWorkflow {
            engine.focusNextRunningIfCurrentTerminal()
        }
    }

    public func setHovered(_ hovering: Bool) {
        guard settingsStore.islandEnabled, primaryWorkflow != nil else {
            isHovered = false
            isExpanded = false
            isPinnedExpanded = false
            cancelHoverTasks()
            return
        }

        isHovered = hovering
        cancelHoverTasks()

        if hovering {
            if isExpanded && isPinnedExpanded {
                // Once the user moves the pointer into a shortcut-expanded island,
                // leaving the island can naturally auto-collapse it again.
                isPinnedExpanded = false
            }
            if let suppressUntil = suppressHoverExpandUntil, Date() < suppressUntil {
                return
            }
            guard settingsStore.hoverToExpand, !isExpanded else { return }
            let delayMs = max(0, settingsStore.hoverExpandDelayMs)
            hoverExpandTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(delayMs))
                guard !Task.isCancelled else { return }
                if let self, self.isHovered, self.settingsStore.islandEnabled, self.primaryWorkflow != nil {
                    self.engine.ensureValidSelection()
                    self.isPinnedExpanded = false
                    self.isExpanded = true
                }
            }
        } else {
            guard isExpanded, !isPinnedExpanded else { return }
            hoverCollapseTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(260))
                guard !Task.isCancelled else { return }
                if let self, !self.isHovered, !self.isPinnedExpanded {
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
