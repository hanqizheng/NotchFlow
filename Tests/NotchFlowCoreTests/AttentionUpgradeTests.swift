import XCTest
import NotchFlowCore
@testable import NotchFlowApp

final class AttentionUpgradeTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ offset: Double) -> Date { base.addingTimeInterval(offset) }

    private func task(_ id: String, status: WorkflowStatus = .running, brand: BrandKind = .codex) -> WorkflowState {
        var item = WorkflowState(from: WorkflowDefinition(id: id, title: "Work", subtitle: "app",
                                                        brand: brand, mode: .activity), now: base)
        if status == .waitingForInput {
            item.recordActivity(entryId: id, action: "Choose", detail: "Confirm option", status: .waitingForInput,
                                attentionKind: .question, now: base)
        } else if status.isTerminal {
            item.complete(status: status, message: "Result text", now: base)
        }
        return item
    }

    func testUpgradeKeepsPrivacyAndExplicitOptOuts() throws {
        let json = #"{"islandEnabled":false,"attention":{"enabled":false,"questions":false,"remindOnce":false}}"#
        var settings = try JSONDecoder().decode(NotchFlowSettings.self, from: Data(json.utf8))
        XCTAssertFalse(settings.islandEnabled)
        XCTAssertFalse(settings.attention.enabled)
        XCTAssertFalse(settings.attention.questions)
        XCTAssertFalse(settings.attention.remindOnce)
        XCTAssertFalse(settings.attention.notifications)
        XCTAssertFalse(settings.attention.sound)
        XCTAssertFalse(settings.attention.showDetails)
        XCTAssertTrue(settings.attention.followDisplay)
        XCTAssertTrue(settings.attention.persistent)
        XCTAssertTrue(settings.attention.whileHidden)
        settings.attention.notifications = true
        settings.attention.recap = false
        settings.attention.completions = false
        settings.attention.followDisplay = false
        settings.attention.persistent = false
        settings.attention.whileHidden = false
        settings.attention.sound = true
        XCTAssertEqual(try JSONDecoder().decode(NotchFlowSettings.self, from: JSONEncoder().encode(settings)), settings)
    }

    func testFrontWindowUsesLargestOverlapAndNegativeDisplayCoordinates() {
        let main = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        let laptop = CGRect(x: 510, y: -982, width: 1512, height: 982)
        let screens = [main, laptop]
        let window = DisplayRouting.appKitRect(CGRect(x: 600, y: 1300, width: 900, height: 680), primaryTop: 1440)
        XCTAssertEqual(window.minY, -540)
        XCTAssertEqual(DisplayRouting.target(screens: screens, pointer: .zero, window: window), 1)
        XCTAssertEqual(DisplayRouting.target(screens: screens, pointer: CGPoint(x: 900, y: -600), window: main), 0)
        XCTAssertEqual(DisplayRouting.target(screens: screens, pointer: CGPoint(x: 900, y: -600)), 1)
        XCTAssertEqual(DisplayRouting.target(screens: [main], pointer: .zero, window: window), 0)
        XCTAssertNil(DisplayRouting.target(screens: [], pointer: .zero))
    }

    func testNewResultOnlyOnceAndNeverAsPending() throws {
        let done = task("a", status: .succeeded)
        var q = AttentionQueue()
        let prefs = AttentionPreferences()
        q.reconcile([done], now: base)
        XCTAssertNil(q.advance(now: base, preferences: prefs))
        q.reconcile([task("a")], now: at(1))
        q.reconcile([done], now: at(2))
        XCTAssertEqual(q.advance(now: at(2), preferences: prefs), at(7))
        let event = try XCTUnwrap(q.peek.first)
        XCTAssertTrue(event.completed)
        let row = WorkOverview.Row(item: done, event: event, group: event.priority, pinned: false)
        XCTAssertEqual(row.summary(.detailed, language: .en), "Result text")
        XCTAssertFalse(row.summary(.minimal, language: .en).contains("Result text"))
        XCTAssertTrue(q.pending.isEmpty)
        XCTAssertNil(q.next(after: nil))
        q.reconcile([done], now: at(6))
        XCTAssertNil(q.advance(now: at(7), preferences: prefs))
        XCTAssertTrue(q.peek.isEmpty)
        q.reconcile([task("a")], now: at(8))
        XCTAssertTrue(q.allEvents.isEmpty)
    }

    func testNoResultAlertForShellCancelOrMutedSuccess() {
        var q = AttentionQueue()
        var prefs = AttentionPreferences()
        prefs.completions = false
        q.reconcile([task("shell", brand: .terminal), task("agent"), task("cancel")], now: base)
        q.reconcile([task("shell", status: .succeeded, brand: .terminal),
                     task("agent", status: .succeeded), task("cancel", status: .cancelled)], now: at(1))
        XCTAssertEqual(q.allEvents.map(\.workflowID), ["agent"])
        XCTAssertNil(q.advance(now: at(1), preferences: prefs))
        XCTAssertTrue(q.peek.isEmpty)
    }

    func testWaitPreemptsCompletionAndDoesNotMergeWithResults() {
        var q = AttentionQueue()
        let preferences = AttentionPreferences()
        q.reconcile([task("a"), task("b")], now: base)
        q.reconcile([task("a", status: .succeeded), task("b", status: .waitingForInput)], now: at(1))
        q.advance(now: at(1), preferences: preferences)
        XCTAssertEqual(q.peek.map(\.workflowID), ["a"])
        q.advance(now: at(2), preferences: preferences)
        XCTAssertEqual(q.peek.map(\.workflowID), ["b"])
    }

    func testGraduatedDeliveryAndOptOut() throws {
        var q = AttentionQueue()
        var prefs = AttentionPreferences()
        q.reconcile([task("a", status: .waitingForInput)], now: base)
        q.advance(now: at(1), preferences: prefs)
        let first = try XCTUnwrap(q.peek.first)
        XCTAssertFalse(AlertDeliveryPlan([first], preferences: prefs).sound)
        prefs.notifications = true
        prefs.sound = true
        XCTAssertTrue(AlertDeliveryPlan([first], preferences: prefs).sound)
        XCTAssertTrue(AlertDeliveryPlan([first], preferences: prefs).notify.isEmpty)
        q.advance(now: at(61), preferences: prefs)
        XCTAssertEqual(AlertDeliveryPlan(q.peek, preferences: prefs).notify.map(\.id), [first.id])
        XCTAssertTrue(try XCTUnwrap(q.peek.first).escalated)
        prefs.enabled = false
        XCTAssertFalse(AlertDeliveryPlan(q.peek, preferences: prefs).sound)
        XCTAssertTrue(AlertDeliveryPlan(q.peek, preferences: prefs).notify.isEmpty)
        prefs.enabled = true
        prefs.remindOnce = false
        XCTAssertEqual(AlertDeliveryPlan([first], preferences: prefs).notify.count, 1)
    }

    func testReturnDigestSurvivesAutoDismissAndSuppressesDuplicateBanners() {
        var q = AttentionQueue()
        let prefs = AttentionPreferences()
        q.reconcile([task("a"), task("b"), task("c")], now: base)
        q.beginAbsence()
        let wait = task("wait", status: .waitingForInput)
        let failure = task("b", status: .failed)
        q.reconcile([task("a", status: .succeeded), failure, task("c", status: .cancelled), wait], now: at(2))
        q.reconcile([failure, wait], now: at(5))
        XCTAssertNil(q.advance(now: at(9), preferences: prefs))
        XCTAssertTrue(q.peek.isEmpty)
        q.endAbsence(now: at(120), preferences: prefs)
        XCTAssertEqual(q.recap.map(\.workflowID), ["wait", "b", "a"])
        XCTAssertEqual(q.advance(now: at(120), preferences: prefs), at(132))
        XCTAssertTrue(q.peek.isEmpty)
        q.hold(true, now: at(121))
        XCTAssertNil(q.advance(now: at(140), preferences: prefs))
        q.hold(false, now: at(140))
        XCTAssertEqual(q.advance(now: at(142), preferences: prefs), at(180))
        XCTAssertTrue(q.recap.isEmpty)
        XCTAssertTrue(q.peek.isEmpty)
        q.advance(now: at(180), preferences: prefs)
        XCTAssertEqual(q.peek.map(\.workflowID), ["wait"])
    }

    func testReturnDropsStaleResultsAndResolvedWaits() {
        var q = AttentionQueue()
        q.reconcile([task("again"), task("b"), task("c")], now: base)
        q.beginAbsence()
        q.reconcile([task("again", status: .failed), task("b", status: .waitingForInput),
                     task("c", status: .succeeded)], now: at(1))
        q.reconcile([task("again"), task("b")], now: at(2))
        var prefs = AttentionPreferences()
        prefs.completions = false
        q.endAbsence(now: at(60), preferences: prefs)
        XCTAssertTrue(q.recap.isEmpty)
    }

    @MainActor
    func testIdleReturnIncludesCompletionsAndClosesPrivateDetails() async {
        let store = makeStore()
        let controller = store.attention
        controller.idleDuration = { 0 }
        controller.start(initiallyLocked: false)
        defer { controller.stop() }
        _ = store.handle(.start(workflow: .init(id: "a", title: "Research", brand: .claude)))
        store.focusRow("a")
        controller.idleDuration = { 125 }
        _ = store.handle(.finish(workflowId: "a", message: "Done"))
        XCTAssertFalse(store.isExpanded)
        XCTAssertEqual(store.presentationState, .idle)
        controller.idleDuration = { 0 }
        controller.userReturned()
        XCTAssertEqual(store.presentationState, .recap)
        XCTAssertTrue(store.recap.first?.completed == true)
        store.focusPrimaryTerminalTab()
        XCTAssertEqual(store.presentationState, .expanded)
        XCTAssertEqual(store.primaryWorkflow?.id, "a")
        XCTAssertTrue(store.recap.isEmpty)
    }

    @MainActor
    func testCompletionAutoDismissWaitsForVisibleAlert() async throws {
        let store = makeStore()
        _ = store.handle(.start(workflow: .init(id: "a", title: "Build", brand: .claude, autoDismissSeconds: 0.05)))
        _ = store.handle(.finish(workflowId: "a", message: "Finished"))
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(store.peek.first?.workflowID, "a")
        store.dismissPeek()
        try await Task.sleep(for: .milliseconds(1100))
        XCTAssertTrue(store.activeWorkflows.isEmpty)
    }

    func testReminderAndDigestAreInsidePanelHitArea() {
        let metrics = NotchMetrics(hasPhysicalNotch: false, notchWidth: 20, notchHeight: 32,
                                   screenFrame: CGRect(x: 0, y: 0, width: 2560, height: 1440))
        let item = task("a", status: .waitingForInput)
        let row = metrics.islandSize(for: .reminder, workflow: item, workflows: [item], measuredHeight: nil)
        let preview = metrics.islandSize(for: .peek, workflow: item, workflows: [item], measuredHeight: nil)
        XCTAssertLessThan(row.height, preview.height)
        XCTAssertGreaterThan(row.height, metrics.compactHeight)
        XCTAssertTrue(metrics.hitRect(for: row, expanded: true).contains(CGPoint(x: 1280, y: 1385)))
        XCTAssertLessThanOrEqual(metrics.recapSize(count: 50).height, metrics.maximumExpandedHeight)
        XCTAssertEqual(metrics.recapSize(count: 50), metrics.recapSize(count: 4))
    }

    func testProjectNameHasNoPathOrTerminalNoise() {
        var item = task("a")
        item.subtitle = "/tmp/sources/NotchFlow"
        XCTAssertEqual(item.attentionTitle, "NotchFlow")
        item.subtitle = "ttys002"
        XCTAssertEqual(item.attentionTitle, "Work")
        item.subtitle = NSUserName()
        XCTAssertEqual(item.attentionTitle, "Work")
    }

    @MainActor
    private func makeStore() -> WorkflowStore {
        let settings = SettingsStore(settings: NotchFlowSettings()) { _ in }
        settings.islandEnabled = false
        return WorkflowStore(settingsStore: settings)
    }

    @MainActor
    func testPersistentRowRespectsHiddenStatusAndClearsOnResume() async throws {
        let store = makeStore()
        _ = store.handle(.start(workflow: .init(id: "wait", title: "Task", brand: .codex)))
        XCTAssertEqual(store.presentationState, .idle)
        _ = store.handle(.activity(workflowId: "wait", entryId: "1", action: "Ask", detail: nil,
                                   status: .waitingForInput, attentionKind: .question))
        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertEqual(store.presentationState, .peek)
        store.dismissPeek()
        XCTAssertEqual(store.presentationState, .reminder)
        XCTAssertEqual(store.reminders.map(\.workflowID), ["wait"])
        store.openQueue()
        XCTAssertEqual(store.presentationState, .expanded)
        store.collapse()
        XCTAssertFalse(store.settingsStore.islandEnabled)
        XCTAssertEqual(store.presentationState, .reminder)
        store.settingsStore.attention.persistent = false
        XCTAssertEqual(store.presentationState, .idle)
        store.settingsStore.attention.persistent = true
        store.settingsStore.attention.whileHidden = false
        XCTAssertEqual(store.presentationState, .idle)
        XCTAssertEqual(store.pending.count, 1)
        store.settingsStore.attention.whileHidden = true
        _ = store.handle(.activity(workflowId: "wait", entryId: "1", action: "Resume", detail: nil, status: .running))
        XCTAssertEqual(store.presentationState, .idle)
        XCTAssertTrue(store.pending.isEmpty)
    }

    @MainActor
    func testCompletedWorkflowShortcutAndNoDuplicateDelivery() async throws {
        let store = makeStore()
        var sent: [UInt64] = []
        var valid: Set<UInt64> = []
        store.attention.deliver = { batch, active, _, _ in
            sent.append(contentsOf: batch.map(\.id))
            valid = active
        }
        _ = store.handle(.start(workflow: .init(id: "a", title: "Task", brand: .claude)))
        _ = store.handle(.finish(workflowId: "a", message: "Ready"))
        store.updateAttention()
        XCTAssertEqual(store.presentationState, .peek)
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(valid, Set(sent))
        store.focusPrimaryTerminalTab()
        XCTAssertEqual(store.presentationState, .expanded)
        XCTAssertEqual(store.primaryWorkflow?.statusMessage, "Ready")
        XCTAssertTrue(valid.isEmpty)
        store.collapse()
        XCTAssertEqual(store.presentationState, .idle)
        XCTAssertFalse(store.settingsStore.islandEnabled)
    }

    @MainActor
    func testLockAndSleepDigestWithNoActiveTasks() async {
        let store = makeStore()
        _ = store.handle(.start(workflow: .init(id: "a", title: "Task", brand: .claude)))
        store.attention.interrupt("lock", active: true)
        store.attention.interrupt("sleep", active: true)
        _ = store.handle(.finish(workflowId: "a", message: "Done"))
        store.dismiss(workflowId: "a")
        store.attention.interrupt("sleep", active: false)
        XCTAssertEqual(store.presentationState, .idle)
        store.attention.interrupt("lock", active: false)
        XCTAssertEqual(store.presentationState, .recap)
        XCTAssertEqual(store.recap.map(\.workflowID), ["a"])
        store.attention.closeRecap()
        XCTAssertEqual(store.presentationState, .idle)
    }
}
