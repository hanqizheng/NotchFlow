import XCTest
@testable import NotchFlowCore

final class AttentionQueueTests: XCTestCase {
    private let epoch = Date(timeIntervalSince1970: 2_000_000_000)
    private var queue = AttentionQueue()
    private var prefs = AttentionPreferences()
    private func at(_ time: Double) -> Date { epoch.addingTimeInterval(time) }

    private func request(_ id: String, _ kind: AttentionKind = .permission, entry: String? = nil) -> WorkflowState {
        var item = WorkflowState(from: WorkflowDefinition(id: id, title: "Task", brand: .claude, mode: .activity), now: epoch)
        item.recordActivity(entryId: entry, action: "Request", detail: nil, status: .waitingForInput,
                            attentionKind: kind, now: epoch)
        return item
    }

    @discardableResult
    private func advance(_ seconds: Double, foreground: Set<String> = [], paused: Bool = false) -> Date? {
        queue.advance(now: at(seconds), preferences: prefs, foreground: foreground, paused: paused)
    }

    func testConfirmationDelayAndImmediateWithdrawal() {
        var item = request("a")
        queue.reconcile([item], now: epoch)
        XCTAssertEqual(advance(0), at(1))
        XCTAssertTrue(queue.peek.isEmpty)
        item.recordActivity(entryId: nil, action: "Approved", detail: nil, status: .running, now: at(0.4))
        queue.reconcile([item], now: at(0.4))
        XCTAssertNil(advance(1))
        XCTAssertTrue(queue.pending.isEmpty)
        XCTAssertTrue(queue.peek.isEmpty)
    }

    func testDuplicateEventsPreserveDeadlineAndNewRequestReplacesOldToken() throws {
        let first = request("a", entry: "tool-1")
        queue.reconcile([first], now: epoch)
        let token = try XCTUnwrap(queue.pending.first).id
        queue.reconcile([first], now: at(0.8))
        XCTAssertEqual(advance(1), at(6))
        XCTAssertEqual(queue.peek.first?.id, token)
        queue.reconcile([request("a", entry: "tool-2")], now: at(2))
        queue.acknowledge(token)
        XCTAssertEqual(advance(2), at(3))
        XCTAssertTrue(queue.peek.isEmpty)
        advance(3)
        XCTAssertNotEqual(queue.peek.first?.id, token)
        XCTAssertEqual(queue.peek.first?.seen, false)
    }

    func testUnseenRepeatsExactlyOnceAndViewedIsNotResolved() throws {
        queue.reconcile([request("a")], now: epoch)
        XCTAssertEqual(advance(1), at(6))
        XCTAssertEqual(advance(6), at(61))
        XCTAssertTrue(queue.peek.isEmpty)
        XCTAssertEqual(advance(61), at(66))
        XCTAssertNil(advance(66))
        XCTAssertTrue(queue.peek.isEmpty)
        XCTAssertNil(advance(130))
        queue.acknowledge(try XCTUnwrap(queue.pending.first).id)
        XCTAssertEqual(queue.pending.first?.seen, true)
        queue.reconcile([], now: at(131))
        XCTAssertTrue(queue.pending.isEmpty)
    }

    func testHoverHoldsThenDismissalStopsReminderWithoutDroppingWait() throws {
        queue.reconcile([request("a", .question)], now: epoch)
        advance(1)
        queue.hold(true, now: at(2))
        XCTAssertNil(advance(20))
        XCTAssertEqual(queue.peek.count, 1)
        queue.hold(false, now: at(20))
        XCTAssertEqual(advance(20), at(21))
        queue.acknowledge(try XCTUnwrap(queue.peek.first).id)
        XCTAssertNil(advance(100))
        XCTAssertTrue(queue.peek.isEmpty)
        XCTAssertEqual(queue.pending.first?.kind, .question)
    }

    func testWaitingBatchKeepsOldestOrderAndDropsResolvedMember() throws {
        let a = request("a")
        let b = request("b", .question)
        queue.reconcile([a], now: epoch)
        advance(1)
        queue.reconcile([b, a], now: at(2))
        advance(3)
        XCTAssertEqual(queue.peek.map(\.workflowID), ["a", "b"])
        XCTAssertEqual(queue.pending.map(\.workflowID), ["a", "b"])
        let first = try XCTUnwrap(queue.next(after: nil))
        let next = try XCTUnwrap(queue.next(after: first.id))
        XCTAssertEqual(next.workflowID, "b")
        XCTAssertEqual(queue.next(after: next.id), first)
        queue.reconcile([b], now: at(4))
        XCTAssertEqual(queue.peek.map(\.workflowID), ["b"])
        queue.reconcile([], now: at(5))
        XCTAssertTrue(queue.peek.isEmpty)
        XCTAssertNil(advance(100))
    }

    func testForegroundSuppressionOnlyForConfirmedSessionAndRechecksOnDeparture() {
        queue.reconcile([request("a"), request("b")], now: epoch)
        advance(1, foreground: ["a"])
        XCTAssertEqual(queue.peek.map(\.workflowID), ["b"])
        XCTAssertEqual(queue.pending.count, 2)
        advance(10)
        XCTAssertEqual(queue.peek.map(\.workflowID), ["a"])
    }

    func testPreferencesAndPauseNeverClearQueueOrReplayResolvedRequests() {
        prefs.permissions = false
        prefs.confirmations = false
        prefs.remindOnce = false
        let items = [request("a"), request("b", .question), request("c", .confirmation)]
        queue.reconcile(items, now: epoch)
        XCTAssertNil(advance(2, paused: true))
        XCTAssertEqual(queue.pending.count, 3)
        advance(3)
        XCTAssertEqual(queue.peek.map(\.workflowID), ["b"])
        XCTAssertNil(advance(8))
        prefs.enabled = false
        queue.reconcile([request("d")], now: at(9))
        XCTAssertNil(advance(11))
        queue.reconcile([], now: at(13))
        prefs.enabled = true
        XCTAssertNil(advance(15))
        XCTAssertTrue(queue.peek.isEmpty)
    }

    func testImportedFailuresCancellationsAndRepeatedStopsStaySilent() {
        var item = request("a")
        item.complete(status: .failed, message: "old", now: epoch)
        queue.reconcile([item], now: epoch)
        XCTAssertNil(advance(0))
        item = request("a")
        queue.reconcile([item], now: at(1))
        item.complete(status: .cancelled, message: nil, now: at(2))
        queue.reconcile([item], now: at(2))
        XCTAssertNil(advance(2))
        item = request("a")
        queue.reconcile([item], now: at(3))
        item.complete(status: .failed, message: "new", now: at(4))
        queue.reconcile([item], now: at(4))
        XCTAssertEqual(advance(4), at(7))
        XCTAssertTrue(queue.pending.isEmpty)
        XCTAssertEqual(queue.peek.first?.failed, true)
        queue.reconcile([item], now: at(8))
        XCTAssertNil(advance(8))
    }

    func testConfirmedWaitPreemptsFailureAndResumedTurnCancelsIt() {
        var a = request("a")
        let b = request("b")
        queue.reconcile([a], now: epoch)
        a.complete(status: .failed, message: nil, now: at(1))
        queue.reconcile([a, b], now: at(1))
        advance(1)
        XCTAssertEqual(queue.peek.first?.workflowID, "a")
        advance(2)
        XCTAssertEqual(queue.peek.map(\.workflowID), ["b"])
        queue.reconcile([a], now: at(3))
        advance(3)
        XCTAssertTrue(queue.peek.isEmpty)
    }

    func testNewAnonymousQuestionCanFollowAnAcknowledgedOne() throws {
        var item = request("a", .question)
        queue.reconcile([item], now: epoch)
        let old = try XCTUnwrap(queue.pending.first)
        queue.acknowledge(old.id)
        item.recordActivity(entryId: nil, action: "Request", detail: nil, status: .waitingForInput,
                            attentionKind: .question, now: at(3))
        queue.reconcile([item], now: at(3))
        XCTAssertEqual(queue.pending.first?.id, old.id)
        item.recordActivity(entryId: nil, action: "Request", detail: "Second question", status: .waitingForInput,
                            attentionKind: .question, now: at(4))
        queue.reconcile([item], now: at(4))
        advance(5)
        XCTAssertNotEqual(queue.peek.first?.id, old.id)
        XCTAssertEqual(queue.peek.first?.seen, false)
    }

    func testPartialPolicyPreservesOtherSettings() throws {
        let data = Data(#"{"attention":{"permissions":false},"maxHistoryCount":21}"#.utf8)
        let decoded = try JSONDecoder().decode(NotchFlowSettings.self, from: data)
        XCTAssertFalse(decoded.attention.permissions)
        XCTAssertTrue(decoded.attention.questions)
        XCTAssertFalse(decoded.attention.showDetails)
        XCTAssertEqual(decoded.maxHistoryCount, 21)
    }

    func testSettingsDecodeLegacyAndRoundTripNewPreferences() throws {
        var settings = try JSONDecoder().decode(NotchFlowSettings.self, from: Data("{}".utf8))
        XCTAssertTrue(settings.attention.enabled)
        XCTAssertFalse(settings.attention.showDetails)
        XCTAssertEqual(settings.nextPendingShortcut.displayLabel, "⌥⇧K")
        settings.attention.questions = false
        settings.attention.remindOnce = false
        settings.nextPendingShortcut = .defaultToggleExpand
        let saved = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(NotchFlowSettings.self, from: saved), settings)
    }
}
