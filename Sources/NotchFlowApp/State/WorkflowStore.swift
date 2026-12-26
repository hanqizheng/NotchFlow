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
    private var lastPending: UInt64?
    var groupByProject = false
    private(set) var sessionNumbers = SessionNumbers()
    var privacy: IslandPrivacy { settingsStore.attention.privacy }
    var overview: WorkOverview {
        WorkOverview(active: activeWorkflows, queue: attention.queue, byProject: groupByProject,
                     language: settingsStore.language, privacy: privacy)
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
        let name = item.glanceIdentity(privacy)
        guard let number = sessionNumbers.number(item.id) else { return name }
        return name.isEmpty ? "#\(number)" : "\(name) · \(number)"
    }
    private(set) var jumpFailedID: String?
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
    public private(set) var isHovered = false
    public private(set) var isPinnedExpanded = false
    public private(set) var socketStatus: String = "未启动"
    public private(set) var lastError: String?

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

    @ObservationIgnored private var desktopProbes: [String: Task<Void, Never>] = [:]

    private func syncDesktopProbes() {
        let active = activeWorkflows.compactMap { AntigravityDesktopProbe($0) }
        for id in desktopProbes.keys where !active.contains(where: { $0.workflowID == id }) {
            desktopProbes.removeValue(forKey: id)?.cancel()
        }
        for probe in active where desktopProbes[probe.workflowID] == nil {
            desktopProbes[probe.workflowID] = Task.detached(priority: .utility) { [weak self] in
                var reader = probe
                while !Task.isCancelled, self != nil {
                    if let change = reader.change() {
                        await self?.applyDesktopStep(change, probe: reader)
                    }
                    do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
                }
            }
        }
    }

    private func applyDesktopStep(_ request: IPCRequest, probe: AntigravityDesktopProbe) {
        guard !Task.isCancelled, let current = workflow(probe.workflowID),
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
        sessionNumbers.update(activeWorkflows, privacy: privacy)
        syncDesktopProbes()
        attention.update(activeWorkflows, settings: settingsStore.settings, expanded: isExpanded)
        workReturn.checkResume(in: self)
        if let jumpFailedID, workflow(jumpFailedID) == nil { self.jumpFailedID = nil }
        if let focusedRowID, workflow(focusedRowID) == nil { self.focusedRowID = nil }
    }

    func openQueue() {
        guard !activeWorkflows.isEmpty else { return }
        cancelHoverTasks()
        isExpanded = true
        isPinnedExpanded = true
        focusedRowID = nil
    }

    func focusRow(_ id: String) {
        guard workflow(id) != nil else { return }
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
        if presentationState == .peek && attention.queue.prominentPeek { return metrics.prominentSize }
        if presentationState == .recap {
            return metrics.recapSize(count: liveRecap.count)
        }
        if presentationState == .compact {
            let rows = compactRows
            let wide = rows.count > 1 || rows.first?.group != .running
            let wing: CGFloat = wide ? 94 : metrics.compactWingWidth(isActivityMode: rows.first?.item.isActivityMode == true)
            let width = metrics.notchWidth + 2 * (metrics.compactEarRadius + wing)
            return CGSize(width: min(metrics.screenFrame.width - 80, width), height: metrics.compactHeight)
        }
        let height: CGFloat? = isExpanded ? metrics.topClearance + NotchMetrics.pendingHeaderHeight
            + overview.viewport(metrics) + NotchMetrics.pendingBottomInset : nil
        return metrics.islandSize(for: presentationState, workflow: primaryWorkflow,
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
            desktopProbes.removeValue(forKey: definition.id)?.cancel()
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
        focusedRowID = workflowId
        jumpFailedID = nil
        if let event = attention.queue.allEvents.first(where: { $0.workflowID == workflowId && !$0.seen }) {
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

    func hostExited(_ host: HostAppKind) {
        for workflow in activeWorkflows where workflow.hostApp == host && workflow.terminalApp == nil && !workflow.status.isTerminal {
            dismiss(workflowId: workflow.id)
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
        attention.closeRecap()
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
        workReturn.disarm()
        let origin = workReturn.capture()
        let request = pending.first { $0.workflowID == workflow.id }
        if canFocusTab(workflow), let app = workflow.terminalApp, let tty = workflow.terminalTTY {
            if isExpanded {
                collapse()
            }
            Task { [weak self] in
                let sameApp = TerminalAppKind.from(bundleIdentifier: origin?.app.bundleIdentifier) == app
                let (success, previous) = await Task.detached(priority: .userInitiated) {
                    let previous = sameApp ? TerminalWindowInspector.inspectWindows(for: [app]).values.first {
                        $0.isFocusedWindow && $0.isActiveTab
                    } : nil
                    return (TerminalWindowInspector.focusTab(app: app, tty: tty), previous)
                }.value
                if success {
                    var target = origin
                    target?.tab = previous
                    self?.workReturn.arrived(from: target, at: app.bundleIdentifiers)
                    if let self, self.settingsStore.attention.autoReturn, let request,
                       self.pending.contains(where: { $0.id == request.id }) {
                        self.workReturn.arm(.init(workflowID: workflow.id, request: request.id,
                                                   turn: workflow.startedAt, app: app, tty: tty))
                    }
                    return
                }
                guard let self, !self.isExpanded,
                      self.workflow(workflow.id)?.terminalTTY == tty else { return }
                self.focusRow(workflow.id)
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
                if success {
                    self?.workReturn.arrived(from: origin, at: hostApp.bundleIdentifiers)
                    return
                }
                guard let self, !self.isExpanded,
                      self.workflow(workflow.id)?.hostApp == hostApp else { return }
                self.focusRow(workflow.id)
                self.jumpFailedID = workflow.id
            }
        }
    }

    func destinationLabel(for workflow: WorkflowState) -> String {
        let zh = settingsStore.language == .zhHans
        guard canFocusTerminalTab(for: workflow) else { return zh ? "定位任务" : "Locate task" }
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
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first(where: {
                guard hostApp == .cursor || hostApp == .grokBuild else { return true }
                return HostAppKind.fromApplicationPath($0.bundleURL?.path) == hostApp
            }) {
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
        if !recap.isEmpty {
            if let event = liveRecap.first {
                openRecapEvent(event)
            }
        } else if let event = (isExpanded
            ? attention.queue.allEvents.first(where: { $0.workflowID == primaryWorkflow?.id })
            : alertTarget) {
            visit(event)
        } else if let jumpTarget {
            focusTerminalTab(for: jumpTarget)
        } else if let primary = primaryWorkflow {
            focusRow(primary.id)
            jumpFailedID = primary.id
        }
    }

    public func cycleTabViaShortcut(step: Int) {
        guard !activeWorkflows.isEmpty else { return }
        if let targetId = WorkflowState.adjacentTabWorkflowId(
            in: activeWorkflows,
            currentId: primaryWorkflow?.id,
            multiWindowPolicy: settingsStore.multiWindowPolicy,
            step: step
        ) {
            focusRow(targetId)
        } else {
            openQueue()
        }
    }

    public func cycleWindowViaShortcut(step: Int) {
        guard !activeWorkflows.isEmpty else { return }
        if let targetId = WorkflowState.adjacentWindowWorkflowId(
            in: activeWorkflows,
            currentId: primaryWorkflow?.id,
            step: step
        ) {
            focusRow(targetId)
        } else {
            openQueue()
        }
    }

    public func toggleExpanded() {
        guard primaryWorkflow != nil else { return }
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
            while (self.isHovered && self.isExpanded) ||
                    self.peek.contains(where: { $0.workflowID == workflowId }) ||
                    self.recap.contains(where: { $0.workflowID == workflowId }) {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
            guard self.workflow(workflowId)?.status.isTerminal == true else { return }
            self.dismiss(workflowId: workflowId)
        }
    }
}
