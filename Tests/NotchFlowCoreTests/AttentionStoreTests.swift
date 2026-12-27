import XCTest
import NotchFlowCore
@testable import NotchFlowApp

final class AttentionStoreTests: XCTestCase {
    @MainActor
    private func makeStore() -> WorkflowStore {
        WorkflowStore(settingsStore: SettingsStore(settings: NotchFlowSettings()) { _ in })
    }

    @MainActor
    private func request(_ store: WorkflowStore, id: String, entry: String = "req") {
        _ = store.handle(.start(workflow: WorkflowDefinition(id: id, title: "Project \(id)", brand: .claude, mode: .activity)))
        _ = store.handle(.activity(workflowId: id, entryId: entry, action: "Permission",
                                   detail: "sensitive request", status: .waitingForInput, attentionKind: .permission))
    }

    @MainActor
    func testLivePeekRespectsPrivacyHoverAndImmediateApproval() async throws {
        let store = makeStore()
        request(store, id: "a")
        XCTAssertEqual(store.presentationState, .compact)
        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertEqual(store.presentationState, .peek)
        let item = try XCTUnwrap(store.primaryWorkflow)
        let event = try XCTUnwrap(store.peek.first)
        let row = WorkOverview.Row(item: item, event: event, group: event.priority, pinned: false)
        XCTAssertFalse(row.summary(.minimal, language: .en).contains("sensitive"))
        XCTAssertEqual(row.summary(.detailed, language: .en), "sensitive request")
        store.setHovered(true)
        XCTAssertFalse(store.isExpanded)
        _ = store.handle(.activity(workflowId: "a", entryId: "req", action: "Approved",
                                   detail: nil, status: .succeeded))
        XCTAssertEqual(store.presentationState, .compact)
        XCTAssertTrue(store.pending.isEmpty)
        XCTAssertTrue(store.peek.isEmpty)
    }

    @MainActor
    func testNewRequestsDoNotReplaceRowFocusAndShortcutsCycleWithoutResolving() async throws {
        let store = makeStore()
        request(store, id: "first")
        store.focusRow("first")
        request(store, id: "second")
        XCTAssertEqual(store.primaryWorkflow?.id, "first")
        XCTAssertEqual(store.focusedRowID, "first")
        XCTAssertEqual(store.overview.sections.flatMap(\.rows).count, 2)
        store.openQueue()
        XCTAssertTrue(store.isExpanded)
        XCTAssertNil(store.focusedRowID)
        XCTAssertEqual(store.primaryWorkflow?.id, "first")
        store.nextPending()
        XCTAssertEqual(store.primaryWorkflow?.id, "first")
        XCTAssertEqual(store.jumpFailedID, "first")
        store.nextPending()
        XCTAssertEqual(store.primaryWorkflow?.id, "second")
        XCTAssertEqual(store.pending.count, 2)
        XCTAssertTrue(store.pending.allSatisfy(\.seen))
        _ = store.handle(.cancel(workflowId: "first", message: nil))
        XCTAssertEqual(store.pending.map(\.workflowID), ["second"])
        store.clearAll()
        XCTAssertTrue(store.pending.isEmpty)
        XCTAssertEqual(store.presentationState, .idle)
    }

    @MainActor
    func testExpandingAPreviewKeepsItsTargetOverAManualSelection() async {
        let store = makeStore()
        _ = store.handle(.start(workflow: WorkflowDefinition(id: "pinned", title: "Reading")))
        store.select(workflowId: "pinned")
        _ = store.handle(.start(workflow: WorkflowDefinition(id: "agent", title: "Review", brand: .codex)))
        _ = store.handle(.fail(workflowId: "agent", message: "Build failed"))
        XCTAssertEqual(store.presentationState, .peek)
        store.toggleExpandedViaShortcut()
        XCTAssertEqual(store.primaryWorkflow?.id, "agent")
        XCTAssertEqual(store.focusedRowID, "agent")
        XCTAssertEqual(store.overview.sections.flatMap(\.rows).count, 2)
        store.collapse()
        XCTAssertEqual(store.primaryWorkflow?.id, "agent")
        store.dismiss(workflowId: "agent")
        XCTAssertEqual(store.primaryWorkflow?.id, "pinned")
        XCTAssertEqual(store.overview.rows.map(\.id), ["pinned"])
        XCTAssertEqual(store.recentHistory.first?.id, "agent")
    }

    @MainActor
    func testRemovedEventCannotVisitANewTurnOfSameSession() async throws {
        let store = makeStore()
        request(store, id: "a")
        let stale = try XCTUnwrap(store.pending.first)
        request(store, id: "a", entry: "new")
        store.visit(stale)
        XCTAssertFalse(store.isExpanded)
        XCTAssertFalse(try XCTUnwrap(store.pending.first).seen)
        store.dismiss(workflowId: "a")
        XCTAssertTrue(store.pending.isEmpty)
    }

    @MainActor
    func testSettingsAndOverlappingInterruptionsAreImmediate() async {
        let store = makeStore()
        request(store, id: "a")
        _ = store.handle(.fail(workflowId: "a", message: "failed"))
        XCTAssertEqual(store.presentationState, .peek)
        store.settingsStore.attention.failures = false
        XCTAssertEqual(store.presentationState, .compact)
        request(store, id: "b")
        store.attention.interrupt("sleep", active: true)
        store.attention.interrupt("lock", active: true)
        store.attention.interrupt("sleep", active: false)
        XCTAssertEqual(store.presentationState, .idle)
        _ = store.handle(.cancel(workflowId: "b", message: nil))
        store.attention.interrupt("lock", active: false)
        XCTAssertTrue(store.pending.isEmpty)
        XCTAssertTrue(store.peek.isEmpty)
        XCTAssertEqual(store.presentationState, .compact)
    }

    @MainActor
    func testLateOpenWhileIdleAndAsleepCannotLeaveTheOverviewPinned() async throws {
        let store = makeStore()
        defer { store.attention.stop() }
        request(store, id: "a")
        store.attention.idleDuration = { 180 }
        store.attention.interrupt("idle", active: true)
        store.openQueue()
        XCTAssertFalse(store.isExpanded)
        XCTAssertFalse(store.isPinnedExpanded)
        store.attention.interrupt("sleep", active: true)
        store.attention.interrupt("lock", active: true)
        store.attention.idleDuration = { 0 }
        store.focusRow("a")
        store.toggleExpanded()
        store.toggleExpandedViaShortcut()
        store.visit(try XCTUnwrap(store.pending.first))
        XCTAssertFalse(try XCTUnwrap(store.pending.first).seen)
        XCTAssertFalse(store.isExpanded)
        XCTAssertFalse(store.isPinnedExpanded)
        store.attention.interrupt("sleep", active: false)
        store.attention.interrupt("lock", active: false)
        store.toggleExpandedViaShortcut()
        XCTAssertEqual(store.presentationState, .expanded)
        XCTAssertTrue(store.isPinnedExpanded)
        store.attention.interrupt("sleep", active: true)
        XCTAssertFalse(store.isPinnedExpanded)
        XCTAssertFalse(store.isExpanded)
        _ = store.handle(.finish(workflowId: "a", message: nil))
        store.attention.interrupt("sleep", active: false)
        XCTAssertEqual(store.presentationState, .recap)
        store.openQueue()
        XCTAssertEqual(store.presentationState, .expanded)
        XCTAssertTrue(store.recap.isEmpty)
    }

    @MainActor
    func testForegroundRequiresBothSelectedSessionAndFrontWindow() async {
        func matches(_ focused: Bool, _ selected: Bool, _ tty: String = "ttys001") -> Bool {
            let meta = TerminalWindowTabMeta(terminalApp: .iterm2, tty: "ttys001", windowId: "window",
                                             windowIndex: 1, tabIndex: 1, isFocusedWindow: focused, isActiveTab: selected)
            return AttentionController.matches(meta, app: .iterm2, tty: tty)
        }
        XCTAssertTrue(matches(true, true))
        XCTAssertFalse(matches(true, false))
        XCTAssertFalse(matches(false, true))
        XCTAssertFalse(matches(true, true, "ttys002"))
        XCTAssertFalse(AttentionController.matches(nil, app: .iterm2, tty: "ttys001"))
    }

    @MainActor
    func testDiscoveredTabWaitAndRemovalUseSameQueueAsIPC() async {
        let store = makeStore()
        let tab = DiscoveredTerminalTab(workflowId: "claude-abc", tty: "ttys002", pid: 100,
            brand: .claude, title: "Task", subtitle: nil, currentAction: "Ask", currentDetail: nil,
            isActivelyExecuting: true, attentionKind: .question, startedAt: Date())
        store.reconcileITermTabs([tab])
        XCTAssertEqual(store.pending.first?.kind, .question)
        let id = store.pending.first?.id
        store.reconcileITermTabs([tab])
        XCTAssertEqual(store.pending.first?.id, id)
        store.reconcileITermTabs([])
        XCTAssertTrue(store.pending.isEmpty)
        XCTAssertEqual(store.presentationState, .idle)
    }

    @MainActor
    func testQueueHeightMatchesRowsBeforeAnySwiftUIMeasurement() async {
        let store = makeStore()
        let metrics = NotchMetrics(hasPhysicalNotch: true, notchWidth: 186, notchHeight: 34,
                                   screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982))
        for index in 1...12 {
            request(store, id: "\(index)")
            store.openQueue()
            XCTAssertEqual(store.islandSize(in: metrics).height, min(556, CGFloat(92 + 64 * index)))
        }
        store.focusRow("1")
        XCTAssertEqual(store.islandSize(in: metrics).height, 556)
        for index in 4...12 { store.dismiss(workflowId: "\(index)") }
        XCTAssertEqual(store.islandSize(in: metrics).height, 284)
    }

    @MainActor
    func testStructuredWaitAndResumeAndPeekHitArea() async throws {
        let store = makeStore()
        let definition = WorkflowDefinition(id: "build", title: "Build",
            steps: [WorkflowStepDefinition(id: "step", title: "Confirm", status: .waitingForInput)])
        _ = store.handle(.start(workflow: definition))
        XCTAssertEqual(store.pending.count, 1)
        let metrics = NotchMetrics(hasPhysicalNotch: true, notchWidth: 182, notchHeight: 36,
                                   screenFrame: CGRect(x: 0, y: 0, width: 1280, height: 800))
        let size = metrics.islandSize(for: .peek, workflow: store.primaryWorkflow,
                                      workflows: store.activeWorkflows, measuredHeight: nil)
        XCTAssertLessThan(size.width, metrics.expandedWidth)
        XCTAssertTrue(metrics.hitRect(for: size, expanded: true).contains(CGPoint(x: 640, y: 680)))
        _ = store.handle(.step(workflowId: "build", stepId: "step", status: .running,
                               progress: nil, detail: nil, title: nil))
        XCTAssertTrue(store.pending.isEmpty)
    }
}
