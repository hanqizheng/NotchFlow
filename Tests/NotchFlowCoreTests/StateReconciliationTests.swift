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
        _ = engine.updateStep(workflowId: "job", stepId: "one", status: .succeeded)
        XCTAssertEqual(engine.primaryWorkflow?.status, .running)
        XCTAssertNil(engine.primaryWorkflow?.attentionKind)
        _ = engine.upsertSteps(workflowId: "job", steps: [.init(id: "three", title: "Three", status: .waitingForInput)])
        XCTAssertEqual(engine.primaryWorkflow?.status, .waitingForInput)
        _ = engine.complete(workflowId: "job", status: .failed)
        XCTAssertEqual(engine.primaryWorkflow?.steps.map(\.status), [.succeeded, .failed, .failed])
    }
}
