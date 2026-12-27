import SwiftUI
import XCTest
@testable import NotchFlowCore
@testable import NotchFlowApp

final class ProminentAlertTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)
    private var queue = AttentionQueue()
    private var prefs = AttentionPreferences()
    private func at(_ seconds: Double) -> Date { base.addingTimeInterval(seconds) }

    private func task(_ id: String = "a", waiting: Bool = true) -> WorkflowState {
        var item = WorkflowState(from: .init(id: id, title: "Sensitive title", brand: .claude,
                                             mode: .activity, hostApp: .orca), now: base)
        if waiting {
            item.recordActivity(entryId: "tool", action: "Ask", detail: "private data",
                                status: .waitingForInput, attentionKind: .question, now: base)
        }
        return item
    }

    @discardableResult
    private func advance(_ seconds: Double, away: Set<String> = ["a"]) -> Date? {
        queue.advance(now: at(seconds), preferences: prefs, background: away)
    }

    func testUpgradeDefaultsOnAndOptOutSurvivesSaving() throws {
        let old = Data(#"{"attention":{"suppressFrontmost":false,"sound":false}}"#.utf8)
        var settings = try JSONDecoder().decode(NotchFlowSettings.self, from: old)
        XCTAssertTrue(settings.attention.prominentWhenUnfocused)
        XCTAssertFalse(settings.attention.suppressFrontmost)
        XCTAssertFalse(settings.attention.showDetails)
        XCTAssertFalse(settings.attention.sound)
        settings.attention.prominentWhenUnfocused = false
        let copy = try JSONDecoder().decode(NotchFlowSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertFalse(copy.attention.prominentWhenUnfocused)
    }

    func testBackgroundWaitDebouncesThenHoldsForTwelveSeconds() {
        queue.reconcile([task()], now: base)
        XCTAssertEqual(advance(0), at(1))
        XCTAssertTrue(queue.peek.isEmpty)
        XCTAssertEqual(advance(1), at(13))
        XCTAssertTrue(queue.prominentPeek)
        XCTAssertEqual(advance(12), at(13))
        XCTAssertEqual(advance(13), at(61))
        XCTAssertFalse(queue.prominentPeek)
        XCTAssertEqual(advance(61), at(73))
        XCTAssertTrue(queue.prominentPeek)
        XCTAssertTrue(queue.peek.first?.escalated == true)
        XCTAssertNil(advance(73))
    }

    func testOptOutRestoresOrdinaryPreviewAndTiming() {
        prefs.prominentWhenUnfocused = false
        queue.reconcile([task()], now: base)
        XCTAssertEqual(advance(1), at(6))
        XCTAssertFalse(queue.prominentPeek)
        XCTAssertEqual(advance(6), at(61))
        advance(61)
        XCTAssertFalse(queue.prominentPeek)
    }

    func testLeavingAfterOrdinaryPeekPromotesOnceWithoutDuplicateOrLoop() {
        queue.reconcile([task()], now: base)
        advance(1, away: [])
        let id = queue.peek.first?.id
        XCTAssertFalse(queue.prominentPeek)
        advance(6, away: [])
        XCTAssertEqual(advance(8), at(20))
        XCTAssertTrue(queue.prominentPeek)
        XCTAssertEqual(queue.peek.first?.id, id)
        XCTAssertFalse(queue.peek.first?.escalated ?? true)
        advance(9, away: [])
        XCTAssertFalse(queue.prominentPeek)
        advance(10)
        XCTAssertFalse(queue.prominentPeek)
        XCTAssertEqual(advance(20), at(68))
        XCTAssertTrue(queue.peek.isEmpty)
    }

    func testPromotesInPlaceThenDisablingShrinksVisibleAlert() {
        queue.reconcile([task()], now: base)
        advance(1, away: [])
        XCTAssertEqual(advance(5), at(17))
        XCTAssertEqual(queue.peek.count, 1)
        XCTAssertTrue(queue.prominentPeek)
        prefs.prominentWhenUnfocused = false
        XCTAssertEqual(advance(6), at(11))
        XCTAssertFalse(queue.prominentPeek)
    }

    func testReadMutedAndSnoozedRequestsNeverBreakThrough() throws {
        queue.reconcile([task()], now: base)
        let token = try XCTUnwrap(queue.pending.first).id
        queue.acknowledge(token)
        advance(3)
        XCTAssertTrue(queue.peek.isEmpty)
        queue.snooze(token, until: at(100))
        XCTAssertEqual(advance(4), at(100))
        queue.setPolicy(.muted, for: "a")
        advance(100)
        XCTAssertTrue(queue.peek.isEmpty)
        queue.setPolicy(.normal, for: "a")
        advance(101)
        XCTAssertTrue(queue.prominentPeek)
        queue.reconcile([task(waiting: false)], now: at(102))
        XCTAssertFalse(queue.prominentPeek)
        XCTAssertTrue(queue.pending.isEmpty)
    }

    func testDigestDoesNotReplayAsAnImmediateStrongAlert() {
        queue.beginAbsence()
        queue.reconcile([task()], now: base)
        XCTAssertNil(advance(4))
        queue.endAbsence(now: at(10), preferences: prefs)
        XCTAssertEqual(advance(11), at(22))
        XCTAssertEqual(advance(22), at(70))
        XCTAssertTrue(queue.peek.isEmpty)
    }

    func testBackgroundLeadRetainsCorrectIdentityInMixedBatch() {
        queue.reconcile([task("front"), task("a")], now: base)
        advance(1)
        XCTAssertEqual(queue.peek.map(\.workflowID), ["a", "front"])
        XCTAssertTrue(queue.prominentPeek)
        queue.reconcile([task("front")], now: at(2))
        advance(2)
        XCTAssertFalse(queue.prominentPeek)
        XCTAssertEqual(queue.peek.first?.workflowID, "front")
    }

    func testFailurePromotesButStaleFailureSuccessAndQuietDoNot() {
        var item = task(waiting: false)
        queue.reconcile([item], now: base)
        item.complete(status: .failed, message: "Failed", now: at(1))
        queue.reconcile([item], now: at(1))
        XCTAssertEqual(advance(1), at(13))
        XCTAssertTrue(queue.prominentPeek)
        var later = AttentionQueue()
        later.reconcile([task(waiting: false)], now: base)
        later.reconcile([item], now: at(1))
        later.advance(now: at(1), preferences: prefs)
        later.advance(now: at(17), preferences: prefs, background: ["a"])
        XCTAssertTrue(later.peek.isEmpty)
        item = task(waiting: false)
        queue.reconcile([item], now: at(20), monitorProgress: true)
        queue.reconcile([item], now: at(320), monitorProgress: true)
        advance(320)
        XCTAssertEqual(queue.peek.first?.concern, .quiet)
        XCTAssertFalse(queue.prominentPeek)
        item.complete(status: .succeeded, message: nil, now: at(330))
        queue.reconcile([item], now: at(330))
        advance(330)
        XCTAssertTrue(queue.peek.first?.completed == true)
        XCTAssertFalse(queue.prominentPeek)
    }

    func testRepeatedFailuresQualifyWithoutTurningIntoInputRequests() {
        var item = task(waiting: false)
        for i in 1...3 {
            item.recordActivity(entryId: "try-\(i)", action: "Run tests", detail: "same failure",
                                status: .failed, now: at(Double(i)))
        }
        queue.reconcile([item], now: at(3), monitorProgress: true)
        advance(3)
        XCTAssertEqual(queue.peek.first?.concern, .repeatedFailures)
        XCTAssertTrue(queue.prominentPeek)
        XCTAssertTrue(queue.pending.isEmpty)
        item.recordActivity(entryId: "ok", action: "Fixed", detail: nil, status: .succeeded, now: at(4))
        queue.reconcile([item], now: at(4), monitorProgress: true)
        XCTAssertTrue(queue.peek.isEmpty)
    }

    func testNoPromotionsWhilePausedOrWithDisabledEventKind() {
        queue.reconcile([task()], now: base)
        queue.advance(now: at(1), preferences: prefs, background: ["a"], paused: true)
        XCTAssertTrue(queue.peek.isEmpty)
        prefs.questions = false
        advance(2)
        XCTAssertTrue(queue.peek.isEmpty)
        prefs.questions = true
        prefs.enabled = false
        advance(3)
        XCTAssertTrue(queue.peek.isEmpty)
        XCTAssertEqual(queue.pending.count, 1)
    }

    func testDisplaySeparationRequiresKnownWindowAndDistinctScreen() {
        let top = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let bottom = CGRect(x: 300, y: -900, width: 1440, height: 900)
        let screens = [top, bottom]
        let point = CGPoint(x: 800, y: -400)
        XCTAssertTrue(DisplayRouting.isSeparate(screens: screens, pointer: point, frontWindow: top))
        XCTAssertFalse(DisplayRouting.isSeparate(screens: screens, pointer: point, frontWindow: bottom))
        XCTAssertFalse(DisplayRouting.isSeparate(screens: screens, pointer: point, frontWindow: nil))
    }

    @MainActor
    func testOrcaAppFocusWithoutAutomationAndCrossScreen() async {
        let controller = AttentionController()
        defer { controller.stop() }
        var settings = NotchFlowSettings()
        settings.enableWindowAutomation = false
        controller.focusChanged(to: "com.stablyai.orca")
        var item = task(waiting: false)
        controller.update([item], settings: settings, expanded: false)
        item.complete(status: .failed, message: nil, now: Date())
        controller.update([item], settings: settings, expanded: false)
        XCTAssertFalse(controller.queue.prominentPeek)
        XCTAssertEqual(controller.queue.peek.count, 1)
        settings.attention.followDisplay = false
        controller.update([item], settings: settings, expanded: false)
        controller.workingDisplayChanged(awayFromFrontWindow: true)
        XCTAssertFalse(controller.queue.prominentPeek)
        settings.attention.followDisplay = true
        controller.update([item], settings: settings, expanded: false)
        XCTAssertTrue(controller.queue.prominentPeek)
        controller.workingDisplayChanged(awayFromFrontWindow: false)
        XCTAssertFalse(controller.queue.prominentPeek)
    }

    @MainActor
    func testHostFocusLossAndUnknownHostFallback() async {
        for host in [HostAppKind.orca, nil] {
            let controller = AttentionController()
            defer { controller.stop() }
            controller.focusChanged(to: "com.stablyai.orca")
            var item = task(waiting: false)
            item.hostApp = host
            let settings = NotchFlowSettings()
            controller.update([item], settings: settings, expanded: false)
            item.complete(status: .failed, message: nil, now: Date())
            controller.update([item], settings: settings, expanded: false)
            controller.focusChanged(to: nil)
            XCTAssertFalse(controller.queue.prominentPeek)
            controller.focusChanged(to: "com.apple.Safari")
            XCTAssertEqual(controller.queue.prominentPeek, host != nil)
            controller.interrupt("lock", active: true)
            XCTAssertTrue(controller.queue.peek.isEmpty)
        }
    }

    @MainActor
    func testLeavingSuppressedTabShowsStandardFailureWithProminentAlertsOff() async throws {
        let controller = AttentionController()
        defer { controller.stop() }
        var item = task(waiting: false)
        item.hostApp = nil
        item.terminalApp = .appleTerminal
        item.terminalTTY = "ttys101"
        var settings = NotchFlowSettings()
        settings.enableWindowAutomation = true
        settings.attention.prominentWhenUnfocused = false
        settings.attention.suppressFrontmost = true
        controller.focusChanged(to: "com.apple.Terminal")
        controller.inspectTabs = { app in
            ["ttys101": TerminalWindowTabMeta(terminalApp: app, tty: "ttys101", windowId: "1",
                  windowIndex: 1, tabIndex: 1, isFocusedWindow: true, isActiveTab: true)]
        }
        controller.update([item], settings: settings, expanded: false)
        item.complete(status: .failed, message: nil, now: Date())
        controller.update([item], settings: settings, expanded: false)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(controller.queue.peek.isEmpty)
        controller.inspectTabs = { app in
            ["ttys102": TerminalWindowTabMeta(terminalApp: app, tty: "ttys102", windowId: "1",
                 windowIndex: 1, tabIndex: 2, isFocusedWindow: true, isActiveTab: true)]
        }
        controller.terminalClicked()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(controller.queue.peek.first?.workflowID, item.id)
        XCTAssertFalse(controller.queue.prominentPeek)
    }

    @MainActor
    func testTerminalNeedsVerifiedOtherTabToPromoteWithinSameApp() async throws {
        for focused in [true, false, nil] as [Bool?] {
            let controller = AttentionController()
            defer { controller.stop() }
            var item = task(waiting: false)
            item.hostApp = nil
            item.terminalApp = .iterm2
            item.terminalTTY = "ttys101"
            var settings = NotchFlowSettings()
            settings.enableWindowAutomation = true
            controller.focusChanged(to: "com.googlecode.iterm2")
            controller.inspectTabs = { app in
                guard let focused else { return [:] }
                return ["ttys101": TerminalWindowTabMeta(terminalApp: app, tty: "ttys101", windowId: "1",
                        windowIndex: 1, tabIndex: 1, isFocusedWindow: true, isActiveTab: focused),
                        "ttys102": TerminalWindowTabMeta(terminalApp: app, tty: "ttys102", windowId: "1",
                        windowIndex: 1, tabIndex: 2, isFocusedWindow: true, isActiveTab: !focused)]
            }
            controller.update([item], settings: settings, expanded: false)
            item.complete(status: .failed, message: nil, now: Date())
            controller.update([item], settings: settings, expanded: false)
            try await Task.sleep(for: .milliseconds(150))
            XCTAssertEqual(controller.queue.peek.isEmpty, focused == true)
            XCTAssertEqual(controller.queue.prominentPeek, focused == false)
            if focused == true {
                controller.inspectTabs = { app in
                    ["ttys101": TerminalWindowTabMeta(terminalApp: app, tty: "ttys101", windowId: "1",
                         windowIndex: 1, tabIndex: 1, isFocusedWindow: true, isActiveTab: false),
                     "ttys102": TerminalWindowTabMeta(terminalApp: app, tty: "ttys102", windowId: "1",
                         windowIndex: 1, tabIndex: 2, isFocusedWindow: true, isActiveTab: true)]
                }
                controller.terminalClicked()
                try await Task.sleep(for: .milliseconds(500))
                XCTAssertTrue(controller.queue.prominentPeek)
            }
            controller.focusChanged(to: "com.apple.Safari")
            XCTAssertTrue(controller.queue.prominentPeek)
        }
    }

    @MainActor
    func testOffscreenProminentLayoutAndResolvedWithdrawal() async throws {
        let store = WorkflowStore(settingsStore: SettingsStore(settings: NotchFlowSettings()) { _ in })
        store.attention.focusChanged(to: "com.apple.Safari")
        _ = store.handle(.start(workflow: .init(id: "job", title: "secret", brand: .codex, hostApp: .orca)))
        _ = store.handle(.activity(workflowId: "job", entryId: "ask", action: "Ask", detail: "private",
                                   status: .waitingForInput, attentionKind: .question))
        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertTrue(store.attention.queue.prominentPeek)
        let event = try XCTUnwrap(store.peek.first)
        let item = try XCTUnwrap(store.primaryWorkflow)
        for physical in [true, false] {
            let metrics = NotchMetrics(hasPhysicalNotch: physical, notchWidth: physical ? 190 : 20,
                                       notchHeight: 36, screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982))
            let size = store.islandSize(in: metrics)
            XCTAssertEqual(size, metrics.prominentSize)
            let view = ProminentPeek(store: store, event: event, workflow: item, metrics: metrics)
                .frame(width: size.width).background(.black)
            let image = try XCTUnwrap(ImageRenderer(content: view).cgImage)
            XCTAssertEqual(image.height, Int(size.height))
            XCTAssertEqual(image.width, Int(size.width))
        }
        _ = store.handle(.activity(workflowId: "job", entryId: "ask", action: "Resume", detail: nil, status: .running))
        XCTAssertFalse(store.attention.queue.prominentPeek)
        XCTAssertTrue(store.peek.isEmpty)
    }
}
