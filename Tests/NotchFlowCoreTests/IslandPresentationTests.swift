import CoreGraphics
import XCTest
@testable import NotchFlowCore

final class IslandPresentationTests: XCTestCase {
    private func task(_ id: String) -> WorkflowDefinition {
        WorkflowDefinition(id: id, title: id, mode: .activity)
    }

    func testSharedIslandSizeTracksStackAndClampsToScreenAndPanel() {
        let metrics = NotchMetrics(hasPhysicalNotch: true, notchWidth: 180, notchHeight: 32,
                                   screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982))
        var engine = WorkflowEngine()
        for (index, wing) in [62, 66, 74, 74].enumerated() {
            let lead = engine.start(task("task-\(index)"))
            let size = metrics.islandSize(for: .compact, workflow: lead,
                                          workflows: engine.activeWorkflows, measuredHeight: 1000)
            XCTAssertEqual(size, CGSize(width: 180 + 20 + 2 * wing, height: 32))
            let rect = metrics.hitRect(for: size, expanded: false)
            XCTAssertEqual(rect.width, size.width + 12)
            XCTAssertEqual(rect.midX, metrics.notchCenterX)
        }
        let expanded = metrics.islandSize(for: .expanded, workflow: engine.presentationWorkflow,
                                          workflows: engine.activeWorkflows, measuredHeight: 1000)
        XCTAssertEqual(expanded.height, 556)
        let hit = metrics.hitRect(for: expanded, expanded: true)
        XCTAssertTrue(hit.contains(CGPoint(x: metrics.notchCenterX, y: 982 - 555)))
        XCTAssertFalse(hit.contains(CGPoint(x: metrics.notchCenterX, y: 982 - 570)))
        XCTAssertEqual(NotchMetrics.detailHeightLimit(maximum: expanded.height, navigation: 260), 280)
        let small = NotchMetrics(hasPhysicalNotch: false, notchWidth: 176, notchHeight: 32,
                                 screenFrame: CGRect(x: 0, y: 0, width: 800, height: 480))
        XCTAssertEqual(small.maximumExpandedHeight, 456)
    }

    func testBackgroundTabDurationIndependentOfCompletedSelection() {
        var engine = WorkflowEngine()
        let active = engine.start(task("active"))
        engine.start(task("done"))
        engine.complete(workflowId: "done", status: .succeeded)
        engine.select(workflowId: "done")
        engine.focusNextRunningIfCurrentTerminal()
        XCTAssertEqual(engine.presentationWorkflow?.showsLiveTabDuration, false)
        XCTAssertTrue(active.showsLiveTabDuration)
        let waiting = engine.recordActivity(workflowId: "active", action: "Allow", status: .waitingForInput)
        XCTAssertEqual(waiting?.showsLiveTabDuration, false)
    }

    func testWaitingFocusSurvivesNewAndRepeatedStartsAndManualSelectionWins() {
        var engine = WorkflowEngine()
        engine.start(task("a"))
        engine.recordActivity(workflowId: "a", action: "Allow", status: .waitingForInput)
        engine.start(task("b"))
        engine.start(task("b"))
        XCTAssertEqual(engine.selectedWorkflowId, "a")
        XCTAssertEqual(engine.presentationWorkflow?.id, "a")
        engine.complete(workflowId: "b", status: .failed)
        XCTAssertEqual(engine.presentationWorkflow?.id, "a", "An active decision outranks a failed task")
        engine.select(workflowId: "a")
        engine.start(task("c"))
        XCTAssertEqual(engine.presentationWorkflow?.id, "a")
        engine.select(workflowId: "c")
        engine.start(task("d"))
        XCTAssertEqual(engine.presentationWorkflow?.id, "c")
        engine.dismiss(workflowId: "c")
        XCTAssertEqual(engine.presentationWorkflow?.id, "a")
        engine.dismiss(workflowId: "a")
        XCTAssertEqual(engine.presentationWorkflow?.id, "b")
    }

    func testChangingHistoryLimitTrimsOldestImmediatelyAndOnFutureDismissals() {
        var engine = WorkflowEngine()
        for id in ["a", "b", "c"] {
            engine.start(task(id))
            engine.dismiss(workflowId: id)
        }
        engine.setHistoryLimit(2)
        XCTAssertEqual(engine.recentHistory.map(\.id), ["c", "b"])
        engine.start(task("d"))
        engine.dismiss(workflowId: "d")
        XCTAssertEqual(engine.recentHistory.map(\.id), ["d", "c"])
        engine.setHistoryLimit(0)
        XCTAssertEqual(engine.recentHistory.map(\.id), ["d"])
    }

    func testManualAgentPrefixIsNotEvidenceOfTerminalOwnership() throws {
        var engine = WorkflowEngine()
        engine.start(WorkflowDefinition(id: "codex-job", title: "manual", brand: .codex, mode: .activity))
        let native = WorkflowDefinition(id: "codex-native", title: "native", mode: .activity, isNativeHook: true)
        engine.start(try JSONDecoder().decode(WorkflowDefinition.self, from: JSONEncoder().encode(native)))
        let result = engine.reconcileDiscoveredTabs([], enabledBrand: { _ in true })
        XCTAssertEqual(result.removed, 1)
        XCTAssertEqual(engine.activeWorkflows.map(\.id), ["codex-job"])
        XCTAssertNil(BrandKind.detect(fromCommand: "git checkout antigravity"))
        XCTAssertEqual(BrandKind.detect(fromCommand: "X=1 /opt/bin/antigravity run"), .antigravity)
        XCTAssertEqual(BrandKind.detect(fromCommand: "agy version"), .antigravity)
    }
}
