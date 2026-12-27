import Foundation
import XCTest
@testable import NotchFlowCore

final class StateReconciliationTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_750_000_000)

    private func tab(_ id: String, end: Date? = nil) -> DiscoveredTerminalTab {
        DiscoveredTerminalTab(workflowId: id, tty: "orca", pid: 11, brand: .pi, title: id,
                              subtitle: nil, currentAction: "Read", currentDetail: nil,
                              isActivelyExecuting: end == nil, terminalStatus: end == nil ? nil : .failed,
                              terminalApp: nil, hostApp: .orca, startedAt: start, finishedAt: end)
    }

    func testOrcaObservedTabClosureAndBoundedNewIPCGrace() {
        var engine = WorkflowEngine()
        let other = tab("pi-other")
        let policy = TerminalVisibilityPolicy()
        _ = engine.reconcileDiscoveredTabs([other, tab("pi-seen")], policy: policy, now: start)
        engine.start(WorkflowDefinition(id: "pi-new", title: "New", brand: .pi, mode: .activity, hostApp: .orca), now: start)
        let result = engine.reconcileDiscoveredTabs([other], policy: policy, now: start.addingTimeInterval(1))
        XCTAssertEqual(result.removed, 1)
        XCTAssertEqual(Set(engine.activeWorkflows.map(\.id)), ["pi-other", "pi-new"])
        XCTAssertEqual(engine.nextHostRecheck, start.addingTimeInterval(3))
        let expired = engine.reconcileDiscoveredTabs([other], policy: policy, now: start.addingTimeInterval(3))
        XCTAssertEqual(expired.removed, 1)
        XCTAssertNil(engine.nextHostRecheck)
        XCTAssertEqual(engine.primaryWorkflow?.id, "pi-other")
    }

    func testDisabledAgentIsNeverRecreatedByUrgentTabDiscovery() {
        let waiting = DiscoveredTerminalTab(
            workflowId: "pi-1", tty: "tty1", pid: 1, brand: .pi, title: "Waiting",
            subtitle: nil, currentAction: "Read", currentDetail: nil, isActivelyExecuting: true,
            attentionKind: .permission, startedAt: start)
        for mode in TerminalSyncMode.allCases {
            var engine = WorkflowEngine()
            let disabled = TerminalVisibilityPolicy(syncMode: mode, enabledBrands: ["pi": false])
            XCTAssertTrue(engine.seedDiscoveredTab(waiting, now: start))
            XCTAssertEqual(engine.reconcileDiscoveredTabs([waiting], policy: disabled, now: start).removed, 1)
            XCTAssertEqual(engine.reconcileDiscoveredTabs([waiting], policy: disabled, now: start).added, 0)
            XCTAssertTrue(engine.activeWorkflows.isEmpty)
            engine.start(.init(id: "pi-2", title: "IDE", brand: .pi, mode: .activity, hostApp: .orca), now: start)
            engine.recordActivity(workflowId: "pi-2", action: "Confirm", status: .waitingForInput, now: start)
            XCTAssertEqual(engine.reconcileDiscoveredTabs([tab("pi-2")], policy: disabled, now: start).removed, 1)
            XCTAssertTrue(engine.activeWorkflows.isEmpty)
        }
    }

    func testLateIPCResultOnlyUpdatesItsOwnEntry() {
        var engine = WorkflowEngine()
        engine.start(.init(id: "agent", title: "Agent", brand: .claude), now: start)
        engine.recordActivity(workflowId: "agent", entryId: "A", action: "Read", now: start)
        engine.recordActivity(workflowId: "agent", entryId: "B", action: "Ask", detail: "Decide",
                              status: .waitingForInput, attentionKind: .question, now: start)
        for result in [StepStatus.failed, .succeeded] {
            let item = engine.recordActivity(workflowId: "agent", entryId: "A", action: "Read",
                                             status: result, now: start.addingTimeInterval(1))
            XCTAssertEqual(item?.status, .waitingForInput)
            XCTAssertEqual(item?.attentionKind, .question)
            XCTAssertEqual(item?.currentAction, "Ask")
            XCTAssertEqual(item?.currentDetail, "Decide")
            XCTAssertEqual(item?.activityLog.first { $0.id == "A" }?.status, result)
            XCTAssertEqual(item?.activityLog.first { $0.id == "B" }?.status, .waitingForInput)
        }
        let resumed = engine.recordActivity(workflowId: "agent", entryId: "B", action: "Answered",
                                            status: .succeeded, now: start.addingTimeInterval(2))
        XCTAssertEqual(resumed?.status, .running)
        XCTAssertNil(resumed?.attentionKind)
        let cancelled = engine.complete(workflowId: "agent", status: .cancelled, now: start.addingTimeInterval(3))
        let stale = engine.recordActivity(workflowId: "agent", entryId: "B", action: "Ask",
                                          status: .waitingForInput, now: start.addingTimeInterval(4))
        XCTAssertEqual(stale, cancelled)
        let restarted = engine.start(.init(id: "agent", title: "Fresh turn"), now: start.addingTimeInterval(5))
        XCTAssertEqual(restarted.status, .running)
        XCTAssertEqual(restarted.liveActionTitle, "Fresh turn")
    }

    func testDiscoveredWaitDoesNotAssumeLastLogEntryIsThePrompt() throws {
        func snapshot(_ pending: String?, after seconds: TimeInterval) -> DiscoveredTerminalTab {
            let now = start.addingTimeInterval(seconds)
            var log: [ActivityEntry] = []
            if let pending {
                log.append(.init(id: pending, label: "Ask", status: .waitingForInput, timestamp: now))
            }
            log.append(.init(id: "A", label: "Read", status: .succeeded, timestamp: start))
            return DiscoveredTerminalTab(
                workflowId: "agent", tty: "tty1", pid: 1, brand: .claude, title: "Agent",
                subtitle: nil, currentAction: "Ask", currentDetail: nil, recentActivities: log, isActivelyExecuting: true,
                liveSignal: pending == nil ? .running : .waiting(kind: .question, action: "Ask", detail: nil),
                signalAt: now, startedAt: start)
        }
        var engine = WorkflowEngine()
        XCTAssertTrue(engine.seedDiscoveredTab(snapshot("B", after: 1), now: start))
        let late = try XCTUnwrap(engine.recordActivity(workflowId: "agent", entryId: "A", action: "Read",
                                                       status: .failed, now: start.addingTimeInterval(2)))
        XCTAssertEqual(late.status, .waitingForInput)
        XCTAssertEqual(late.activityLog.filter { $0.status == .waitingForInput }.map(\.id), ["B"])
        XCTAssertEqual(late.updatedAt, start.addingTimeInterval(1))
        engine.reconcileDiscoveredTabs([snapshot("C", after: 3)], policy: .init(), now: start.addingTimeInterval(3))
        XCTAssertEqual(engine.primaryWorkflow?.activityLog.filter { $0.status == .waitingForInput }.map(\.id), ["C"])
        engine.reconcileDiscoveredTabs([snapshot(nil, after: 4)], policy: .init(), now: start.addingTimeInterval(4))
        XCTAssertEqual(engine.primaryWorkflow?.status, .running)
        XCTAssertFalse(try XCTUnwrap(engine.primaryWorkflow).activityLog.contains { $0.status == .waitingForInput })
    }

    func testRetryResetsElapsedTimeAndOnlyUsesNewlyReportedProgress() throws {
        for result in [StepStatus.succeeded, .failed] {
            var engine = WorkflowEngine()
            engine.start(.init(id: "job", title: "Job", steps: [.init(id: "1", title: "Build")]), now: start)
            engine.updateStep(workflowId: "job", stepId: "1", status: result, progress: 0.75, now: start)
            let next = start.addingTimeInterval(25)
            let retry = try XCTUnwrap(engine.updateStep(workflowId: "job", stepId: "1", status: .running, now: next)?.steps.first)
            XCTAssertNil(retry.progress)
            XCTAssertEqual(retry.effectiveProgress, 0)
            XCTAssertEqual(retry.startedAt, next)
            XCTAssertNil(retry.finishedAt)
            engine.updateStep(workflowId: "job", stepId: "1", status: result, now: next)
            let waiting = engine.updateStep(workflowId: "job", stepId: "1", status: .waitingForInput,
                                            progress: 0.15, now: next.addingTimeInterval(2))?.steps.first
            XCTAssertEqual(waiting?.effectiveProgress, 0.15)
            XCTAssertEqual(waiting?.startedAt, next.addingTimeInterval(2))
        }
    }

    func testStaleHostCompletionCannotEndNewerIPCTurn() {
        var engine = WorkflowEngine()
        let id = "pi-new"
        engine.start(WorkflowDefinition(id: id, title: "New", brand: .pi, mode: .activity, hostApp: .orca),
                     now: start.addingTimeInterval(5))
        _ = engine.reconcileDiscoveredTabs([tab(id, end: start)], policy: TerminalVisibilityPolicy(),
                                           now: start.addingTimeInterval(6))
        XCTAssertEqual(engine.primaryWorkflow?.status, .running)
        _ = engine.reconcileDiscoveredTabs([tab(id, end: start.addingTimeInterval(7))],
                                           policy: TerminalVisibilityPolicy(), now: start.addingTimeInterval(8))
        XCTAssertEqual(engine.primaryWorkflow?.status, .failed)
    }

    func testChildUpdatesCannotReopenFinishedChildOrParent() throws {
        var engine = WorkflowEngine()
        engine.start(WorkflowDefinition(id: "claude-a", title: "Test", brand: .claude, mode: .activity), now: start)
        func update(_ id: String, _ status: StepStatus) {
            _ = engine.upsertSubagent(workflowId: "claude-a", subagentId: id, agentType: "worker",
                                       label: nil, action: nil, detail: nil, status: status, now: start)
        }
        update("a", .running)
        update("a", .succeeded)
        update("a", .running)
        XCTAssertEqual(engine.primaryWorkflow?.activeSubagentCount, 0)
        _ = engine.complete(workflowId: "claude-a", status: .cancelled, now: start)
        let done = try XCTUnwrap(engine.primaryWorkflow)
        update("b", .running)
        XCTAssertEqual(engine.primaryWorkflow, done)
    }

    func testWaitingTracksAllStepsAndFailureSettlesEveryActiveStep() {
        var engine = WorkflowEngine()
        let steps = [WorkflowStepDefinition(id: "one", title: "One", status: .waitingForInput),
                     WorkflowStepDefinition(id: "two", title: "Two", status: .pending)]
        engine.start(WorkflowDefinition(id: "job", title: "Job", steps: steps), now: start)
        XCTAssertEqual(engine.primaryWorkflow?.status, .waitingForInput)
        _ = engine.updateStep(workflowId: "job", stepId: "two", status: .running)
        XCTAssertEqual(engine.primaryWorkflow?.status, .waitingForInput)
        engine.recordActivity(workflowId: "job", entryId: "output", action: "Compile", detail: "Background output")
        XCTAssertEqual(engine.primaryWorkflow?.status, .waitingForInput)
        XCTAssertEqual(engine.primaryWorkflow?.currentStep?.id, "one")
        XCTAssertEqual(engine.primaryWorkflow?.currentStepIndexDisplay, "1/2")
        XCTAssertEqual(engine.primaryWorkflow?.liveActionTitle, "One")
        XCTAssertNil(engine.primaryWorkflow?.liveActionDetail)
        _ = engine.updateStep(workflowId: "job", stepId: "one", status: .succeeded)
        XCTAssertEqual(engine.primaryWorkflow?.status, .running)
        XCTAssertNil(engine.primaryWorkflow?.attentionKind)
        _ = engine.upsertSteps(workflowId: "job", steps: [.init(id: "three", title: "Three", status: .waitingForInput)])
        XCTAssertEqual(engine.primaryWorkflow?.status, .waitingForInput)
        _ = engine.complete(workflowId: "job", status: .failed)
        XCTAssertEqual(engine.primaryWorkflow?.steps.map(\.status), [.succeeded, .failed, .failed])
    }
}
