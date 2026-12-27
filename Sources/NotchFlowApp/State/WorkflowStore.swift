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
    let workReturn = WorkReturn()

    func returnToWork() {
        guard workReturn.name != nil else { return }
        collapse()
        workReturn.restore(automation: settingsStore.enableWindowAutomation)
    }

    var onDisplayPolicyChanged: (() -> Void)?
    private(set) var focusedRowID: String?
    var lastPending: UInt64?
    var groupByProject = false
    private(set) var sessionNumbers = SessionNumbers()
    var privacy: IslandPrivacy { settingsStore.attention.privacy }
    private struct Projection {
        let revision: UInt64
        let grouped: Bool
        let language: AppLanguage
        let privacy: IslandPrivacy
        let overview: WorkOverview
    }
    @ObservationIgnored private var cachedProjection: Projection?

    var overview: WorkOverview {
        // Read the keys on cache hits as well, so Observation always tracks them.
        let revision = attention.displayRevision, language = settingsStore.language
        let grouped = groupByProject, mode = privacy
        if let cached = cachedProjection, cached.revision == revision, cached.grouped == grouped,
           cached.language == language, cached.privacy == mode { return cached.overview }
        let value = WorkOverview(active: activeWorkflows, queue: attention.queue, byProject: grouped,
                                 language: language, privacy: mode)
        cachedProjection = Projection(revision: revision, grouped: grouped, language: language,
                                      privacy: mode, overview: value)
        return value
    }
    var compactRows: [WorkOverview.Row] {
        var rows = overview.compact
        if engine.hasManualSelection, let selected = engine.presentationWorkflow?.id,
           let index = rows.firstIndex(where: { $0.id == selected }), index > 0 {
            rows.insert(rows.remove(at: index), at: 0)
        }
        return rows
    }
    var liveRecap: [AttentionEvent] {
        let ids = Set(attention.queue.allEvents.map(\.id))
        return recap.filter { ids.contains($0.id) }
    }
    func identity(_ item: WorkflowState) -> String {
        let name = sessionNumbers.name(item.id) ?? item.glanceIdentity(privacy, language: settingsStore.language)
        guard let number = sessionNumbers.number(item.id) else { return name }
        return name.isEmpty ? "#\(number)" : "\(name) · \(number)"
    }
    var jumpFailedID: String?
    public private(set) var isExpanded = false {
        didSet {
            guard oldValue != isExpanded else { return }
            if isExpanded {
                focusedRowID = alertTarget?.workflowID ?? (engine.hasManualSelection ? compactRows.first?.id : nil)
            } else {
                focusedRowID = nil
                jumpFailedID = nil
            }
            updateAttention()
        }
    }
    public private(set) var isHovered = false {
        didSet { if isHovered != oldValue { refreshDismissals() } }
    }
    public private(set) var isPinnedExpanded = false
    public private(set) var socketStatus: String = "未启动"
    public private(set) var lastError: String?

    @ObservationIgnored private let dismissals = CompletionSchedule()
    @ObservationIgnored var onTrackingChanged: (() -> Void)?
    @ObservationIgnored var manualSync: (() async -> String)?
    private(set) var syncInProgress = false
    private(set) var syncFeedback: String?
    @ObservationIgnored private var feedbackTask: Task<Void, Never>?
    private var hoverExpandTask: Task<Void, Never>?
    private var hoverCollapseTask: Task<Void, Never>?
    private var suppressHoverExpandUntil: Date?
    /// Terminal workflow IDs the user manually closed via the tab's `×` button, so background sync
    /// does not immediately re-add them until a new live IPC event starts on that session.
    private var manuallyDismissedTerminalIds: Set<String> = []

    public init(settingsStore: SettingsStore = SettingsStore()) {
        self.settingsStore = settingsStore
        self.engine = WorkflowEngine(maxHistoryCount: settingsStore.maxHistoryCount)
        settingsStore.onTerminalSyncSettingsChanged = { [weak self] in self?.trackingChanged() }
        settingsStore.onRetentionChanged = { [weak self] in self?.refreshDismissals() }
        attention.onVisibilityChanged = { [weak self] in self?.refreshDismissals() }
        attention.onProgressDeadline = { [weak self] in self?.updateAttention() }
        attention.onSuspend = { [weak self] in
            self?.workReturn.disarm()
            guard let self, self.isExpanded || self.isHovered else { return }
            self.isHovered = false
            self.collapse()
        }
        settingsStore.onAttentionChanged = { [weak self] in
            self?.updateAttention()
            self?.onDisplayPolicyChanged?()
        }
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
    var reminders: [AttentionEvent] { attention.reminders }
    var recap: [AttentionEvent] { attention.queue.recap }
    var alertTarget: AttentionEvent? { peek.first ?? recap.first ?? reminders.first }

    func openRecapEvent(_ event: AttentionEvent) {
        guard recap.contains(where: { $0.id == event.id }) else { return }
        attention.closeRecap()
        visit(event)
    }

    func workflow(_ id: String) -> WorkflowState? {
        activeWorkflows.first { $0.id == id }
    }

    public var primaryWorkflow: WorkflowState? {
        if isExpanded {
            if let focusedRowID, let item = workflow(focusedRowID) { return item }
            if let first = overview.first { return first.item }
        } else if let event = alertTarget, let item = workflow(event.workflowID) {
            return item
        }
        return compactRows.first?.item ?? engine.presentationWorkflow
    }

    private struct ObservationTask {
        let host: HostAppKind
        let start: Date
        let task: Task<Void, Never>
    }
    @ObservationIgnored private var desktopProbes: [String: ObservationTask] = [:]

    private func syncDesktopProbes() {
        let tracking = settingsStore.terminalTrackingEnabled
        for (id, observer) in desktopProbes {
            guard tracking, let item = workflow(id), !item.status.isTerminal,
                  item.brand == .antigravity, item.isNativeHook == true,
                  item.hostApp == observer.host, item.startedAt == observer.start else {
                desktopProbes.removeValue(forKey: id)?.task.cancel()
                continue
            }
        }
        guard tracking else { return }
        for item in activeWorkflows where item.brand == .antigravity && desktopProbes[item.id] == nil {
            guard let probe = AntigravityDesktopProbe(item) else { continue }
            let task = Task.detached(priority: .utility) { [weak self] in
                var reader = probe
                while !Task.isCancelled, self != nil {
                    if let change = reader.change() {
                        await self?.applyDesktopStep(change, probe: reader)
                    }
                    do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
                }
            }
            desktopProbes[item.id] = ObservationTask(host: probe.host, start: item.startedAt, task: task)
        }
    }

    private func applyDesktopStep(_ request: IPCRequest, probe: AntigravityDesktopProbe) {
        guard !Task.isCancelled, settingsStore.terminalTrackingEnabled, let current = workflow(probe.workflowID),
              current.hostApp == probe.host, !current.status.isTerminal else { return }
        // A native question owns its own lifecycle. SQLite may only resolve a wait it created.
        if case .activity(_, let entry, _, _, let status, _) = request {
            if status == .waitingForInput {
                guard current.status == .running else { return }
            } else {
                guard current.status == .waitingForInput,
                      current.activityLog.contains(where: { $0.id == entry && $0.status == .waitingForInput }) else { return }
            }
            _ = handle(request)
        }
    }

    func updateAttention() {
        let mode = privacy, language = settingsStore.language
        if !sessionNumbers.matches(activeWorkflows, privacy: mode, language: language) {
            sessionNumbers.update(activeWorkflows, privacy: mode, language: language)
        }
        syncDesktopProbes()
        attention.update(activeWorkflows, settings: settingsStore.settings, expanded: isExpanded)
        workReturn.checkResume(in: self)
        if let jumpFailedID, workflow(jumpFailedID) == nil { self.jumpFailedID = nil }
        if let focusedRowID, workflow(focusedRowID) == nil { self.focusedRowID = nil }
    }

    private func openOverview(pinned: Bool) {
        guard !activeWorkflows.isEmpty, attention.allowInteraction() else { return }
        cancelHoverTasks()
        if !recap.isEmpty { attention.closeRecap() }
        isPinnedExpanded = pinned
        isExpanded = true
    }

    func openQueue() {
        openOverview(pinned: true)
        guard isExpanded else { return }
        focusedRowID = nil
    }

    func focusRow(_ id: String) {
        guard workflow(id) != nil else { return }
        openOverview(pinned: true)
        guard isExpanded else { return }
        select(workflowId: id)
    }

    func nextPending() {
        guard let event = attention.queue.next(after: lastPending) else { return }
        visit(event)
    }

    func visit(_ event: AttentionEvent) {
        guard attention.allowInteraction(), attention.queue.allEvents.contains(where: { $0.id == event.id }),
              let item = workflow(event.workflowID) else { return }
        if !event.isResult { lastPending = event.id }
        attention.viewed(event.id)
        if canFocusTerminalTab(for: item) {
            focusTerminalTab(for: item)
        } else {
            focusRow(item.id)
            jumpFailedID = item.id
        }
    }

    func dismissPeek() {
        attention.hidePreview()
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
        let state = presentationState
        if state == .peek && attention.queue.prominentPeek { return metrics.prominentSize }
        if state == .recap {
            return metrics.recapSize(count: liveRecap.count)
        }
        if state == .compact {
            let rows = compactRows
            let wide = rows.count > 1 || rows.first?.group != .running
            let wing: CGFloat = wide ? 94 : metrics.compactWingWidth(isActivityMode: rows.first?.item.isActivityMode == true)
            let width = metrics.notchWidth + 2 * (metrics.compactEarRadius + wing)
            return CGSize(width: min(metrics.screenFrame.width - 80, width), height: metrics.compactHeight)
        }
        let height: CGFloat? = isExpanded ? metrics.topClearance + NotchMetrics.pendingHeaderHeight
            + overview.viewport(metrics) + NotchMetrics.pendingBottomInset : nil
        return metrics.islandSize(for: state, workflow: primaryWorkflow,
                                  workflows: activeWorkflows, measuredHeight: height)
    }

    public var presentationState: IslandPresentationState {
        guard !attention.suspended else { return .idle }
        if !recap.isEmpty { return .recap }
        guard !activeWorkflows.isEmpty else { return .idle }
        if isExpanded { return .expanded }
        if !peek.isEmpty { return .peek }
        if !reminders.isEmpty { return .reminder }
        return settingsStore.islandEnabled && !compactRows.isEmpty ? .compact : .idle
    }

    public func setSocketStatus(_ status: String, error: String? = nil) {
        self.socketStatus = status
        self.lastError = error
    }

    private func missingWorkflow(_ id: String) -> IPCResponse {
        // A deliberate dismissal must not trigger the bridge's offline recovery.
        if !settingsStore.terminalTrackingEnabled { return .failure("Tracking disabled") }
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
            desktopProbes.removeValue(forKey: definition.id)?.task.cancel()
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

        case .finish(let id, let message), .fail(let id, let message), .cancel(let id, let message):
            let status: WorkflowStatus
            switch request {
            case .finish: status = .succeeded
            case .fail: status = .failed
            default: status = .cancelled
            }
            guard engine.complete(workflowId: id, status: status, message: message, now: now,
                                  autoFocusNextRunning: settingsStore.autoFocusRunningWorkflow && !isExpanded) != nil
            else { return missingWorkflow(id) }
            return .success(activeCount: engine.activeWorkflows.count)

        case .dismiss(let workflowId):
            dismiss(workflowId: workflowId)
            return .success(activeCount: engine.activeWorkflows.count)
        }
    }

    public func select(workflowId: String) {
        guard workflow(workflowId) != nil else { return }
        engine.select(workflowId: workflowId)
        focusedRowID = workflowId
        jumpFailedID = nil
        if let event = attention.queue.allEvents.first(where: { $0.workflowID == workflowId && !$0.seen }) {
            attention.viewed(event.id)
        }
    }

    public func dismiss(workflowId: String) {
        defer { updateAttention() }
        if activeWorkflows.contains(where: { $0.id == workflowId && $0.isTerminalManaged }) {
            manuallyDismissedTerminalIds.insert(workflowId)
        }
        _ = engine.dismiss(workflowId: workflowId)
        resetIfEmpty()
    }

    func hostExited(_ host: HostAppKind) {
        for workflow in activeWorkflows where workflow.hostApp == host && workflow.terminalApp == nil && !workflow.status.isTerminal {
            dismiss(workflowId: workflow.id)
        }
    }

    public func dismissCompleted() {
        defer { updateAttention() }
        for workflow in engine.activeWorkflows where workflow.status.isTerminal {
            if workflow.isTerminalManaged {
                manuallyDismissedTerminalIds.insert(workflow.id)
            }
        }
        engine.dismissCompleted()
        resetIfEmpty()
    }

    public func clearAll() {
        defer { updateAttention() }
        for wf in engine.activeWorkflows where wf.isTerminalManaged {
            manuallyDismissedTerminalIds.insert(wf.id)
        }
        engine.clearAll()
        attention.closeRecap()
        isExpanded = false
        isPinnedExpanded = false
        isHovered = false
        cancelHoverTasks()
    }

    private func trackingChanged() {
        let disabled = !settingsStore.terminalTrackingEnabled
        let removed = activeWorkflows.filter { item in
            guard item.mode == .activity else { return false }
            if disabled { return true }
            if let host = item.hostApp, !settingsStore.isHostAppEnabled(host) { return true }
            if let app = item.terminalApp, !settingsStore.isTerminalEnabled(app) { return true }
            if let brand = item.brand {
                if !settingsStore.isBrandEnabled(brand) { return true }
                if settingsStore.terminalSyncMode == .agentsOnly && !brand.isAIAgent { return true }
                if !brand.isAIAgent, settingsStore.settings.isCommandIgnored(item.currentDetail ?? item.currentAction ?? item.title) {
                    return true
                }
            }
            return false
        }
        if !removed.isEmpty {
            workReturn.disarm()
            for item in removed { engine.dismiss(workflowId: item.id) }
            resetIfEmpty()
        }
        updateAttention()
        onTrackingChanged?()
    }

    private func resetIfEmpty() {
        guard engine.activeWorkflows.isEmpty else { return }
        isExpanded = false
        isPinnedExpanded = false
        isHovered = false
        cancelHoverTasks()
    }

    @discardableResult
    func syncNow() async -> String {
        let zh = settingsStore.language == .zhHans
        guard !syncInProgress else { return zh ? "正在同步…" : "Syncing…" }
        syncInProgress = true
        defer { syncInProgress = false }
        let result: String
        if lastError != nil {
            result = zh ? "同步服务不可用，请先重试连接" : "Sync unavailable. Retry connection first."
        } else if !settingsStore.terminalTrackingEnabled {
            result = zh ? "实时同步已关闭" : "Live sync is off"
        } else if let manualSync {
            result = await manualSync()
        } else {
            result = zh ? "同步服务不可用" : "Sync service unavailable"
        }
        syncFeedback = result
        feedbackTask?.cancel()
        feedbackTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            self?.syncFeedback = nil
        }
        return result
    }

    @discardableResult
    public func reconcileITermTabs(
        _ tabs: [DiscoveredTerminalTab], unavailableHosts: Set<HostAppKind> = [], manual: Bool = false,
        snapshotStartedAt: Date? = nil
    ) -> (added: Int, removed: Int) {
        guard settingsStore.terminalTrackingEnabled else { return (0, 0) }
        defer { updateAttention() }
        if manual { manuallyDismissedTerminalIds.removeAll() }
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
            snapshotStartedAt: snapshotStartedAt,
            now: Date()
        )
        resetIfEmpty()
        return result
    }

    public func toggleExpanded() {
        if isExpanded {
            collapse()
        } else {
            openOverview(pinned: false)
        }
    }

    public func toggleExpandedViaShortcut() {
        if isExpanded {
            collapse()
        } else {
            openOverview(pinned: true)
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
        if !recap.isEmpty {
            attention.hold(hovering)
            return
        }
        guard presentationState != .idle, primaryWorkflow != nil else {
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
                if let self, self.isHovered, self.presentationState != .idle, self.primaryWorkflow != nil {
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

    private func refreshDismissals() {
        dismissals.update(items: activeWorkflows, settings: settingsStore.settings,
                          held: isHovered && isExpanded, protected: peek + recap) { [weak self] ids in
            guard let self else { return }
            for id in ids where self.workflow(id)?.status.isTerminal == true { self.dismiss(workflowId: id) }
        }
    }
}
