import SwiftUI
import XCTest
@testable import NotchFlowApp
@testable import NotchFlowCore

final class SingleSurfaceTests: XCTestCase {
    // Guard both SwiftUI presentation APIs and native AppKit popup entry points.
    // Settings and the system menu bar are intentionally separate surfaces.
    func testIslandCannotPresentMenusPopoversOrNavigationStacks() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/NotchFlowApp")
        let forbidden = try NSRegularExpression(
            pattern: #"\b(?:Menu|MenuButton|NSMenu|NSPopover|NSPopUpButton|NavigationStack|NavigationSplitView|NavigationLink|NavigationView)\b|\.\s*(?:popover|contextMenu|confirmationDialog|sheet|alert|help|navigationDestination)\s*[(\{]"#
        )
        for folder in ["UI", "Window"] {
            let files = try XCTUnwrap(FileManager.default.enumerator(at: root.appendingPathComponent(folder),
                                                                     includingPropertiesForKeys: nil))
            var count = 0
            for case let file as URL in files where file.pathExtension == "swift" {
                count += 1
                let source = try String(contentsOf: file, encoding: .utf8)
                let code = source.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                    .joined(separator: "\n")
                let match = forbidden.firstMatch(in: code, range: NSRange(code.startIndex..., in: code))
                XCTAssertNil(match, "\(file.lastPathComponent) must keep all island controls inline")
            }
            XCTAssertGreaterThan(count, 0)
        }
    }

    @MainActor
    func testSelectingRowsKeepsProgressAndChildCountsInline() async throws {
        for language in AppLanguage.allCases {
            let store = WorkflowStore(settingsStore: SettingsStore(settings: NotchFlowSettings(language: language)) { _ in })
            defer { store.attention.stop() }
            let metrics = NotchMetrics(hasPhysicalNotch: true, notchWidth: 186, notchHeight: 34,
                                       screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900))
            _ = store.handle(.start(workflow: .init(id: "build", title: "Build", mode: .structured, steps: [
                .init(id: "one", title: "Compile", status: .succeeded),
                .init(id: "two", title: "Test", status: .running)
            ])))
            _ = store.handle(.start(workflow: .init(id: "agent", title: "Review", brand: .codex, mode: .activity)))
            _ = store.handle(.subagent(workflowId: "agent", subagentId: "child", agentType: "reviewer",
                                        label: "Check tests", action: "Read", detail: nil, status: .running))
            store.openQueue()
            let size = store.islandSize(in: metrics)
            let rows = store.overview.sections.flatMap(\.rows)
            XCTAssertEqual(rows.count, 2)
            XCTAssertEqual(store.overview.contentHeight, 2 * NotchMetrics.pendingRowHeight)
            let agent = try XCTUnwrap(rows.first { $0.id == "agent" })
            XCTAssertTrue(agent.summary(.standard, language: language).contains("1"))
            let build = try XCTUnwrap(rows.first { $0.id == "build" })
            XCTAssertNil(build.progress)
            XCTAssertEqual(build.item.overallProgress, 0.5)
            XCTAssertEqual(build.compactText(count: 1, at: build.since, language: language), "2/2")
            XCTAssertEqual(build.summary(.minimal, language: language), "2/2")
            XCTAssertEqual(build.summary(.standard, language: language), "2/2")
            XCTAssertEqual(build.summary(.detailed, language: language), "2/2 · Test")
            for id in ["agent", "build"] {
                store.focusRow(id)
                XCTAssertEqual(store.focusedRowID, id)
                XCTAssertEqual(store.overview.sections.flatMap(\.rows).map(\.id), rows.map(\.id))
                XCTAssertEqual(store.islandSize(in: metrics), size)
                let view = WorkOverviewView(store: store, metrics: metrics)
                    .frame(width: size.width - metrics.expandedEarRadius * 2)
                let image = try XCTUnwrap(ImageRenderer(content: view).cgImage)
                XCTAssertEqual(image.height, Int(size.height))
            }
            store.collapse()
            XCTAssertNil(store.focusedRowID)
        }
    }

    func testWorkflowProgressRequiresMeasurementsFromEveryActiveStep() throws {
        var engine = WorkflowEngine()
        engine.start(.init(id: "job", title: "Build", steps: [
            .init(id: "a", title: "Compile", weight: 1, status: .succeeded),
            .init(id: "b", title: "Tests", weight: 2, status: .running, progress: 0.5),
            .init(id: "c", title: "Permission", weight: 1, status: .waitingForInput)
        ]))
        func current() throws -> WorkOverview.Row {
            try XCTUnwrap(WorkOverview(active: engine.activeWorkflows, queue: .init(), byProject: false, language: .en).first)
        }
        let waiting = try current()
        XCTAssertEqual(waiting.stepPosition, "3/3")
        XCTAssertNil(waiting.progress)
        XCTAssertEqual(waiting.summary(.minimal, language: .en), "3/3")
        _ = engine.updateStep(workflowId: "job", stepId: "c", status: .running, progress: 0)
        let measured = try current()
        XCTAssertEqual(measured.progress, 50)
        XCTAssertEqual(measured.compactText(count: 1, at: measured.since, language: .en), "50%")
        _ = engine.complete(workflowId: "job", status: .succeeded)
        XCTAssertNil(try current().progress)
        XCTAssertNil(try current().stepPosition)
    }

    @MainActor
    func testOutputCannotReorderRunningRowsAndVoiceOverOmitsTaskText() async throws {
        let time = Date(timeIntervalSince1970: 1_700_000_000)
        var engine = WorkflowEngine()
        for id in ["a", "c", "b"] {
            let start = id == "a" ? time : time.addingTimeInterval(1)
            engine.start(.init(id: id, title: "Private title", subtitle: "Private project", brand: .codex), now: start)
        }
        let overview = { (items: [WorkflowState]) in
            WorkOverview(active: items, queue: .init(), byProject: false, language: .en)
        }
        XCTAssertEqual(overview(engine.activeWorkflows).rows.map(\.id), ["b", "c", "a"])
        _ = engine.recordActivity(workflowId: "a", action: "Private command", now: time.addingTimeInterval(2))
        let current = overview(engine.activeWorkflows)
        XCTAssertEqual(current.rows.map(\.id), ["b", "c", "a"])
        let label = CompactIslandView(rows: current.compact, notchWidth: 180, wingWidth: 94, language: .en).accessibilitySummary
        XCTAssertTrue(label.contains("3 running"))
        XCTAssertTrue(label.contains(BrandKind.codex.displayName))
        XCTAssertFalse(label.contains("Private"))
    }

    @MainActor
    func testClearFinishedPreservesSnoozedRequestsAndRunningWork() async throws {
        let store = WorkflowStore(settingsStore: SettingsStore(settings: NotchFlowSettings()) { _ in })
        defer { store.attention.stop() }
        for id in ["running", "waiting", "done", "failure", "cancelled"] {
            _ = store.handle(.start(workflow: .init(id: id, title: id, brand: .codex, mode: .activity)))
        }
        _ = store.handle(.activity(workflowId: "waiting", entryId: "p", action: "Ask", detail: nil,
                                   status: .waitingForInput, attentionKind: .question))
        let request = try XCTUnwrap(store.pending.first?.id)
        store.attention.snooze(request, minutes: 5)
        _ = store.handle(.finish(workflowId: "done", message: nil))
        _ = store.handle(.fail(workflowId: "failure", message: nil))
        _ = store.handle(.cancel(workflowId: "cancelled", message: nil))
        store.openQueue()
        let counts = store.overview.counts
        XCTAssertEqual(counts.waiting, 1)
        XCTAssertEqual(counts.running, 1)
        XCTAssertEqual(counts.failed, 1)
        XCTAssertEqual(counts.finished, 3)
        store.dismissCompleted()
        XCTAssertEqual(store.overview.counts.finished, 0)
        XCTAssertEqual(Set(store.overview.rows.map(\.id)), ["running", "waiting"])
        XCTAssertNotNil(store.overview.rows.first(where: { $0.id == "waiting" })?.event?.snoozedUntil)
        XCTAssertTrue(store.isExpanded)
    }
}
