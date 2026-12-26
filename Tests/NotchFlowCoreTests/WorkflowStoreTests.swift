import XCTest
import NotchFlowCore
@testable import NotchFlowApp

final class WorkflowStoreTests: XCTestCase {
    @MainActor
    func testHotKeyRegistrationFailureReportsTheAffectedBinding() async {
        let manager = GlobalHotKeyManager()
        var failures: [GlobalHotKeyManager.Action: String] = [:]
        manager.onRegistrationResult = { failures[$0] = $1 }
        let jump = ShortcutBinding.defaultJumpToTerminal
        manager.handleRegistration(action: .jumpToTerminal, binding: jump, ref: nil) {
            XCTFail("A failed binding should never trigger")
        }
        XCTAssertEqual(failures, [.jumpToTerminal: jump.displayLabel])
    }

    @MainActor
    func testHistoryChangeReachesExistingStore() async {
        var saved: Int?
        let settings = SettingsStore(settings: NotchFlowSettings()) { saved = $0.maxHistoryCount }
        let store = WorkflowStore(settingsStore: settings)
        for id in ["1", "2", "3"] {
            _ = store.handle(.start(workflow: WorkflowDefinition(id: id, title: id, mode: .structured)))
            store.dismiss(workflowId: id)
        }
        settings.maxHistoryCount = 1
        XCTAssertEqual(saved, 1)
        XCTAssertEqual(store.engine.maxHistoryCount, 1)
        XCTAssertEqual(store.recentHistory.map(\.id), ["3"])
    }

    @MainActor
    func testCompactJumpAndExpansionAgreeAfterSelectionAndNewStart() async {
        let settings = SettingsStore(settings: NotchFlowSettings()) { _ in }
        let store = WorkflowStore(settingsStore: settings)
        let host = WorkflowDefinition(id: "a", title: "a", brand: .claude, mode: .activity, hostApp: .orca)
        _ = store.handle(.start(workflow: host))
        _ = store.handle(.activity(workflowId: "a", entryId: nil, action: "Allow", detail: nil,
                                   status: .waitingForInput, attentionKind: .permission))
        _ = store.handle(.start(workflow: WorkflowDefinition(id: "b", title: "b", mode: .structured)))
        XCTAssertEqual(store.presentationState, .compact)
        XCTAssertEqual(store.primaryWorkflow?.id, "a")
        XCTAssertEqual(store.jumpTarget?.id, "a")
        store.toggleExpandedViaShortcut()
        XCTAssertEqual(store.presentationState, .expanded)
        XCTAssertEqual(store.selectedWorkflowId, "a")
        store.select(workflowId: "b")
        XCTAssertEqual(store.primaryWorkflow?.id, "b")
        XCTAssertNil(store.jumpTarget, "An unfocusable selection must never jump to another host")
        store.collapse()
        XCTAssertEqual(store.primaryWorkflow?.id, "a")
        XCTAssertEqual(store.jumpTarget?.id, store.compactRows.first?.id)
        store.toggleExpanded()
        XCTAssertEqual(store.selectedWorkflowId, "a")
        store.collapse()
        _ = store.handle(.activity(workflowId: "a", entryId: nil, action: "Approved", detail: nil, status: .succeeded))
        XCTAssertEqual(store.primaryWorkflow?.id, "b")
        XCTAssertNil(store.jumpTarget)
    }
}
