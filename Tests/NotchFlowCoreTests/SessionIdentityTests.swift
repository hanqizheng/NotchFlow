import Foundation
import XCTest
@testable import NotchFlowCore

final class SessionIdentityTests: XCTestCase {
    private let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let now = Date()

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: home)
    }

    private func context(_ tty: String, claimed: Set<String> = []) -> AgentProcessObservationContext {
        AgentProcessObservationContext(
            pid: tty == "ttys001" ? 101 : 102, startTime: now.addingTimeInterval(-60),
            cwd: home.standardizedFileURL.path, terminalTTY: tty, claimedWorkflowIds: claimed,
            homeDir: home, stateDir: home, now: now
        )
    }

    func testHookTTYWinsOverNewerSameDirectoryCache() throws {
        for brand in [BrandKind.codex, .antigravity] {
            let adapter = try XCTUnwrap(AgentAdapterRegistry.adapter(for: brand))
            for (session, tty) in [("older", "ttys001"), ("newer", "ttys002")] {
                let payload = ["thread_id": session, "conversationId": session, "hook_event_name": "PreToolUse"]
                let result = HookBridgeProcessor.process(
                    brand: brand,
                    stdinData: try JSONSerialization.data(withJSONObject: payload),
                    context: HookBridgeContext(stateDir: home, homeDir: home, currentDirectoryPath: home.path,
                                               environment: [:], terminalTTY: tty, now: now)
                )
                XCTAssertFalse(result.requests.isEmpty)
                let url = HookBridgeProcessor.stateURL(for: "\(brand.rawValue)-\(session)", in: home)
                try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(session == "older" ? -10 : 0)],
                                                      ofItemAtPath: url.path)
            }
            let first = adapter.observeTab(context: context("ttys001"))
            let second = adapter.observeTab(context: context("ttys002"))
            XCTAssertEqual(first.workflowId, "\(brand.rawValue)-older")
            XCTAssertEqual(second.workflowId, "\(brand.rawValue)-newer")
            XCTAssertNil(adapter.observeTab(context: context("ttys003")).workflowId)
        }
    }

    func testLegacyCacheCanOnlyBeClaimedOncePerScan() throws {
        for brand in [BrandKind.codex, .antigravity] {
            let adapter = try XCTUnwrap(AgentAdapterRegistry.adapter(for: brand))
            func save(_ id: String, host: HostAppKind? = nil) {
                let key = "\(brand.rawValue)-\(id)"
                let state = HookBridgeSessionState(workflowId: key, started: true, initialTitle: id,
                                                   workspaceRoot: home.standardizedFileURL.path, hostApp: host)
                HookBridgeProcessor.saveState(state, for: key, in: home)
            }
            save("one")
            save("host", host: .orca)
            let first = adapter.observeTab(context: context("ttys001"))
            let id = try XCTUnwrap(first.workflowId)
            XCTAssertEqual(id, "\(brand.rawValue)-one")
            let unmatched = adapter.observeTab(context: context("ttys002", claimed: [id]))
            XCTAssertNil(unmatched.workflowId)
            XCTAssertNil(unmatched.title)
            save("two")
            XCTAssertEqual(adapter.observeTab(context: context("ttys002", claimed: [id])).title, "two")
        }
    }

    func testSamePrefixTerminalSessionsKeepDistinctIDsAcrossTurnsAndLegacyIDsSurvive() throws {
        func start(_ session: String, tty: String) throws -> String {
            let payload = ["thread_id": session, "hook_event_name": "UserPromptSubmit"]
            let result = HookBridgeProcessor.process(
                brand: .codex, stdinData: try JSONSerialization.data(withJSONObject: payload),
                context: HookBridgeContext(stateDir: home, homeDir: home, currentDirectoryPath: home.path,
                                           environment: [:], terminalTTY: tty, now: now)
            )
            guard case .start(let definition) = result.requests.first else {
                XCTFail("Missing start")
                return ""
            }
            return definition.id
        }
        let prefix = "01a12f6e-6325-7d"
        let first = try start(prefix + "-a", tty: "ttys001")
        let second = try start(prefix + "-b", tty: "ttys002")
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(try start(prefix + "-a", tty: "ttys001"), first)
        XCTAssertEqual(CodexAdapter().observeTab(context: context("ttys002")).workflowId, second)
        HookBridgeProcessor.saveState(HookBridgeSessionState(workflowId: "codex-\(prefix)"),
                                      for: "codex-\(prefix)-legacy", in: home)
        XCTAssertEqual(try start(prefix + "-legacy", tty: "ttys003"), "codex-\(prefix)")
    }

    func testClaudeIdleOnlyClearsWaitingWhenNewerThanTheHook() throws {
        let sid = "claude-long-session-id"
        let dir = home.appendingPathComponent(".claude/sessions")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func observe(_ offset: Double) throws -> AgentTabObservation {
            let metadata: [String: Any] = ["pid": 101, "sessionId": sid, "status": "idle",
                                           "statusUpdatedAt": now.timeIntervalSince1970 + offset]
            try JSONSerialization.data(withJSONObject: metadata).write(to: dir.appendingPathComponent("101.json"))
            return ClaudeAdapter().observeTab(context: context("ttys001"))
        }
        let data = try JSONSerialization.data(withJSONObject: ["session_id": sid, "hook_event_name": "PermissionRequest"])
        let ctx = HookBridgeContext(stateDir: home, homeDir: home, currentDirectoryPath: home.path,
                                    environment: [:], terminalTTY: "ttys001", now: now)
        _ = HookBridgeProcessor.process(brand: .claude, stdinData: data, context: ctx)
        let waiting = try observe(-2)
        XCTAssertEqual(waiting.workflowId, "claude-\(sid)")
        guard case .waiting(.permission, _, _) = waiting.liveSignal else { return XCTFail("expected permission") }
        let settled = try observe(2)
        XCTAssertFalse(settled.isActivelyExecuting)
        XCTAssertEqual(settled.terminalStatus, .cancelled)
    }

    func testLongAndEscapedPiSessionIDsDoNotShareCacheOrTTY() throws {
        let prefix = String(repeating: "a", count: 64)
        for (n, session) in [prefix + "1", prefix + "2", "x/y", "x_y"].enumerated() {
            let tty = "ttys00\(n)"
            let data = try JSONSerialization.data(withJSONObject: [
                "session_id": session, "hook_event_name": "UserPromptSubmit", "prompt": "prompt-\(n)"
            ])
            let ctx = HookBridgeContext(stateDir: home, homeDir: home, currentDirectoryPath: home.path,
                                        environment: [:], terminalTTY: tty, now: now)
            _ = HookBridgeProcessor.process(brand: .pi, stdinData: data, context: ctx)
        }
        for (n, session) in [prefix + "1", prefix + "2", "x/y", "x_y"].enumerated() {
            let obs = PiAdapter().observeTab(context: context("ttys00\(n)"))
            XCTAssertEqual(obs.workflowId, "pi-\(session)")
            XCTAssertEqual(obs.title, "prompt-\(n)")
        }
    }

    func testRepeatedWindowSnapshotDoesNotCrashOrOverwriteFirstTTY() {
        func tab(_ id: String, _ tty: String) -> DiscoveredTerminalTab {
            DiscoveredTerminalTab(workflowId: id, tty: tty, pid: 123, brand: .codex, title: id,
                                  subtitle: nil, currentAction: "Read", currentDetail: nil, isActivelyExecuting: true,
                                  windowId: "window-\(tty)", startedAt: now)
        }
        var engine = WorkflowEngine()
        let tabs = [tab("codex-a", "ttys001"), tab("codex-a", "ttys002"), tab("codex-b", "ttys003")]
        let result = engine.reconcileDiscoveredTabs(tabs, policy: TerminalVisibilityPolicy())
        XCTAssertEqual(result.added, 2)
        XCTAssertEqual(engine.activeWorkflows.map(\.id), ["codex-a", "codex-b"])
        XCTAssertEqual(engine.activeWorkflows.first?.terminalTTY, "ttys001")
        XCTAssertEqual(engine.activeWorkflows.first?.terminalWindowId, "window-ttys001")
        XCTAssertEqual(engine.reconcileDiscoveredTabs(tabs, policy: TerminalVisibilityPolicy()).added, 0)
    }
}
