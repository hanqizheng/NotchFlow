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
    private var demoTask: Task<Void, Never>?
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

    public func runBuiltInDemo() {
        demoTask?.cancel()
        demoTask = Task { [weak self] in
            guard let self else { return }
            let deployId = "demo-deploy-\(Int.random(in: 100...999))"
            let mlId = "demo-eval-\(Int.random(in: 100...999))"

            _ = self.handle(.start(workflow: WorkflowDefinition(
                id: deployId,
                title: "发布生产环境",
                subtitle: "main @ 8f3a21c",
                icon: "shippingbox.fill",
                accentColor: "#00D2FF",
                autoDismissSeconds: nil,
                steps: [
                    WorkflowStepDefinition(id: "build", title: "编译 Release 产物", detail: "Swift 6 arm64", weight: 1.0),
                    WorkflowStepDefinition(id: "test", title: "运行核心测试", detail: "等待编译完成", weight: 1.8),
                    WorkflowStepDefinition(id: "upload", title: "推送容器镜像", detail: "ghcr.io/release", weight: 1.5),
                    WorkflowStepDefinition(id: "rollout", title: "灰度滚动上线", detail: "ap-east-1 集群", weight: 1.2)
                ]
            )))

            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            _ = self.handle(.step(workflowId: deployId, stepId: "build", status: .running, progress: 0.35, detail: "正在编译 NotchFlowCore...", title: nil))

            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            _ = self.handle(.step(workflowId: deployId, stepId: "build", status: .running, progress: 0.85, detail: "链接二进制与签名", title: nil))

            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            _ = self.handle(.step(workflowId: deployId, stepId: "build", status: .succeeded, progress: 1.0, detail: "产物 14.2 MB", title: nil))
            _ = self.handle(.step(workflowId: deployId, stepId: "test", status: .running, progress: 0.25, detail: "已通过 18 / 64 个用例", title: nil))

            _ = self.handle(.start(workflow: WorkflowDefinition(
                id: mlId,
                title: "向量索引同步",
                subtitle: "knowledge-base-v3",
                icon: "sparkles",
                accentColor: "#7D7AFF",
                autoDismissSeconds: nil,
                steps: [
                    WorkflowStepDefinition(id: "scan", title: "扫描增量文档", detail: "1,280 篇变更", weight: 1.0, status: .running, progress: 0.5),
                    WorkflowStepDefinition(id: "embed", title: "生成 Embedding", detail: "batch 0 / 16", weight: 2.0),
                    WorkflowStepDefinition(id: "index", title: "原子切换索引", detail: "HNSW M=32", weight: 1.0)
                ]
            )))
            self.select(workflowId: deployId)

            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            _ = self.handle(.step(workflowId: deployId, stepId: "test", status: .running, progress: 0.78, detail: "已通过 50 / 64 个用例", title: nil))
            _ = self.handle(.step(workflowId: mlId, stepId: "scan", status: .succeeded, progress: 1.0, detail: "扫描完成", title: nil))
            _ = self.handle(.step(workflowId: mlId, stepId: "embed", status: .running, progress: 0.45, detail: "batch 7 / 16", title: nil))

            try? await Task.sleep(for: .milliseconds(950))
            guard !Task.isCancelled else { return }
            _ = self.handle(.step(workflowId: deployId, stepId: "test", status: .succeeded, progress: 1.0, detail: "64/64 全部通过", title: nil))
            _ = self.handle(.step(workflowId: deployId, stepId: "upload", status: .running, progress: 0.40, detail: "正在上传分片 40%", title: nil))
            _ = self.handle(.step(workflowId: mlId, stepId: "embed", status: .running, progress: 0.90, detail: "batch 14 / 16", title: nil))

            try? await Task.sleep(for: .milliseconds(950))
            guard !Task.isCancelled else { return }
            _ = self.handle(.step(workflowId: deployId, stepId: "upload", status: .succeeded, progress: 1.0, detail: "sha256:9c2f...a1", title: nil))
            _ = self.handle(.step(workflowId: deployId, stepId: "rollout", status: .running, progress: 0.55, detail: "健康检查 6/10 Pod 就绪", title: nil))
            _ = self.handle(.step(workflowId: mlId, stepId: "embed", status: .succeeded, progress: 1.0, detail: "16/16 batch 完成", title: nil))
            _ = self.handle(.step(workflowId: mlId, stepId: "index", status: .running, progress: 0.60, detail: "预热查询缓存", title: nil))

            try? await Task.sleep(for: .milliseconds(1000))
            guard !Task.isCancelled else { return }
            _ = self.handle(.finish(workflowId: deployId, message: "生产环境上线成功"))

            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            _ = self.handle(.finish(workflowId: mlId, message: "索引已切换至最新版本"))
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
