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
            XCTAssertEqual(build.progress, 60) // Half completed plus the engine’s 20% running-step estimate.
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
}
