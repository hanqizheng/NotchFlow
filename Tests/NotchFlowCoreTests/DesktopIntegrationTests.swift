import Foundation
import SQLite3
import XCTest

@testable import NotchFlowApp
@testable import NotchFlowCore

final class DesktopIntegrationTests: XCTestCase {
    private let home = FileManager.default.temporaryDirectory.appendingPathComponent(
        UUID().uuidString)
    private var install: IntegrationInstallContext {
        .init(homeDir: home, hookCommandPath: home.appendingPathComponent("local tools/notchflow").path)
    }
    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: home) }

    private func bridge(
        _ brand: BrandKind, _ payload: [String: Any], desktop: Bool = false,
        parent: HostAppKind? = nil, env: [String: String] = [:], tty: String? = nil
    ) throws -> HookBridgeOutcome {
        let context = HookBridgeContext(
            stateDir: home, homeDir: home, environment: env, terminalTTY: tty,
            parentHost: parent, grokDesktop: desktop)
        return HookBridgeProcessor.process(
            brand: brand, stdinData: try JSONSerialization.data(withJSONObject: payload),
            context: context)
    }

    func testGrokDesktopMergesRepairsAndDisconnectsOnlyItsOwnHooks() throws {
        let adapter = GrokDesktopIntegration()
        let file = try IntegrationFile(adapter.hookConfigPath(in: home))
        try file.writeJSON([
            "version": 1, "other": true,
            "hooks": [
                "stop": [["command": "echo hook-bridge grok-desktop"]],
                "preToolUse": [["command": "check"]],
            ],
        ])
        for _ in 1...2 { _ = try adapter.installIntegration(context: install) }
        XCTAssertTrue(adapter.checkIntegration(context: install).installed)
        func current() throws -> [String: [[String: String]]] {
            try XCTUnwrap(IntegrationFile(file.url.path).json()["hooks"] as? [String: [[String: String]]])
        }
        var rows = try current()
        XCTAssertEqual(rows["stop"]?.count, 2)
        XCTAssertEqual(rows["preToolUse"], [["command": "check"]])
        XCTAssertEqual(
            rows["beforeSubmitPrompt"]?.first?["command"],
            "'\(install.hookCommandPath)' hook-bridge grok-desktop")
        rows["sessionEnd"] = []
        try IntegrationFile(file.url.path).writeJSON(["version": 1, "hooks": rows, "other": true])
        XCTAssertFalse(adapter.checkIntegration(context: install).installed)
        _ = try IntegrationManager.installNative(.grokDesktop, context: install, automatic: true)
        XCTAssertTrue(adapter.checkIntegration(context: install).installed)
        _ = try IntegrationManager.disconnectNative(.grokDesktop, context: install)
        XCTAssertNil(
            try IntegrationManager.installNative(.grokDesktop, context: install, automatic: true))
        XCTAssertEqual(
            try current(),
            [
                "stop": [["command": "echo hook-bridge grok-desktop"]],
                "preToolUse": [["command": "check"]],
            ])
        XCTAssertEqual(try IntegrationFile(file.url.path).json()["other"] as? Bool, true)
    }

    func testGrokRejectsInvalidSchemaAndPreservesBytes() throws {
        let adapter = GrokDesktopIntegration()
        let path = adapter.hookConfigPath(in: home)
        for text in ["{", #"{"version":2}"#, #"{"hooks":{"stop":false}}"#] {
            try IntegrationFile(path).write(Data(text.utf8))
            XCTAssertThrowsError(try adapter.installIntegration(context: install))
            XCTAssertEqual(try IntegrationFile(path).text(), text)
        }
    }

    func testGrokDesktopGenerationsCancellationFailureAndSubagentSafety() throws {
        func run(_ name: String, _ generation: String, _ extra: [String: Any] = [:]) throws
            -> HookBridgeOutcome
        {
            var event = extra
            event["hook_event_name"] = name
            event["conversation_id"] = "abcdef0123456789"
            event["generation_id"] = generation
            return try bridge(.grok, event, desktop: true, parent: .grokBuild)
        }
        let start = try run("beforeSubmitPrompt", "one", ["prompt": "First"])
        XCTAssertEqual(start.stdoutText, "{\"continue\":true}\n")
        guard case .start(let first) = start.requests.first else { return XCTFail() }
        XCTAssertEqual(first.hostApp, .grokBuild)
        XCTAssertTrue(try run("beforeSubmitPrompt", "one").requests.isEmpty)
        guard case .start(let next) = try run("beforeSubmitPrompt", "two").requests.first else {
            return XCTFail()
        }
        XCTAssertEqual(first.title, next.title)
        XCTAssertTrue(try run("stop", "one", ["status": "error"]).requests.isEmpty)
        XCTAssertTrue(
            try run("stop", "two", ["status": "completed", "subagent_id": "child"]).requests.isEmpty)
        XCTAssertEqual(try run("postToolUse", "two", ["tool_name": "Read"]).requests.count, 1)
        XCTAssertEqual(
            try run("stop", "two", ["status": "aborted"]).requests,
            [.cancel(workflowId: first.id, message: nil)])
        XCTAssertTrue(try run("sessionEnd", "two", ["reason": "window_close"]).requests.isEmpty)
        _ = try run("beforeSubmitPrompt", "three")
        XCTAssertEqual(
            try run("stop", "three", ["status": "error"]).requests,
            [.fail(workflowId: first.id, message: nil)])
        _ = try run("beforeSubmitPrompt", "four")
        XCTAssertEqual(
            try run("stop", "four", ["status": "completed"]).requests,
            [.finish(workflowId: first.id, message: nil)])
    }

    func testSharedBundlePathsAndTerminalPrecedence() throws {
        let bundle = "com.todesktop.230313mzl4w4u92"
        for host in [HostAppKind.grokBuild, .cursor] {
            let path = "/Applications/\(host.displayName).app/Contents/MacOS/runtime"
            XCTAssertEqual(HostAppKind.fromApplicationPath(path), host)
            XCTAssertEqual(
                HostAppKind.focusIdentifier(bundle: bundle, path: path), host.focusIdentifiers.first)
        }
        XCTAssertNotEqual(HostAppKind.cursor.focusIdentifiers, HostAppKind.grokBuild.focusIdentifiers)
        XCTAssertFalse(
            HostAppKind.isApplicationExecutable(
                "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"))
        XCTAssertTrue(
            HostAppKind.isApplicationExecutable("/Applications/ChatGPT.app/Contents/MacOS/ChatGPT"))
        let input = ["hook_event_name": "UserPromptSubmit", "thread_id": "cmd"]
        let env = ["__CFBundleIdentifier": "com.openai.codex"]
        XCTAssertNil(try bridge(.codex, input, env: env, tty: "ttys001").host)
        XCTAssertEqual(
            try bridge(.codex, input, env: env.merging(["ORCA_PANE_KEY": "p"]) { _, b in b }).host, .orca)
    }

    @MainActor
    func testChatGPTWorkApprovalFocusDedupResumeCancelAndHostExit() async throws {
        let store = WorkflowStore(settingsStore: SettingsStore(settings: NotchFlowSettings()) { _ in })
        defer { store.attention.stop() }
        store.attention.focusChanged(to: "com.apple.Safari")
        func emit(_ name: String, _ turn: String = "1") throws -> Int {
            let payload = [
                "hook_event_name": name, "thread_id": "work", "turn_id": turn, "tool_use_id": "tool",
                "tool_name": "Shell",
            ]
            let result = try bridge(.codex, payload, parent: .chatgpt)
            for req in result.requests { _ = store.handle(req) }
            return result.requests.count
        }
        XCTAssertEqual(try emit("UserPromptSubmit"), 1)
        XCTAssertEqual(try emit("PermissionRequest"), 1)
        XCTAssertEqual(try emit("PermissionRequest"), 0)
        XCTAssertEqual(store.pending.count, 1)
        XCTAssertEqual(store.activeWorkflows.first?.hostApp, .chatgpt)
        try await Task.sleep(for: .milliseconds(1250))
        XCTAssertTrue(store.attention.queue.prominentPeek)
        store.attention.focusChanged(to: "com.openai.codex")
        XCTAssertFalse(store.attention.queue.prominentPeek)
        XCTAssertEqual(try emit("PostToolUse"), 1)
        XCTAssertTrue(store.pending.isEmpty)
        XCTAssertEqual(store.activeWorkflows.first?.status, .running)
        XCTAssertEqual(try emit("Interrupt"), 1)
        XCTAssertEqual(store.activeWorkflows.first?.status, .cancelled)
        _ = try emit("UserPromptSubmit", "2")
        _ = try emit("PermissionRequest", "2")
        store.hostExited(.grokBuild)
        XCTAssertEqual(store.pending.count, 1)
        store.hostExited(.chatgpt)
        XCTAssertTrue(store.pending.isEmpty)
        XCTAssertTrue(store.activeWorkflows.isEmpty)
    }

    func testAntigravityRoutesByTranscriptAndReadsOnlyCorrespondingDatabase() throws {
        for (folder, host) in [
            ("antigravity", HostAppKind.antigravityApp), ("antigravity-ide", .antigravityIDE),
        ] {
            let id = UUID().uuidString
            let root = home.appendingPathComponent(".gemini/" + folder)
            let result = try bridge(
                .antigravity,
                [
                    "conversationId": id, "hookEventName": "PreInvocation",
                    "transcriptPath": root.path + "/brain/" + id + "/logs/transcript.jsonl",
                ])
            XCTAssertEqual(result.stdoutText, "{}\n")
            guard case .start(let def) = result.requests.first else { return XCTFail() }
            XCTAssertEqual(def.hostApp, host)
            let item = WorkflowState(from: def, now: Date())
            var probe = try XCTUnwrap(AntigravityDesktopProbe(item, home: home))
            XCTAssertNil(probe.change())
            let dir = root.appendingPathComponent("conversations")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open(dir.appendingPathComponent(id + ".db").path, &db), SQLITE_OK)
            defer { sqlite3_close(db) }
            XCTAssertEqual(
                sqlite3_exec(
                    db,
                    "CREATE TABLE steps(idx INTEGER,status INTEGER,metadata BLOB); INSERT INTO steps VALUES(1,9,NULL)",
                    nil, nil, nil), SQLITE_OK)
            guard case .activity(_, _, _, _, .waitingForInput, .permission) = probe.change() else {
                return XCTFail()
            }
            XCTAssertNil(probe.change())
            XCTAssertEqual(
                sqlite3_exec(db, "INSERT INTO steps VALUES(2,1,NULL)", nil, nil, nil), SQLITE_OK)
            guard case .activity(_, _, _, _, .succeeded, _) = probe.change() else { return XCTFail() }
            XCTAssertNil(probe.change())
        }
        let cli = try bridge(
            .antigravity,
            [
                "conversationId": "cli", "hookEventName": "PreInvocation",
                "transcriptPath": home.path + "/.gemini/antigravity-cli/brain/cli/transcript.jsonl",
            ])
        XCTAssertNil(cli.host)
    }

    func testDeepSeekTurnRoutingAndApprovalPairing() throws {
        XCTAssertEqual(BrandKind.detect(fromCommand: "/opt/bin/dsh"), .deepseek)
        func run(_ type: String, _ id: String = "a", turn: Int = 1, outcome: String = "") throws
            -> [IPCRequest]
        {
            try bridge(
                .deepseek,
                [
                    "session": "s", "turn": turn, "type": type, "id": id, "reason": outcome,
                    "outcome": outcome,
                ],
                env: [
                    "DSH_DESKTOP_NODE_EXECUTABLE": "/Applications/DeepSeek Harness.app/Contents/MacOS/runtime"
                ]
            ).requests
        }
        guard case .start(let def) = try run("turn/start").first else { return XCTFail() }
        XCTAssertEqual(def.hostApp, .deepseekHarness)
        guard
            case .activity(_, _, _, _, .waitingForInput, .permission) = try run("approval/asked").first
        else { return XCTFail() }
        XCTAssertTrue(try run("approval/decided", "stale").isEmpty)
        guard
            case .activity(_, _, _, _, .succeeded, _) = try run(
                "approval/decided", outcome: "allowed-once"
            ).first
        else { return XCTFail() }
        guard case .activity(_, _, _, _, .waitingForInput, .question) = try run("question", "q").first
        else { return XCTFail() }
        XCTAssertEqual(try run("answered", "q").count, 1)
        _ = try run("approval/asked", "b")
        XCTAssertEqual(
            try run("approval/decided", "b", outcome: "rejected"),
            [.cancel(workflowId: def.id, message: nil)])
        _ = try run("turn/start", turn: 2)
        XCTAssertTrue(try run("turn/end", outcome: "completed").isEmpty)
        XCTAssertEqual(
            try run("turn/end", turn: 2, outcome: "error"), [.fail(workflowId: def.id, message: nil)])
    }

    func testDeepSeekPluginExecutesInOrderWithoutTranscriptsOrAutoApprovalNoise() throws {
        let plugin = DeepSeekAdapter()
        _ = try plugin.installIntegration(context: install)
        XCTAssertTrue(plugin.checkIntegration(context: install).installed)
        let executable = home.appendingPathComponent(".local/bin/notchflow")
        try FileManager.default.createDirectory(
            at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\ncat >> \"$HOME/events\"\necho >> \"$HOME/events\"\n".utf8).write(
            to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let node = Process()
        node.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        node.environment = [
            "PATH": ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin",
            "HOME": home.path, "PLUGIN": plugin.hookConfigPath(in: home),
        ]
        node.arguments = [
            "node", "--input-type=module", "-e",
            """
            const {apply} = await import(process.env.PLUGIN)
            const callbacks = {}
            apply({on:(name, fn) => callbacks[name] = fn})
            const s = {header:{id:'s',cwd:'/tmp'}}
            const emit = (type, data) => callbacks['session/event'](s, {type, data})
            callbacks['session/event']({header:{parentSession:'s'}}, {type:'turn/start',data:{turn:3}})
            emit('turn/start',{turn:1})
            emit('approval/asked',{id:'auto'})
            emit('approval/decided',{id:'auto',outcome:'allowed-once'})
            emit('approval/asked',{id:'ask'})
            await new Promise(r => setTimeout(r, 700))
            emit('approval/decided',{id:'ask',outcome:'allowed-once'})
            emit('tool/call',{name:'ask_user_question',arguments:'secret',callId:'q'})
            emit('tool/result',{message:{toolCallId:'q',content:'secret'}})
            callbacks['session/disposed'](s)
            """,
        ]
        try node.run()
        node.waitUntilExit()
        if node.terminationStatus == 127 { throw XCTSkip("Node.js required") }
        XCTAssertEqual(node.terminationStatus, 0)
        let raw = try String(contentsOf: home.appendingPathComponent("events"), encoding: .utf8)
        XCTAssertFalse(raw.contains("secret"))
        XCTAssertFalse(raw.contains("auto"))
        let events = try raw.split(separator: "\n").map {
            (try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])?["type"] as? String
        }
        XCTAssertEqual(
            events,
            ["turn/start", "approval/asked", "approval/decided", "question", "answered", "turn/end"])
        _ = try plugin.uninstallIntegration(context: install)
        XCTAssertFalse(plugin.checkIntegration(context: install).installed)
    }

    func testPrivateApprovalResolutionAndLateDecline() throws {
        func send(_ type: String, _ id: String, _ outcome: String = "") throws -> [IPCRequest] {
            try bridge(
                .deepseek, ["session": "private", "turn": 3, "type": type, "id": id, "outcome": outcome],
                env: ["NOTCHFLOW_PRIVATE": "1"]
            ).requests
        }
        _ = try send("turn/start", "")
        _ = try send("approval/asked", "new")
        XCTAssertTrue(try send("approval/decided", "old", "rejected").isEmpty)
        XCTAssertEqual(try send("approval/decided", "new", "allowed-once").count, 1)
        XCTAssertTrue(try send("approval/decided", "new", "rejected").isEmpty)
    }

    func testReceiptsAreMetadataOnlyAndSeparateLocalFromWork() throws {
        XCTAssertTrue(HookReceipt.read(in: home).isEmpty)
        HookReceipt.record(.codex, host: nil, in: home)
        HookReceipt.record(.codex, host: .chatgpt, in: home)
        HookReceipt.record(.codex, host: .chatgpt, in: home)
        XCTAssertEqual(HookReceipt.read(in: home).count, 2)
        XCTAssertTrue(
            HookReceipt.summary(HookReceipt.read(in: home), chinese: true).contains("ChatGPT"))
        for url in try FileManager.default.contentsOfDirectory(
            at: home, includingPropertiesForKeys: nil)
        {
            XCTAssertEqual(try Data(contentsOf: url).count, 0)
        }
    }
}
