import Foundation
import XCTest
@testable import NotchFlowCore

final class WorkflowEngineTests: XCTestCase {
    func testWeightedProgressAndStepLifecycle() {
        var engine = WorkflowEngine()
        let t0 = Date(timeIntervalSince1970: 1_000)

        let def = WorkflowDefinition(
            id: "wf-1",
            title: "Build & Ship",
            steps: [
                WorkflowStepDefinition(id: "s1", title: "Compile", weight: 1.0),
                WorkflowStepDefinition(id: "s2", title: "Test", weight: 3.0)
            ]
        )

        let started = engine.start(def, now: t0)
        XCTAssertEqual(started.overallProgress, 0.0, accuracy: 0.0001)
        XCTAssertEqual(started.currentStepIndexDisplay, "0/2")

        let afterS1 = engine.updateStep(
            workflowId: "wf-1",
            stepId: "s1",
            status: .succeeded,
            progress: 1.0,
            detail: "ok",
            now: t0.addingTimeInterval(5)
        )
        XCTAssertEqual(afterS1?.overallProgress ?? -1, 0.25, accuracy: 0.0001)

        let midS2 = engine.updateStep(
            workflowId: "wf-1",
            stepId: "s2",
            status: .running,
            progress: 0.5,
            detail: "halfway",
            now: t0.addingTimeInterval(12)
        )
        // (1.0 * 1.0 + 3.0 * 0.5) / 4.0 = 2.5 / 4.0 = 0.625
        XCTAssertEqual(midS2?.overallProgress ?? -1, 0.625, accuracy: 0.0001)
        XCTAssertEqual(midS2?.currentStepIndexDisplay, "2/2")

        let finished = engine.complete(
            workflowId: "wf-1",
            status: .succeeded,
            message: "done",
            now: t0.addingTimeInterval(20)
        )
        XCTAssertEqual(finished?.overallProgress ?? -1, 1.0, accuracy: 0.0001)
        XCTAssertEqual(finished?.elapsedDuration(at: t0.addingTimeInterval(30)) ?? -1, 20.0, accuracy: 0.0001)
    }

    func testDynamicUpsertStepsAndMultiWorkflowSelection() {
        var engine = WorkflowEngine(maxHistoryCount: 2)
        _ = engine.start(WorkflowDefinition(
            id: "a",
            title: "Alpha",
            steps: [WorkflowStepDefinition(id: "a1", title: "Step A1")]
        ))
        _ = engine.start(WorkflowDefinition(
            id: "b",
            title: "Beta",
            steps: [WorkflowStepDefinition(id: "b1", title: "Step B1")]
        ))

        XCTAssertEqual(engine.primaryWorkflow?.id, "b")
        engine.select(workflowId: "a")
        XCTAssertEqual(engine.primaryWorkflow?.id, "a")

        let upserted = engine.upsertSteps(
            workflowId: "a",
            steps: [
                WorkflowStepDefinition(id: "a1", title: "Step A1 Updated", status: .succeeded),
                WorkflowStepDefinition(id: "a2", title: "Step A2 Dynamic", status: .running, progress: 0.5)
            ]
        )
        XCTAssertEqual(upserted?.steps.count, 2)
        XCTAssertEqual(upserted?.steps[0].title, "Step A1 Updated")
        XCTAssertEqual(upserted?.overallProgress ?? -1, 0.75, accuracy: 0.0001)

        _ = engine.dismiss(workflowId: "a")
        XCTAssertEqual(engine.primaryWorkflow?.id, "b")
        XCTAssertEqual(engine.recentHistory.count, 1)
    }

    func testBrandDetectionAndActivityModeStream() {
        XCTAssertEqual(BrandKind.detect(fromCommand: "claude --continue"), .claude)
        XCTAssertEqual(BrandKind.detect(fromCommand: "NODE_ENV=dev pnpm run build"), .node)
        XCTAssertEqual(BrandKind.detect(fromCommand: "grok -p 'hello'"), .grok)
        XCTAssertEqual(BrandKind.detect(fromCommand: "codex exec fix"), .codex)
        XCTAssertEqual(BrandKind.detect(fromCommand: "antigravity agent run"), .antigravity)
        XCTAssertEqual(BrandKind.detect(fromCommand: "pi --continue"), .pi)
        XCTAssertNil(BrandKind.detect(fromCommand: "swift build"))

        var engine = WorkflowEngine()
        let started = engine.start(WorkflowDefinition(
            id: "act-1",
            title: "重构 IPC 协议",
            subtitle: "Claude Code · NotchFlow",
            brand: .claude,
            mode: .activity,
            currentAction: "读取文件",
            currentDetail: "IPCProtocol.swift"
        ))
        XCTAssertTrue(started.isActivityMode)
        XCTAssertEqual(started.brand, .claude)
        XCTAssertEqual(started.liveActionTitle, "读取文件")

        let updated = engine.recordActivity(
            workflowId: "act-1",
            entryId: "tool-2",
            action: "编辑代码",
            detail: "WorkflowSchema.swift",
            status: .running
        )
        XCTAssertEqual(updated?.liveActionTitle, "编辑代码")
        XCTAssertEqual(updated?.activityLog.count, 2)
        XCTAssertEqual(updated?.activityLog.first?.status, .succeeded)

        // Multi-turn reuse on the same session ID keeps 1 tab and appends activity history
        _ = engine.complete(workflowId: "act-1", status: .succeeded)
        XCTAssertEqual(engine.activeWorkflows.count, 1)
        let round2 = engine.start(WorkflowDefinition(
            id: "act-1",
            title: "第二轮对话任务",
            brand: .claude,
            mode: .activity,
            currentAction: "Bash",
            currentDetail: "swift test"
        ))
        XCTAssertEqual(engine.activeWorkflows.count, 1)
        XCTAssertEqual(round2.status, .running)
        XCTAssertEqual(round2.title, "第二轮对话任务")
        XCTAssertEqual(round2.activityLog.count, 3)

        // Auto-focus switches to another running workflow when the currently focused one finishes
        _ = engine.start(WorkflowDefinition(
            id: "act-2",
            title: "Pi Build",
            brand: .pi,
            mode: .activity,
            currentAction: "bash"
        ))
        XCTAssertEqual(engine.selectedWorkflowId, "act-2")
        _ = engine.complete(workflowId: "act-2", status: .succeeded, autoFocusNextRunning: true)
        XCTAssertEqual(engine.selectedWorkflowId, "act-1")

        // When selected workflow is terminal and another running workflow logs activity, auto-focus switches to it
        _ = engine.complete(workflowId: "act-1", status: .succeeded, autoFocusNextRunning: true)
        XCTAssertEqual(engine.selectedWorkflowId, "act-1")
        _ = engine.start(WorkflowDefinition(id: "act-2", title: "Pi Round 2", brand: .pi, mode: .activity), autoFocusRunning: false)
        XCTAssertEqual(engine.selectedWorkflowId, "act-1")
        _ = engine.recordActivity(workflowId: "act-2", action: "read", detail: "README.md", autoFocusRunning: true)
        XCTAssertEqual(engine.selectedWorkflowId, "act-2")

        // Seeding an already-open terminal tab does not duplicate when a live hook later starts on the same ID
        let seeded = engine.seedDiscoveredTab(DiscoveredTerminalTab(
            workflowId: "grok-12345678",
            tty: "ttys009",
            pid: 99999,
            brand: .grok,
            title: "Grok Build · NotchFlow",
            subtitle: "NotchFlow",
            currentAction: "grok",
            currentDetail: "NotchFlow",
            isActivelyExecuting: false,
            startedAt: Date().addingTimeInterval(-120)
        ))
        XCTAssertTrue(seeded)
        XCTAssertEqual(engine.activeWorkflows.count, 3)
        XCTAssertEqual(engine.activeWorkflows.last?.status, .succeeded)

        // Duplicate seed is ignored
        XCTAssertFalse(engine.seedDiscoveredTab(DiscoveredTerminalTab(
            workflowId: "grok-12345678",
            tty: "ttys009",
            pid: 99999,
            brand: .grok,
            title: "Grok Build · NotchFlow",
            subtitle: "NotchFlow",
            currentAction: "grok",
            currentDetail: "NotchFlow",
            isActivelyExecuting: false,
            startedAt: Date()
        )))

        // Live hook event merges cleanly onto the seeded tab
        let liveTurn = engine.start(WorkflowDefinition(
            id: "grok-12345678",
            title: "Fix bug",
            brand: .grok,
            mode: .activity,
            currentAction: "Read"
        ))
        XCTAssertEqual(engine.activeWorkflows.count, 3)
        XCTAssertEqual(liveTurn.status, .running)
        XCTAssertEqual(engine.selectedWorkflowId, "grok-12345678")

        // DurationFormatter formats short, medium, and long durations compactly (e.g. 1h34m)
        XCTAssertEqual(DurationFormatter.compact(0), "0s")
        XCTAssertEqual(DurationFormatter.compact(42), "42s")
        XCTAssertEqual(DurationFormatter.compact(112), "1:52")
        XCTAssertEqual(DurationFormatter.compact(3600), "1h")
        XCTAssertEqual(DurationFormatter.compact(5640), "1h34m")
        XCTAssertEqual(DurationFormatter.compact(151 * 3600 + 35 * 60), "6d7h")
    }

    func testReconcileDiscoveredTabsLifecycle() {
        var engine = WorkflowEngine()
        let now = Date()

        // Add a structured workflow — reconciliation must NEVER touch structured workflows
        _ = engine.start(WorkflowDefinition(
            id: "deploy-1",
            title: "Structured Deploy",
            steps: [WorkflowStepDefinition(id: "s1", title: "Build")]
        ), now: now)

        let tab1 = DiscoveredTerminalTab(
            workflowId: "grok-aaa111",
            tty: "ttys002",
            shellPid: 1001,
            pid: 1002,
            brand: .grok,
            title: "Grok Build · NotchFlow",
            subtitle: "NotchFlow",
            currentAction: "NotchFlow",
            currentDetail: "ttys002",
            isActivelyExecuting: false,
            startedAt: now
        )
        let tab2 = DiscoveredTerminalTab(
            workflowId: "iterm-tty-ttys003",
            tty: "ttys003",
            shellPid: 2001,
            pid: 2001,
            brand: .terminal,
            title: "ttys003",
            subtitle: nil,
            currentAction: "zsh",
            currentDetail: "ttys003",
            isActivelyExecuting: false,
            startedAt: now
        )

        // With pure .terminal disabled by default, only tab1 is synced
        let r1 = engine.reconcileDiscoveredTabs(
            [tab1, tab2],
            enabledBrand: { $0 != .terminal },
            now: now
        )
        XCTAssertEqual(r1.added, 1)
        XCTAssertEqual(r1.removed, 0)
        XCTAssertEqual(engine.activeWorkflows.map(\.id).sorted(), ["deploy-1", "grok-aaa111"])

        // New Claude tab opens while Grok tab closes -> Claude added, Grok pruned, structured preserved
        let tab3 = DiscoveredTerminalTab(
            workflowId: "claude-bbb222",
            tty: "ttys008",
            shellPid: 3001,
            pid: 3002,
            brand: .claude,
            title: "macOS app 图标制作",
            subtitle: nil,
            currentAction: "macOS app 图标制作",
            currentDetail: nil,
            isActivelyExecuting: false,
            startedAt: now
        )
        let r2 = engine.reconcileDiscoveredTabs(
            [tab3],
            enabledBrand: { $0 != .terminal },
            now: now
        )
        XCTAssertEqual(r2.added, 1)
        XCTAssertEqual(r2.removed, 1)
        XCTAssertEqual(engine.activeWorkflows.map(\.id).sorted(), ["claude-bbb222", "deploy-1"])

        // tabDisplayTitle strips redundant "Brand · " prefix when brand logo is already shown
        let prefixedState = WorkflowState(from: WorkflowDefinition(
            id: "grok-pref",
            title: "Grok Build · heavenPro_en",
            brand: .grok,
            mode: .activity
        ))
        XCTAssertEqual(prefixedState.tabDisplayTitle, "heavenPro_en")

        // Reconcile upgrades generic brand title once CLI session title becomes available
        let upgradedTab = DiscoveredTerminalTab(
            workflowId: "grok-upgrade",
            tty: "ttys010",
            shellPid: 4001,
            pid: 4002,
            brand: .grok,
            title: "Grok Build",
            subtitle: nil,
            currentAction: "Grok Build",
            currentDetail: nil,
            isActivelyExecuting: false,
            startedAt: now
        )
        _ = engine.reconcileDiscoveredTabs([tab3, upgradedTab], enabledBrand: { $0 != .terminal }, now: now)
        let renamedTab = DiscoveredTerminalTab(
            workflowId: "grok-upgrade",
            tty: "ttys010",
            shellPid: 4001,
            pid: 4002,
            brand: .grok,
            title: "天堂之声 iOS Swift 重构",
            subtitle: "heavenPro_en",
            currentAction: "天堂之声 iOS Swift 重构",
            currentDetail: nil,
            isActivelyExecuting: false,
            startedAt: now
        )
        _ = engine.reconcileDiscoveredTabs([tab3, renamedTab], enabledBrand: { $0 != .terminal }, now: now)
        XCTAssertEqual(engine.activeWorkflows.first(where: { $0.id == "grok-upgrade" })?.tabDisplayTitle, "天堂之声 iOS Swift 重构")
    }

    func testWaitingForInputAttentionPriorityAndRecovery() {
        var engine = WorkflowEngine()
        let t0 = Date(timeIntervalSince1970: 5_000)

        // Two concurrently running CLI tasks
        _ = engine.start(WorkflowDefinition(id: "grok-1", title: "Task A", brand: .grok, mode: .activity), now: t0)
        _ = engine.start(WorkflowDefinition(id: "claude-1", title: "Task B", brand: .claude, mode: .activity), now: t0.addingTimeInterval(1))
        XCTAssertEqual(engine.selectedWorkflowId, "claude-1")

        // Background task A triggers a permission request -> immediately takes focus as urgent attention state
        let waiting = engine.recordActivity(
            workflowId: "grok-1",
            entryId: "perm-1",
            action: "Shell",
            detail: "rm -rf build/",
            status: .waitingForInput,
            attentionKind: .permission,
            now: t0.addingTimeInterval(2),
            autoFocusRunning: true
        )
        XCTAssertEqual(waiting?.status, .waitingForInput)
        XCTAssertEqual(waiting?.attentionKind, .permission)
        XCTAssertEqual(engine.attentionCount, 1)
        XCTAssertEqual(engine.selectedWorkflowId, "grok-1")

        // Once user approves and tool finishes / next step runs -> status automatically recovers to running
        let resumed = engine.recordActivity(
            workflowId: "grok-1",
            entryId: "perm-1",
            action: "Shell",
            detail: "rm -rf build/",
            status: .succeeded,
            now: t0.addingTimeInterval(5)
        )
        XCTAssertEqual(resumed?.status, .running)
        XCTAssertNil(resumed?.attentionKind)
        XCTAssertEqual(engine.attentionCount, 0)

        // AskQuestion enters waitingForInput(.question) and clears on finish
        let asking = engine.recordActivity(
            workflowId: "claude-1",
            entryId: "ask-1",
            action: "AskQuestion",
            detail: "Choose license",
            status: .waitingForInput,
            attentionKind: .question,
            now: t0.addingTimeInterval(6)
        )
        XCTAssertEqual(asking?.status, .waitingForInput)
        XCTAssertEqual(asking?.attentionKind, .question)
        XCTAssertEqual(engine.selectedWorkflowId, "claude-1")

        let finished = engine.complete(workflowId: "claude-1", status: .succeeded, now: t0.addingTimeInterval(10), autoFocusNextRunning: true)
        XCTAssertEqual(finished?.status, .succeeded)
        XCTAssertNil(finished?.attentionKind)
        XCTAssertEqual(engine.selectedWorkflowId, "grok-1")

        // If Claude declines AskUserQuestion and goes idle without firing Stop, hostIdleAt reconciles waitingForInput -> cancelled
        _ = engine.start(WorkflowDefinition(id: "claude-1", title: "Task B", brand: .claude, mode: .activity), now: t0.addingTimeInterval(11))
        _ = engine.recordActivity(
            workflowId: "claude-1",
            entryId: "ask-2",
            action: "AskUserQuestion",
            detail: "Pick option",
            status: .waitingForInput,
            attentionKind: .question,
            now: t0.addingTimeInterval(12)
        )
        let idleTab = DiscoveredTerminalTab(
            workflowId: "claude-1",
            tty: "ttys008",
            shellPid: 60880,
            pid: 61635,
            brand: .claude,
            title: "Task B",
            subtitle: nil,
            currentAction: "Task B",
            currentDetail: nil,
            isActivelyExecuting: false,
            hostIdleAt: t0.addingTimeInterval(13),
            startedAt: t0.addingTimeInterval(11),
            finishedAt: t0.addingTimeInterval(13)
        )
        _ = engine.reconcileDiscoveredTabs([idleTab], enabledBrand: { _ in true }, now: t0.addingTimeInterval(14))
        let settled = engine.activeWorkflows.first(where: { $0.id == "claude-1" })
        XCTAssertEqual(settled?.status, .cancelled)
        XCTAssertNil(settled?.attentionKind)
    }
}

final class UnixSocketIPCTests: XCTestCase {
    func testEndToEndSocketCommunicationAndConcurrency() async throws {
        let tempSocket = "/tmp/notchflow-test-\(UUID().uuidString.prefix(8)).sock"
        let stateBox = EngineActor()

        let server = UnixSocketServer(socketPath: tempSocket) { request in
            await stateBox.handle(request)
        }
        try server.start()
        defer { server.stop() }

        let pingResp = try UnixSocketClient.sendOnce(.ping, socketPath: tempSocket)
        XCTAssertEqual(pingResp?.ok, true)
        XCTAssertEqual(pingResp?.activeCount, 0)

        // Persistent streaming client
        let streamClient = UnixSocketClient(socketPath: tempSocket)
        try streamClient.connect()
        defer { streamClient.disconnect() }

        let startResp = try streamClient.send(.start(workflow: WorkflowDefinition(
            id: "ipc-wf",
            title: "IPC Streaming",
            steps: [
                WorkflowStepDefinition(id: "one", title: "One"),
                WorkflowStepDefinition(id: "two", title: "Two")
            ]
        )))
        XCTAssertEqual(startResp?.activeCount, 1)

        // Concurrent burst from multiple short-lived clients
        let errorBox = ErrorBox()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            let group = DispatchGroup()
            for i in 1...10 {
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    defer { group.leave() }
                    do {
                        let p = Double(i) / 10.0
                        _ = try UnixSocketClient.sendOnce(
                            .step(workflowId: "ipc-wf", stepId: "one", status: .running, progress: p, detail: "chunk \(i)", title: nil),
                            socketPath: tempSocket
                        )
                    } catch {
                        errorBox.record(error)
                    }
                }
            }
            group.notify(queue: .global()) {
                cont.resume()
            }
        }
        if let burstError = errorBox.firstError {
            throw burstError
        }

        _ = try streamClient.send(.finish(workflowId: "ipc-wf", message: "all good"))

        let snapshot = await stateBox.snapshot()
        XCTAssertEqual(snapshot.primaryWorkflow?.status, .succeeded)
        XCTAssertEqual(snapshot.primaryWorkflow?.overallProgress ?? -1, 1.0, accuracy: 0.0001)
    }
}

private actor EngineActor {
    private var engine = WorkflowEngine()

    func handle(_ request: IPCRequest) -> IPCResponse {
        switch request {
        case .ping:
            return .success(activeCount: engine.activeWorkflows.count)
        case .start(let wf):
            _ = engine.start(wf)
            return .success(activeCount: engine.activeWorkflows.count)
        case .step(let wid, let sid, let status, let progress, let detail, let title):
            guard engine.updateStep(workflowId: wid, stepId: sid, status: status, progress: progress, detail: detail, title: title) != nil else {
                return .failure("not found")
            }
            return .success(activeCount: engine.activeWorkflows.count)
        case .upsertSteps(let wid, let steps):
            guard engine.upsertSteps(workflowId: wid, steps: steps) != nil else {
                return .failure("not found")
            }
            return .success(activeCount: engine.activeWorkflows.count)
        case .activity(let wid, let entryId, let action, let detail, let status, let attentionKind):
            guard engine.recordActivity(workflowId: wid, entryId: entryId, action: action, detail: detail, status: status ?? .running, attentionKind: attentionKind) != nil else {
                return .failure("not found")
            }
            return .success(activeCount: engine.activeWorkflows.count)
        case .finish(let wid, let msg):
            guard engine.complete(workflowId: wid, status: .succeeded, message: msg) != nil else {
                return .failure("not found")
            }
            return .success(activeCount: engine.activeWorkflows.count)
        case .fail(let wid, let msg):
            guard engine.complete(workflowId: wid, status: .failed, message: msg) != nil else {
                return .failure("not found")
            }
            return .success(activeCount: engine.activeWorkflows.count)
        case .cancel(let wid, let msg):
            guard engine.complete(workflowId: wid, status: .cancelled, message: msg) != nil else {
                return .failure("not found")
            }
            return .success(activeCount: engine.activeWorkflows.count)
        case .dismiss(let wid):
            _ = engine.dismiss(workflowId: wid)
            return .success(activeCount: engine.activeWorkflows.count)
        }
    }

    func snapshot() -> WorkflowEngine {
        engine
    }
}

private final class ErrorBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Error?

    var firstError: Error? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func record(_ error: Error) {
        lock.lock()
        if stored == nil {
            stored = error
        }
        lock.unlock()
    }
}
