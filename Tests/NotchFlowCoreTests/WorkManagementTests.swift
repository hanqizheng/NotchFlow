import XCTest
import SwiftUI
@testable import NotchFlowCore
@testable import NotchFlowApp

final class WorkManagementTests: XCTestCase {
    private let epoch = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ seconds: Double) -> Date { epoch.addingTimeInterval(seconds) }
    private var queue = AttentionQueue()
    private var preferences = AttentionPreferences()

    private func agent(_ id: String, action: String = "Read", project: String = "Project") -> WorkflowState {
        WorkflowState(from: WorkflowDefinition(id: id, title: id, subtitle: project, brand: .claude,
                                               mode: .activity, currentAction: action), now: epoch)
    }

    private func wait(_ id: String, request: String = "prompt") -> WorkflowState {
        var item = agent(id)
        item.recordActivity(entryId: request, action: "Allow", detail: "private text", status: .waitingForInput,
                            attentionKind: .permission, now: epoch)
        return item
    }

    private func observe(_ items: [WorkflowState], _ seconds: Double) {
        queue.reconcile(items, now: at(seconds), monitorProgress: true)
        queue.advance(now: at(seconds), preferences: preferences)
    }

    func testQuietDeadlineIgnoresMetadataAndWarnsOnlyOnce() throws {
        var item = agent("a")
        observe([item], 0)
        XCTAssertEqual(queue.nextProgressCheck, at(300))
        item.updatedAt = at(299)
        item.terminalWindowTitle = "Another label"
        observe([item], 299)
        XCTAssertTrue(queue.peek.isEmpty)
        observe([item], 300)
        let warning = try XCTUnwrap(queue.peek.first)
        XCTAssertEqual(warning.concern, .quiet)
        XCTAssertEqual(warning.status, .running)
        XCTAssertTrue(queue.pending.isEmpty)
        XCTAssertNil(queue.nextProgressCheck)
        observe([item], 400)
        XCTAssertTrue(queue.peek.isEmpty)
        XCTAssertEqual(queue.allEvents.first?.id, warning.id)
        item.recordActivity(entryId: "new", action: "Edit", detail: nil, now: at(401))
        observe([item], 401)
        XCTAssertTrue(queue.allEvents.isEmpty)
        XCTAssertEqual(queue.nextProgressCheck, at(701))
    }

    func testLongOperationsShellExclusionAndDisabledDetection() {
        let build = agent("a", action: "swift build")
        let shell = WorkflowState(from: WorkflowDefinition(id: "shell", title: "sh", brand: .terminal), now: epoch)
        observe([build, shell], 0)
        XCTAssertEqual(queue.nextProgressCheck, at(900))
        observe([build, shell], 899)
        XCTAssertTrue(queue.peek.isEmpty)
        observe([build, shell], 900)
        XCTAssertEqual(queue.peek.map(\.workflowID), ["a"])
        queue.reconcile([build], now: at(901), monitorProgress: false)
        XCTAssertTrue(queue.allEvents.isEmpty)
        XCTAssertNil(queue.nextProgressCheck)
    }

    func testWaitingReplacesConcernAndInterruptDoesNotBecomeQuietTime() {
        let item = agent("a")
        observe([item], 0)
        queue.beginAbsence()
        observe([item], 600)
        queue.endAbsence(now: at(601), preferences: preferences)
        observe([item], 601)
        XCTAssertEqual(queue.nextProgressCheck, at(901))
        observe([item], 901)
        observe([wait("a")], 902)
        XCTAssertEqual(queue.pending.count, 1)
        XCTAssertNil(queue.pending.first?.concern)
        XCTAssertNil(queue.nextProgressCheck)
        observe([], 903)
        XCTAssertTrue(queue.allEvents.isEmpty)
    }

    func testFailureLoopNeedsThreeDistinctMatchingFailuresAndClearsOnProgress() throws {
        var item = agent("a")
        for index in 1...3 {
            item.recordActivity(entryId: "retry-\(index)", action: "test", detail: "private command",
                                status: .failed, now: at(Double(index)))
            observe([item], Double(index))
            XCTAssertEqual(queue.peek.isEmpty, index < 3)
        }
        let alert = try XCTUnwrap(queue.peek.first)
        XCTAssertEqual(alert.concern, .repeatedFailures)
        let row = WorkOverview.Row(item: item, event: alert, group: alert.priority, pinned: false)
        XCTAssertFalse(row.summary(.minimal, language: .en).contains("private"))
        preferences.notifications = true
        XCTAssertEqual(AlertDeliveryPlan([alert], preferences: preferences).notify, [alert])
        item.recordActivity(entryId: "success", action: "test", detail: nil, status: .succeeded, now: at(5))
        observe([item], 5)
        XCTAssertTrue(queue.allEvents.isEmpty)
    }

    func testOldFailuresAndDuplicateReportsAreIgnored() {
        var item = agent("a")
        for (id, time) in [("one", 1.0), ("one", 2.0), ("two", 3.0), ("three", 150.0)] {
            item.recordActivity(entryId: id, action: "read", detail: nil, status: .failed, now: at(time))
            observe([item], time)
            XCTAssertTrue(queue.peek.isEmpty)
        }
    }

    func testSnoozingViewedRequestPreservesWaitAndRearmsAtDeadline() throws {
        observe([wait("a")], 0)
        let event = try XCTUnwrap(queue.pending.first)
        queue.acknowledge(event.id)
        queue.snooze(event.id, until: at(305))
        XCTAssertEqual(queue.advance(now: at(5), preferences: preferences), at(305))
        XCTAssertNil(queue.next(after: nil, now: at(304)))
        XCTAssertTrue(queue.peek.isEmpty)
        observe([wait("a")], 305)
        XCTAssertEqual(queue.peek.first?.since, epoch)
        XCTAssertEqual(queue.peek.first?.id, event.id)
        XCTAssertFalse(try XCTUnwrap(queue.peek.first).seen)
        XCTAssertNil(queue.nextSnooze)
        XCTAssertEqual(queue.advance(now: at(311), preferences: preferences), at(365))
    }

    func testSnoozeNeverMovesToANewPromptAndCannotReviveResolvedRequest() throws {
        observe([wait("a")], 0)
        let old = try XCTUnwrap(queue.pending.first)
        queue.snooze(old.id, until: at(300))
        observe([wait("a", request: "next")], 10)
        queue.snooze(old.id, until: at(900))
        XCTAssertNil(queue.nextSnooze)
        queue.advance(now: at(11), preferences: preferences)
        XCTAssertNotEqual(queue.peek.first?.id, old.id)
        observe([], 12)
        XCTAssertNil(queue.advance(now: at(900), preferences: preferences))
    }

    func testPinnedOrderAndMutedRequestsSkippedWithoutLoss() {
        observe([wait("a"), wait("b"), wait("c")], 0)
        queue.togglePin("c")
        queue.setPolicy(.muted, for: "a")
        XCTAssertEqual(queue.pending.map(\.workflowID), ["c", "a", "b"])
        let first = queue.next(after: nil, now: at(2))
        XCTAssertEqual(first?.workflowID, "c")
        XCTAssertEqual(queue.next(after: first?.id, now: at(2))?.workflowID, "b")
        queue.advance(now: at(2), preferences: preferences)
        XCTAssertFalse(queue.peek.contains { $0.workflowID == "a" })
        observe([], 4)
        XCTAssertTrue(queue.pinned.isEmpty)
        XCTAssertEqual(queue.policy(for: "a"), .normal)
    }

    func testResultsOnlyAndMutedPoliciesApplyThroughArchiveAndRecap() {
        var a = wait("a"), b = wait("b")
        observe([a, b], 0)
        queue.setPolicy(.resultsOnly, for: "a")
        queue.setPolicy(.muted, for: "b")
        queue.beginAbsence()
        a.complete(status: .succeeded, message: nil, now: at(8))
        b.complete(status: .failed, message: nil, now: at(8))
        observe([a, b], 8)
        observe([], 10)
        queue.endAbsence(now: at(12), preferences: preferences)
        XCTAssertEqual(queue.recap.map(\.workflowID), ["a"])
    }

    func testSnoozeAcrossAbsenceDoesNotLeakIntoSummaryOrDoubleAlert() throws {
        observe([wait("a")], 0)
        queue.snooze(try XCTUnwrap(queue.pending.first).id, until: at(300))
        queue.beginAbsence()
        queue.endAbsence(now: at(100), preferences: preferences)
        XCTAssertTrue(queue.recap.isEmpty)
        queue.beginAbsence()
        queue.endAbsence(now: at(310), preferences: preferences)
        XCTAssertEqual(queue.recap.count, 1)
        XCTAssertEqual(queue.advance(now: at(323), preferences: preferences), at(370))
        XCTAssertTrue(queue.peek.isEmpty)
    }

    func testStatisticsCountOverlappingWaitsAndSerializeNoTaskData() throws {
        observe([wait("secret-id")], 0)
        observe([wait("secret-id"), wait("b")], 10)
        var stats = WaitStatistics(now: epoch)
        stats.record(ended: Array(queue.pending.prefix(1)), now: at(20))
        let live = stats.including(Array(queue.pending.suffix(1)), now: at(40))
        XCTAssertEqual(live.count, 2)
        XCTAssertEqual(live.total, 50)
        XCTAssertEqual(live.average, 25)
        XCTAssertEqual(live.longest, 30)
        XCTAssertEqual(stats.count, 1)
        let json = try JSONEncoder().encode(stats)
        XCTAssertFalse(String(decoding: json, as: UTF8.self).contains("secret"))
        XCTAssertEqual(try JSONDecoder().decode(WaitStatistics.self, from: json), stats)
    }

    func testMidnightClampsAndResetsDailyTotals() {
        let calendar = Calendar(identifier: .gregorian)
        let midnight = calendar.startOfDay(for: epoch).addingTimeInterval(86400)
        queue.reconcile([wait("a")], now: midnight.addingTimeInterval(-8))
        var stats = WaitStatistics(now: epoch, calendar: calendar)
        stats.record(ended: queue.pending, now: midnight.addingTimeInterval(-1), calendar: calendar)
        XCTAssertEqual(stats.total, 7)
        let next = stats.including(queue.pending, now: midnight.addingTimeInterval(2), calendar: calendar)
        XCTAssertEqual(next.total, 2)
        XCTAssertEqual(next.count, 1)
    }

    func testOverviewShowsOnlyLiveWorkInPriorityAndProjectGroups() {
        let running = agent("run", project: "Other")
        let active = [running, wait("a"), wait("b"), agent("quiet")]
        observe([active[3]], 0)
        observe(active, 301)
        queue.setPolicy(.muted, for: "b")
        let view = WorkOverview(active: active, queue: queue,
                                byProject: false, language: .en, now: at(301))
        XCTAssertEqual(view.sections.flatMap(\.rows).map(\.id), ["a", "quiet", "run", "b"])
        XCTAssertEqual(view.rows.last?.group, .deferred)
        let projects = WorkOverview(active: active, queue: queue,
                                    byProject: true, language: .en, now: at(301))
        XCTAssertEqual(projects.sections.map(\.id), ["Project", "Other"])
        XCTAssertEqual(projects.sections.first?.rows.count, 3)
    }

    @MainActor
    func testAutoReturnOnlyForSameTurnTerminalAndEmptyQueue() async throws {
        var a = wait("a")
        a.terminalApp = .iterm2
        a.terminalTTY = "ttys009"
        observe([a], 0)
        let target = WorkReturn.FollowUp(workflowID: "a", request: try XCTUnwrap(queue.pending.first).id,
                                         turn: epoch, app: .iterm2, tty: "ttys009")
        XCTAssertFalse(target.canReturn(item: a, pending: []))
        a.recordActivity(entryId: "prompt", action: "approved", detail: nil, status: .succeeded, now: at(10))
        XCTAssertTrue(target.canReturn(item: a, pending: []))
        observe([a, wait("b")], 10)
        XCTAssertFalse(target.canReturn(item: a, pending: queue.pending))
        a.startedAt = at(20)
        XCTAssertFalse(target.canReturn(item: a, pending: []))
        a.startedAt = epoch
        a.terminalTTY = "ttys010"
        XCTAssertFalse(target.canReturn(item: a, pending: []))
        XCTAssertFalse(target.canReturn(item: nil, pending: []))
    }

    func testReturnChainConsumesOnceAndManualAppSwitchStartsNewChain() {
        var path = ReturnPath<String>()
        path.arrived(from: "browser", origin: "tab", at: ["terminal"])
        path.arrived(from: "terminal", origin: "shell", at: ["editor"])
        XCTAssertEqual(path.take(), "tab")
        XCTAssertNil(path.take())
        path.arrived(from: "browser", origin: "tab", at: ["terminal"])
        path.arrived(from: "docs", origin: "page", at: ["terminal"])
        XCTAssertEqual(path.take(), "page")
    }

    @MainActor
    func testStartingWhileLockedHidesAlertsAndRearmsProgressOnUnlock() async {
        let store = WorkflowStore(settingsStore: SettingsStore(settings: NotchFlowSettings()) { _ in })
        store.attention.idleDuration = { 0 }
        store.attention.start(initiallyLocked: true)
        defer { store.attention.stop() }
        _ = store.handle(.start(workflow: .init(id: "a", title: "Test", brand: .codex)))
        XCTAssertEqual(store.presentationState, .idle)
        XCTAssertNil(store.attention.queue.nextProgressCheck)
        store.attention.interrupt("lock", active: false)
        XCTAssertEqual(store.presentationState, .compact)
        XCTAssertNotNil(store.attention.queue.nextProgressCheck)
    }

    @MainActor
    func testOverviewFitsPanelInBothGroupingModesOffscreen() async throws {
        let store = WorkflowStore(settingsStore: SettingsStore(settings: NotchFlowSettings()) { _ in })
        let metrics = NotchMetrics(hasPhysicalNotch: false, notchWidth: 80, notchHeight: 34,
                                   screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        for i in 0..<9 {
            _ = store.handle(.start(workflow: .init(id: "job-\(i)", title: "Review", subtitle: "Project \(i % 2)",
                                                   brand: .codex, mode: .activity, currentAction: "Read files")))
        }
        _ = store.handle(.activity(workflowId: "job-1", entryId: "ask", action: "Choose a target", detail: nil,
                                   status: .waitingForInput, attentionKind: .question))
        store.openQueue()
        for byProject in [false, true] {
            store.groupByProject = byProject
            let view = WorkOverviewView(store: store, metrics: metrics)
                .frame(width: metrics.expandedWidth - 2 * metrics.expandedEarRadius)
                .background(Color.black)
            let renderer = ImageRenderer(content: view)
            let image = try XCTUnwrap(renderer.cgImage)
            XCTAssertEqual(image.height, Int(store.islandSize(in: metrics).height))
            XCTAssertEqual(image.width, Int(metrics.expandedWidth - 2 * metrics.expandedEarRadius))
        }
    }

    @MainActor
    func testOldPreferencesAndReturnShortcutRebinding() async throws {
        let old = try JSONDecoder().decode(NotchFlowSettings.self, from: Data(#"{"attention":{"sound":true}}"#.utf8))
        XCTAssertTrue(old.attention.progressAlerts)
        XCTAssertFalse(old.attention.autoReturn)
        XCTAssertTrue(old.attention.sound)
        XCTAssertEqual(old.returnShortcut.displayLabel, "⌥⇧B")
        let settings = SettingsStore(settings: old) { _ in }
        var changed: [ShortcutBinding] = []
        settings.onReturnShortcutChanged = { changed.append($0) }
        settings.returnShortcut = .defaultNextPending
        settings.resetAllShortcuts()
        XCTAssertEqual(changed, [.defaultNextPending, .defaultReturnToWork])
    }

    @MainActor
    func testStoreOverviewDoesNotAcknowledgeAndStatisticsPersistOnce() async throws {
        let suite = "NotchFlowTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WorkflowStore(settingsStore: SettingsStore(settings: NotchFlowSettings()) { _ in })
        store.attention.loadStatistics(defaults)
        _ = store.handle(.start(workflow: WorkflowDefinition(id: "a", title: "A", brand: .codex)))
        _ = store.handle(.activity(workflowId: "a", entryId: "id", action: "Ask", detail: nil,
                                   status: .waitingForInput, attentionKind: .question))
        store.toggleExpandedViaShortcut()
        XCTAssertEqual(store.presentationState, .expanded)
        let event = try XCTUnwrap(store.pending.first)
        XCTAssertFalse(event.seen)
        store.attention.snooze(event.id, minutes: 5)
        XCTAssertEqual(store.overview.first?.group, .deferred)
        XCTAssertNil(store.attention.queue.next(after: nil))
        store.attention.snooze(event.id, minutes: nil)
        XCTAssertEqual(store.overview.first?.group, .waiting)
        store.collapse()
        store.attention.viewed(event.id)
        XCTAssertEqual(store.attention.statistics.count, 0)
        _ = store.handle(.cancel(workflowId: "a", message: nil))
        store.updateAttention()
        XCTAssertEqual(store.attention.statistics.count, 1)
        let restored = AttentionController()
        restored.loadStatistics(defaults)
        XCTAssertEqual(restored.statistics.count, 1)
    }
}
