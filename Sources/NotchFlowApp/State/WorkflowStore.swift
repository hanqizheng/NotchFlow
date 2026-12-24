import AppKit
import Foundation
import NotchFlowCore
import Observation

@MainActor
@Observable
public final class WorkflowStore {
    public let settingsStore: SettingsStore
    public private(set) var engine = WorkflowEngine(maxHistoryCount: 10)
    let attention = AttentionController()
    private var detailID: String?
    private var lastPending: UInt64?
    private(set) var showingQueue = false
    private(set) var jumpFailedID: String?
    public private(set) var isExpanded = false {
        didSet {
            guard oldValue != isExpanded else { return }
            if isExpanded {
                if let preview = peek.first {
                    detailID = preview.workflowID
                    showingQueue = !preview.failed
                } else {
                    detailID = engine.presentationWorkflow?.id
                    showingQueue = pending.count > 1 || engine.presentationWorkflow?.status == .waitingForInput
                }
            } else {
                detailID = nil
                showingQueue = false
                jumpFailedID = nil
            }
            updateAttention()
        }
    }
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
        settingsStore.onAttentionChanged = { [weak self] in self?.updateAttention() }
        settingsStore.onIslandVisibilityChanged = { [weak self] enabled in
            if !enabled { self?.collapse() }
            self?.updateAttention()
        }
        settingsStore.onHistoryLimitChanged = { [weak self] limit in
            self?.engine.setHistoryLimit(limit)
        }
    }

    public var activeWorkflows: [WorkflowState] {
        engine.activeWorkflows
    }

    public var recentHistory: [WorkflowState] {
        engine.recentHistory
    }

    var pending: [AttentionEvent] { attention.queue.pending }
    var peek: [AttentionEvent] { attention.queue.peek }

    func workflow(_ id: String) -> WorkflowState? {
        activeWorkflows.first { $0.id == id }
    }

    public var primaryWorkflow: WorkflowState? {
        if isExpanded {
            if showingQueue, let event = pending.first { return workflow(event.workflowID) }
            if let detailID, let item = workflow(detailID) { return item }
        } else if let event = peek.first {
            return workflow(event.workflowID)
        }
        return engine.presentationWorkflow
    }

    func updateAttention() {
        attention.update(activeWorkflows, settings: settingsStore.settings, expanded: isExpanded)
        if showingQueue && pending.isEmpty { showingQueue = false }
        if let jumpFailedID, workflow(jumpFailedID) == nil { self.jumpFailedID = nil }
        if let detailID, workflow(detailID) == nil { self.detailID = engine.presentationWorkflow?.id }
    }

    func openQueue() {
        guard !pending.isEmpty else { return }
        if !settingsStore.islandEnabled { settingsStore.islandEnabled = true }
        cancelHoverTasks()
        isExpanded = true
        isPinnedExpanded = true
        showingQueue = true
    }

    func showDetail(_ id: String) {
        guard workflow(id) != nil else { return }
        if !settingsStore.islandEnabled { settingsStore.islandEnabled = true }
        cancelHoverTasks()
        isExpanded = true
        isPinnedExpanded = true
        select(workflowId: id)
    }

    func nextPending() {
        guard let event = attention.queue.next(after: lastPending) else { return }
        visit(event)
    }

    func visit(_ event: AttentionEvent) {
        guard attention.queue.allEvents.contains(where: { $0.id == event.id }),
              let item = workflow(event.workflowID) else { return }
        if !event.failed { lastPending = event.id }
        attention.viewed(event.id)
        if canFocusTerminalTab(for: item) {
            focusTerminalTab(for: item)
        } else {
            showDetail(item.id)
            jumpFailedID = item.id
        }
    }

    func dismissPeek() {
        for event in peek { attention.viewed(event.id) }
    }

    public var selectedWorkflowId: String? {
        primaryWorkflow?.id
    }

    public var runningCount: Int {
        engine.runningCount
    }

    public var attentionCount: Int {
        engine.attentionCount
    }

    func islandSize(in metrics: NotchMetrics) -> CGSize {
        let height = showingQueue ? metrics.pendingHeight(count: pending.count) : measuredExpandedHeight
        return metrics.islandSize(for: presentationState, workflow: primaryWorkflow,
                                  workflows: activeWorkflows, measuredHeight: height)
    }

    public var presentationState: IslandPresentationState {
        guard settingsStore.islandEnabled, !attention.suspended, !activeWorkflows.isEmpty else { return .idle }
        if isExpanded { return .expanded }
        return peek.isEmpty ? .compact : .peek
    }

    public func setSocketStatus(_ status: String, error: String? = nil) {
        self.socketStatus = status
        self.lastError = error
    }

    private func missingWorkflow(_ id: String) -> IPCResponse {
        // A deliberate dismissal must not trigger the bridge's offline recovery.
        if manuallyDismissedTerminalIds.contains(id) { return .failure("Workflow dismissed") }
        return .unknownWorkflow(id)
    }

    public func handle(_ request: IPCRequest) -> IPCResponse {
        let now = Date()
        defer {
            switch request {
            case .ping, .dismiss: break
            default: updateAttention()
            }
        }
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
                return missingWorkflow(workflowId)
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
                return missingWorkflow(workflowId)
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
                return missingWorkflow(workflowId)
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
                return missingWorkflow(workflowId)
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
                return missingWorkflow(workflowId)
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
                return missingWorkflow(workflowId)
            }
            scheduleAutoDismissIfConfigured(for: updated)
            return .success(activeCount: engine.activeWorkflows.count)

        case .dismiss(let workflowId):
            dismiss(workflowId: workflowId)
            return .success(activeCount: engine.activeWorkflows.count)
        }
    }

    public func select(workflowId: String) {
        guard workflow(workflowId) != nil else { return }
        engine.select(workflowId: workflowId)
        detailID = workflowId
        jumpFailedID = nil
        showingQueue = false
        if let event = pending.first(where: { $0.workflowID == workflowId && !$0.seen }) {
            attention.viewed(event.id)
        }
    }

    public func dismiss(workflowId: String) {
        defer { updateAttention() }
        cancelDismissTimer(for: workflowId)
        if activeWorkflows.contains(where: { $0.id == workflowId && $0.isTerminalManaged }) {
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
        defer { updateAttention() }
        for workflow in engine.activeWorkflows where workflow.status.isTerminal {
            cancelDismissTimer(for: workflow.id)
            if workflow.isTerminalManaged {
                manuallyDismissedTerminalIds.insert(workflow.id)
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
        defer { updateAttention() }
        for wf in engine.activeWorkflows where wf.isTerminalManaged {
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
        guard let snapshot = TerminalSessionDiscovery.discoverSnapshot(
            enabledTerminals: enabledTerminals,
            enabledHostApps: enabledHostApps,
            windowMetadata: windowMeta
        ) else { return 0 }
        let result = reconcileITermTabs(snapshot.tabs, unavailableHosts: snapshot.unavailableHosts)
        return result.added
    }

    @discardableResult
    public func reconcileITermTabs(
        _ tabs: [DiscoveredTerminalTab], unavailableHosts: Set<HostAppKind> = []
    ) -> (added: Int, removed: Int) {
        guard settingsStore.terminalTrackingEnabled else { return (0, 0) }
        defer { updateAttention() }
        let liveIds = Set(tabs.map(\.workflowId))
        // Clean up dismissed memory for tabs that have actually been closed
        if unavailableHosts.isEmpty {
            manuallyDismissedTerminalIds.formIntersection(liveIds)
        }

        let policy = TerminalVisibilityPolicy(settings: settingsStore.settings)
        let result = engine.reconcileDiscoveredTabs(
            tabs,
            policy: policy,
            ignoredWorkflowIds: manuallyDismissedTerminalIds,
            authoritativeHosts: HostAppAdapterRegistry.authoritativeHosts.subtracting(unavailableHosts),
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
        guard let current = self.workflow(workflow.id), current.terminalTTY == workflow.terminalTTY,
              current.hostApp == workflow.hostApp else { return }
        if let event = pending.first(where: { $0.workflowID == workflow.id && !$0.seen }) {
            lastPending = event.id
            attention.viewed(event.id)
        }
        if canFocusTab(workflow), let app = workflow.terminalApp, let tty = workflow.terminalTTY {
            if isExpanded {
                collapse()
            }
            Task { [weak self] in
                let success = await Task.detached(priority: .userInitiated) {
                    TerminalWindowInspector.focusTab(app: app, tty: tty)
                }.value
                guard !success, let self, !self.isExpanded, self.settingsStore.islandEnabled,
                      self.workflow(workflow.id)?.terminalTTY == tty else { return }
                self.showDetail(workflow.id)
                self.jumpFailedID = workflow.id
            }
            return
        }

        if let hostApp = workflow.hostApp {
            if isExpanded {
                collapse()
            }
            Task { [weak self] in
                let success = await Self.activateHostApp(hostApp)
                guard !success, let self, !self.isExpanded, self.settingsStore.islandEnabled,
                      self.workflow(workflow.id)?.hostApp == hostApp else { return }
                self.showDetail(workflow.id)
                self.jumpFailedID = workflow.id
            }
        }
    }

    func destinationLabel(for workflow: WorkflowState) -> String {
        let zh = settingsStore.language == .zhHans
        guard canFocusTerminalTab(for: workflow) else { return zh ? "查看任务详情" : "Show task details" }
        if let host = workflow.hostApp, !canFocusTab(workflow) {
            return zh ? "打开 \(host.displayName)" : "Open \(host.displayName)"
        }
        return zh ? "前往终端标签页" : "Go to terminal tab"
    }

    func unavailableLabel(for workflow: WorkflowState) -> String {
        let zh = settingsStore.language == .zhHans
        if let app = workflow.terminalApp, app.supportsWindowAutomation {
            if !settingsStore.enableWindowAutomation {
                return zh ? "开启窗口自动化后可跳转到 \(app.displayName) 标签页。" :
                    "Enable Window Automation to jump to \(app.displayName) tabs."
            }
            return zh ? "无法定位标签页。请检查窗口自动化权限和终端会话。" :
                "Could not locate this tab. Check Window Automation permissions and the terminal session."
        }
        return zh ? "当前会话无法精确跳转，请在原窗口处理。" :
            "Direct navigation is unavailable. Respond in the original window."
    }

    public func canFocusTerminalTab(for workflow: WorkflowState?) -> Bool {
        guard let workflow else { return false }
        return canFocusTab(workflow) || workflow.hostApp != nil
    }

    private func canFocusTab(_ workflow: WorkflowState) -> Bool {
        settingsStore.enableWindowAutomation && workflow.terminalApp?.supportsWindowAutomation == true
            && workflow.terminalTTY?.isEmpty == false
    }

    private static func activateHostApp(_ hostApp: HostAppKind) async -> Bool {
        for bundleId in hostApp.bundleIdentifiers {
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first {
                return running.activate()
            }
        }
        for appPath in hostApp.appPaths where FileManager.default.fileExists(atPath: appPath) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            do {
                _ = try await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: appPath), configuration: config)
                return true
            } catch { continue }
        }
        return false
    }

    var jumpTarget: WorkflowState? {
        guard let primary = primaryWorkflow, canFocusTerminalTab(for: primary) else { return nil }
        return primary
    }

    public func focusPrimaryTerminalTab() {
        if let event = peek.first ?? (showingQueue ? pending.first : nil) {
            visit(event)
        } else if let jumpTarget {
            focusTerminalTab(for: jumpTarget)
        } else if let primary = primaryWorkflow {
            showDetail(primary.id)
            jumpFailedID = primary.id
        }
    }

    public func cycleTabViaShortcut(step: Int) {
        guard !activeWorkflows.isEmpty else { return }
        if !settingsStore.islandEnabled {
            settingsStore.islandEnabled = true
        }
        if let targetId = WorkflowState.adjacentTabWorkflowId(
            in: activeWorkflows,
            currentId: primaryWorkflow?.id,
            multiWindowPolicy: settingsStore.multiWindowPolicy,
            step: step
        ) {
            select(workflowId: targetId)
        }
        // Keep the island pinned open across shortcut navigation even if the newly selected
        // tab is shorter than the previous one and moves the pointer below the bottom edge.
        cancelHoverTasks()
        isPinnedExpanded = true
        isExpanded = true
        showingQueue = false
    }

    public func cycleWindowViaShortcut(step: Int) {
        guard !activeWorkflows.isEmpty else { return }
        if !settingsStore.islandEnabled {
            settingsStore.islandEnabled = true
        }
        if let targetId = WorkflowState.adjacentWindowWorkflowId(
            in: activeWorkflows,
            currentId: primaryWorkflow?.id,
            step: step
        ) {
            select(workflowId: targetId)
        }
        cancelHoverTasks()
        isPinnedExpanded = true
        isExpanded = true
        showingQueue = false
    }

    public func toggleExpanded() {
        guard primaryWorkflow != nil else { return }
        if !settingsStore.islandEnabled {
            settingsStore.islandEnabled = true
        }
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

        if !isExpanded && !peek.isEmpty {
            attention.hold(hovering)
            return
        }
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
            guard self.workflow(workflowId)?.status.isTerminal == true else { return }
            self.dismiss(workflowId: workflowId)
        }
    }
}
