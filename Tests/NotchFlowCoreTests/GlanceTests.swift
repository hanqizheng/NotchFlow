import SwiftUI
import XCTest
@testable import NotchFlowApp
@testable import NotchFlowCore

final class GlanceTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ seconds: Double) -> Date { base.addingTimeInterval(seconds) }

    private func task(_ id: String) -> WorkflowState {
        WorkflowState(from: .init(id: id, title: "Private chat", subtitle: "Project", brand: .codex,
                                  mode: .activity, currentAction: "Read", hostApp: .orca), now: base)
    }

    private func wait(_ id: String, at seconds: Double) -> WorkflowState {
        var item = task(id)
        item.recordActivity(entryId: "auth", action: "Bash", detail: "swift test --filter PrivateTests",
                            status: .waitingForInput, attentionKind: .permission, now: at(seconds))
        return item
    }

    func testTerminalOwnerLookupRespectsEnabledAppsAndHelperNames() {
        let cases: [(String, TerminalAppKind)] = [
            ("iTermServer-3.7", .iterm2), ("Terminal", .appleTerminal), ("ghostty-helper", .ghostty),
            ("wezterm-gui", .wezterm), ("kitty", .kitty), ("Stable", .warp), ("warp-preview", .warp)
        ]
        for (name, app) in cases {
            let nodes: [TerminalSessionDiscovery.ProcessTreeNode] = [
                .init(pid: 5, ppid: 1, ttyDev: -1, comm: name), .init(pid: 10, ppid: 5, ttyDev: 6, comm: "zsh")
            ]
            XCTAssertEqual(TerminalSessionDiscovery.resolveOwnerTerminal(pid: 10, ttyDev: 6, nodes: nodes), app)
            let others = Set(TerminalAppKind.allCases).subtracting([app])
            XCTAssertNil(TerminalSessionDiscovery.resolveOwnerTerminal(pid: 10, ttyDev: 6, nodes: nodes, enabledTerminals: others))
        }
    }

    func testWaitAgeStartsAtRequestAndResetsOnReplacement() throws {
        var queue = AttentionQueue()
        var item = wait("one", at: 600)
        queue.reconcile([item], now: at(600))
        queue.reconcile([item], now: at(645))
        func row(_ time: Double) throws -> WorkOverview.Row {
            try XCTUnwrap(WorkOverview(active: [item], queue: queue, byProject: false, language: .en, now: at(time)).first)
        }
        let first = try row(645)
        XCTAssertEqual(first.compactText(count: 1, at: at(645), language: .zhHans), "待授权 45s")
        XCTAssertEqual(first.compactText(count: 1, at: at(660), language: .zhHans), "待授权 1m")
        XCTAssertEqual(first.compactText(count: 1, at: at(900), language: .zhHans), "待授权 5m")
        item.recordActivity(entryId: "new", action: "Ask", detail: nil, status: .waitingForInput,
                            attentionKind: .question, now: at(920))
        queue.reconcile([item], now: at(920))
        XCTAssertEqual(try row(922).compactText(count: 1, at: at(922), language: .zhHans), "待回答 2s")
    }

    func testPassiveResultDoesNotReplaceUnresolvedDecision() throws {
        var queue = AttentionQueue()
        let request = wait("a", at: 0)
        var result = task("b")
        queue.reconcile([request, result], now: base)
        queue.advance(now: at(1), preferences: .init())
        queue.advance(now: at(7), preferences: .init())
        result.complete(status: .succeeded, message: nil, now: at(8))
        queue.reconcile([request, result], now: at(8))
        queue.advance(now: at(8), preferences: .init())
        XCTAssertTrue(queue.peek.isEmpty)
        XCTAssertEqual(queue.pending.first?.workflowID, "a")
        queue.reconcile([result], now: at(9))
        queue.advance(now: at(9), preferences: .init())
        XCTAssertEqual(queue.peek.first?.workflowID, "b")
    }

    @MainActor
    func testChildFailuresAndRunningChildrenShareOneRow() async throws {
        let store = WorkflowStore(settingsStore: SettingsStore(settings: NotchFlowSettings()) { _ in })
        defer { store.attention.stop() }
        _ = store.handle(.start(workflow: .init(id: "parent", title: "Private", brand: .codex)))
        for index in 0..<6 {
            _ = store.handle(.subagent(workflowId: "parent", subagentId: "child-\(index)", agentType: "reader",
                                       label: "Private work", action: "Read", detail: nil, status: .running))
        }
        _ = store.handle(.subagent(workflowId: "parent", subagentId: "child-0", agentType: "reader",
                                   label: nil, action: nil, detail: nil, status: .failed))
        let row = try XCTUnwrap(store.overview.first)
        XCTAssertEqual(row.summary(.standard, language: .zhHans), "1 个子任务失败 · 5 个子任务运行中")
        XCTAssertTrue(row.summary(.minimal, language: .zhHans).isEmpty)
        XCTAssertEqual(store.overview.contentHeight, NotchMetrics.pendingRowHeight)
    }

    func testMinuteBoundariesAvoidSecondTicksAfterFirstMinute() {
        let waiting = GlanceSchedule(since: base, waiting: true)
        XCTAssertEqual(Array(waiting.entries(from: at(58), mode: .normal).prefix(5)),
                       [at(58), at(59), at(60), at(120), at(180)])
        let normal = GlanceSchedule(since: base, waiting: false)
        XCTAssertEqual(Array(normal.entries(from: at(10), mode: .normal).prefix(3)), [at(10), at(60), at(120)])
    }

    func testPriorityCountsQuietClockAndExpiryOfRetainedResults() throws {
        var queue = AttentionQueue()
        var fail = task("failure"), done = task("done")
        let quiet = task("quiet")
        queue.reconcile([quiet, done, fail], now: at(0), monitorProgress: true)
        fail.complete(status: .failed, message: nil, now: at(310))
        done.complete(status: .succeeded, message: nil, now: at(310))
        let items = [task("running"), quiet, done, fail, wait("a", at: 310), wait("b", at: 310)]
        queue.reconcile(items, now: at(310), monitorProgress: true)
        func overview(_ time: Double) -> WorkOverview {
            WorkOverview(active: items, queue: queue, byProject: false, language: .en, now: at(time))
        }
        let view = overview(312)
        XCTAssertEqual(view.rows.map(\.group), [.waiting, .waiting, .failure, .completion, .concern, .running])
        XCTAssertEqual(view.compact.map(\.id), ["a", "b"])
        XCTAssertEqual(view.first?.compactText(count: 2, at: at(312), language: .zhHans), "2 待处理")
        XCTAssertEqual(view.rows[2].age(at: at(312), language: .zhHans), "刚刚")
        XCTAssertEqual(view.rows[3].age(at: at(371), language: .en), "1m ago")
        XCTAssertEqual(view.rows[4].age(at: at(312), language: .en), "5m")
        queue.snooze(try XCTUnwrap(queue.pending.first).id, until: at(500))
        queue.setPolicy(.muted, for: "b")
        XCTAssertEqual(overview(312).compact.first?.group, .failure)
        XCTAssertEqual(overview(325).compact.first?.group, .concern)
        let retained = WorkOverview(active: [fail, done], queue: queue, byProject: false, language: .en, now: at(325))
        XCTAssertTrue(retained.compact.isEmpty)
    }

    func testPrivacyMigrationAndRoundTrip() throws {
        let decoder = JSONDecoder()
        XCTAssertEqual(NotchFlowSettings().attention.privacy, .standard)
        for (json, expected) in [(#"{}"#, IslandPrivacy.minimal),
                                 (#"{"attention":{"showDetails":false}}"#, .minimal),
                                 (#"{"attention":{"showDetails":true}}"#, .detailed),
                                 (#"{"attention":{"privacy":"standard","showDetails":true}}"#, .standard)] {
            let saved = try decoder.decode(NotchFlowSettings.self, from: Data(json.utf8))
            XCTAssertEqual(saved.attention.privacy, expected)
            let data = try JSONEncoder().encode(saved)
            XCTAssertEqual(try decoder.decode(NotchFlowSettings.self, from: data).attention.privacy, expected)
        }
    }

    func testPrivacyAppliesToGroupingIdentityAndActionCategories() throws {
        var queue = AttentionQueue()
        let item = wait("a", at: 0)
        queue.reconcile([item], now: base)
        let view = WorkOverview(active: [item], queue: queue, byProject: true, language: .en, privacy: .minimal, now: base)
        let row = try XCTUnwrap(view.first)
        XCTAssertEqual(view.sections.first?.id, "")
        XCTAssertEqual(item.glanceIdentity(.minimal), item.hostApp?.displayName)
        XCTAssertEqual(row.summary(.minimal, language: .en), "")
        XCTAssertEqual(item.glanceIdentity(.standard), "Project")
        XCTAssertEqual(row.summary(.standard, language: .en), "Run tests · \(HostAppKind.orca.displayName)")
        XCTAssertTrue(row.summary(.detailed, language: .en).contains("PrivateTests"))
        XCTAssertTrue(item.glanceIdentity(.detailed).contains("Private chat"))
        var other = item
        other.currentAction = "Read the private command"
        XCTAssertNil(other.actionCategory(.zhHans))
        other.currentAction = "Bash"
        other.currentDetail = "echo swift test"
        XCTAssertEqual(other.actionCategory(.zhHans), "执行命令")
        other.currentDetail = "swift build -c release"
        XCTAssertEqual(other.actionCategory(.zhHans), "构建项目")
        for noise in ["ttys002", NSUserName(), "echo $HOME", "token=private", "Codex-secret/ttys001"] {
            other.subtitle = noise
            XCTAssertNil(other.projectName)
        }
        XCTAssertNil(other.excerpt("curl -H Authorization: Bearer abc"))
        XCTAssertNil(other.excerpt("cd ~/private"))
    }

    func testSessionNumbersSurviveReorderingAndRemoval() {
        var numbers = SessionNumbers()
        let a = task("a"), b = task("b")
        numbers.update([b, a], privacy: .standard)
        XCTAssertNil(numbers.number("a"))
        XCTAssertEqual(numbers.number("b"), 2)
        numbers.update([b, task("c")], privacy: .standard)
        XCTAssertEqual(numbers.number("b"), 2)
        XCTAssertEqual(numbers.number("c"), 3)
    }

    @MainActor
    func testMultipleBackgroundRequestsRenderAndVisitTheCorrectSession() async throws {
        let store = WorkflowStore(settingsStore: SettingsStore(settings: NotchFlowSettings()) { _ in })
        defer { store.attention.stop() }
        for id in ["a", "b", "c"] {
            _ = store.handle(.start(workflow: .init(id: id, title: "Private", subtitle: "Project", brand: .codex)))
            _ = store.handle(.activity(workflowId: id, entryId: id, action: "Ask", detail: "Private question",
                                       status: .waitingForInput, attentionKind: .question))
        }
        try await Task.sleep(for: .milliseconds(1250))
        XCTAssertEqual(store.peek.count, 3)
        let first = try XCTUnwrap(store.peek.first)
        let second = try XCTUnwrap(store.peek.dropFirst().first)
        let item = try XCTUnwrap(store.workflow(first.workflowID))
        let metrics = NotchMetrics(hasPhysicalNotch: true, notchWidth: 188, notchHeight: 34,
                                   screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        for privacy in IslandPrivacy.allCases {
            store.settingsStore.attention.privacy = privacy
            let view = ProminentPeek(store: store, event: first, workflow: item, metrics: metrics)
                .frame(width: metrics.prominentSize.width)
            let image = try XCTUnwrap(ImageRenderer(content: view).cgImage)
            XCTAssertEqual(image.height, Int(metrics.prominentSize.height))
        }
        store.visit(second)
        XCTAssertEqual(store.focusedRowID, second.workflowID)
        XCTAssertEqual(store.pending.filter(\.seen).map(\.id), [second.id])
        XCTAssertEqual(store.pending.count, 3)
    }
}
