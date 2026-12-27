import XCTest
@testable import NotchFlowApp
@testable import NotchFlowCore

@MainActor
final class ReviewRegressionTests: XCTestCase {
    private func makeStore() -> WorkflowStore {
        let settings = SettingsStore(settings: NotchFlowSettings()) { _ in }
        return WorkflowStore(settingsStore: settings)
    }

    private func wait(_ id: String, store: WorkflowStore) {
        _ = store.handle(.start(workflow: .init(id: id, title: id, brand: .codex, mode: .activity)))
        _ = store.handle(.activity(workflowId: id, entryId: "p", action: "Run", detail: nil,
                                   status: .waitingForInput, attentionKind: .permission))
    }

    func testUnrepresentableDismissalDeadlineIsIgnoredOnStartAndResume() throws {
        let data = Data(#"{"id":"job","title":"Job","autoDismissSeconds":1e30}"#.utf8)
        let invalid = try JSONDecoder().decode(WorkflowDefinition.self, from: data)
        var state = WorkflowState(from: invalid)
        XCTAssertNil(state.autoDismissSeconds)
        var valid = invalid
        valid.autoDismissSeconds = 0.25
        state.applyDefinitionUpdate(valid, now: Date())
        XCTAssertEqual(state.autoDismissSeconds, 0.25)
        state.applyDefinitionUpdate(invalid, now: Date())
        XCTAssertNil(state.autoDismissSeconds)
    }

    func testDismissBatchIsNotAcknowledgementAndUnvisitedRequestsStillEscalate() async throws {
        let store = makeStore()
        defer { store.attention.stop() }
        for id in ["a", "b", "c"] { wait(id, store: store) }
        try await Task.sleep(for: .milliseconds(1250))
        XCTAssertEqual(store.peek.count, 3)
        store.dismissPeek()
        XCTAssertTrue(store.peek.isEmpty)
        XCTAssertEqual(store.reminders.count, 3)
        XCTAssertTrue(store.pending.allSatisfy { !$0.seen })
        store.visit(try XCTUnwrap(store.pending.first))
        store.collapse()
        var queue = store.attention.queue
        queue.advance(now: Date().addingTimeInterval(61), preferences: .init())
        XCTAssertEqual(queue.peek.map(\.workflowID), ["b", "c"])
        XCTAssertTrue(queue.peek.allSatisfy(\.escalated))
    }

    func testDisablingSyncStopsOldEventsAndKeepsStructuredWork() async {
        let store = makeStore()
        defer { store.attention.stop() }
        wait("a", store: store)
        _ = store.handle(.start(workflow: .init(id: "script", title: "Compile", mode: .structured)))
        store.settingsStore.terminalTrackingEnabled = false
        XCTAssertTrue(store.pending.isEmpty)
        _ = store.handle(.activity(workflowId: "a", entryId: "p", action: "Approved", detail: nil, status: .succeeded))
        wait("b", store: store)
        XCTAssertEqual(store.activeWorkflows.map(\.id), ["script"])
        XCTAssertTrue(store.handle(.finish(workflowId: "script", message: nil)).ok)
        XCTAssertEqual(store.workflow("script")?.status, .succeeded)
        store.settingsStore.terminalTrackingEnabled = true
        wait("a", store: store)
        XCTAssertEqual(store.pending.map(\.workflowID), ["a"])
        store.settingsStore.setBrand(.codex, enabled: false)
        XCTAssertNil(store.workflow("a"))
        XCTAssertTrue(store.pending.isEmpty)
    }

    func testProjectionInvalidatesForRemindersGroupingLanguageAndPrivacy() async throws {
        let store = makeStore()
        defer { store.attention.stop() }
        wait("a", store: store)
        XCTAssertEqual(store.overview.first?.group, .waiting)
        let id = try XCTUnwrap(store.pending.first?.id)
        store.attention.snooze(id, minutes: 5)
        XCTAssertTrue(store.compactRows.isEmpty)
        store.attention.snooze(id, minutes: nil)
        XCTAssertEqual(store.compactRows.count, 1)
        store.groupByProject = true
        store.settingsStore.language = .en
        XCTAssertEqual(store.overview.sections.first?.id, "Other")
        store.settingsStore.language = .zhHans
        XCTAssertEqual(store.overview.sections.first?.id, "其他")
        store.settingsStore.attention.privacy = .minimal
        XCTAssertEqual(store.overview.sections.first?.id, "")
        store.attention.togglePin("a")
        XCTAssertEqual(store.overview.first?.pinned, true)
        store.attention.setPolicy(.muted, for: "a")
        XCTAssertTrue(store.compactRows.isEmpty)
    }

    func testDiscoveredCompletionAndNewTurnShareTimerRules() async throws {
        let store = makeStore()
        defer { store.attention.stop() }
        store.settingsStore.attention.enabled = false
        let started = Date().addingTimeInterval(-10)
        let idle = DiscoveredTerminalTab(workflowId: "native", tty: "t", pid: 10, brand: .codex,
            title: "Build", subtitle: nil, currentAction: "Test", currentDetail: nil,
            isActivelyExecuting: false, hostIdleAt: Date(), startedAt: started)
        let task = WorkflowDefinition(id: "native", title: "Build", brand: .codex, mode: .activity,
                                      autoDismissSeconds: 0.08, isNativeHook: true)
        _ = store.handle(.start(workflow: task))
        store.reconcileITermTabs([idle])
        XCTAssertTrue(store.workflow("native")?.status.isTerminal == true)
        try await Task.sleep(for: .milliseconds(240))
        XCTAssertNil(store.workflow("native"))
        _ = store.handle(.start(workflow: task))
        _ = store.handle(.finish(workflowId: "native", message: nil))
        _ = store.handle(.start(workflow: task))
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(store.workflow("native")?.status, .running)
    }

    func testManualScanIsNonblockingAndDiscardedAfterTrackingChanges() async throws {
        let store = makeStore()
        store.settingsStore.language = .en
        store.settingsStore.enableWindowAutomation = false
        store.settingsStore.islandEnabled = false
        store.settingsStore.syncExistingTerminalTabsOnLaunch = false
        let started = AsyncStream<Void>.makeStream()
        let release = DispatchSemaphore(value: 0)
        let monitor = ITermTabSyncMonitor(store: store) { _, _, _ in
            started.continuation.yield()
            started.continuation.finish()
            _ = release.wait(timeout: .now() + 2)
            return ([], [])
        }
        defer { monitor.stop() }
        store.onTrackingChanged = { [weak monitor] in monitor?.stop() }
        let task = Task { await store.syncNow() }
        for await _ in started.stream { break }
        XCTAssertTrue(store.syncInProgress)
        XCTAssertTrue(store.handle(.ping).ok)
        let duplicate = await store.syncNow()
        XCTAssertEqual(duplicate, "Syncing…")
        store.settingsStore.terminalTrackingEnabled = false
        release.signal()
        let message = await task.value
        XCTAssertTrue(message.contains("cancelled"))
        XCTAssertFalse(store.settingsStore.islandEnabled)
        XCTAssertFalse(store.syncInProgress)
        let disabled = await store.syncNow()
        XCTAssertEqual(disabled, "Live sync is off")
    }

    func testOneShotScanReportsFailureAndPartialOrUnchangedSuccessWithoutRevealingIsland() async {
        let store = makeStore()
        store.settingsStore.language = .en
        store.settingsStore.enableWindowAutomation = false
        store.settingsStore.syncExistingTerminalTabsOnLaunch = false
        store.settingsStore.islandEnabled = false
        for (result, expected) in [(nil as ITermTabSyncMonitor.Snapshot?, "failed"),
                                   (([], [.orca]), "unavailable"), (([], []), "No changes")] {
            let monitor = ITermTabSyncMonitor(store: store) { _, _, _ in result }
            let response = await store.syncNow()
            XCTAssertTrue(response.contains(expected), response)
            XCTAssertFalse(store.settingsStore.islandEnabled)
            monitor.stop()
        }
    }

    func testLateDiscoveryCannotRemoveNewIPCOrClearItsWait() async throws {
        let store = makeStore()
        let start = Date().addingTimeInterval(-2)
        let task = WorkflowDefinition(id: "turn", title: "Build", brand: .codex, mode: .activity, isNativeHook: true)
        _ = store.handle(.start(workflow: task))
        _ = store.handle(.activity(workflowId: "turn", entryId: "access", action: "Shell",
                                   detail: nil, status: .waitingForInput, attentionKind: .permission))
        store.reconcileITermTabs([], snapshotStartedAt: start)
        XCTAssertNotNil(store.engine.nextHostRecheck)
        let stale = DiscoveredTerminalTab(workflowId: "turn", tty: "t", pid: 10, brand: .codex,
            title: "Build", subtitle: nil, currentAction: "Run", currentDetail: nil,
            isActivelyExecuting: true, startedAt: start)
        store.reconcileITermTabs([stale], snapshotStartedAt: start)
        XCTAssertEqual(store.workflow("turn")?.status, .waitingForInput)
        XCTAssertEqual(store.pending.count, 1)
        store.reconcileITermTabs([], snapshotStartedAt: Date().addingTimeInterval(1))
        XCTAssertTrue(store.activeWorkflows.isEmpty)
        XCTAssertNil(store.engine.nextHostRecheck)
    }
}
