import Foundation
import XCTest
@testable import NotchFlowCore

final class HookBridgeFixtureTests: XCTestCase {
    private var tmpRoot: URL!
    private var stateDir: URL!
    private var homeDir: URL!

    override func setUpWithError() throws {
        tmpRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("notchflow-hook-tests-\(UUID().uuidString)")
        stateDir = tmpRoot.appendingPathComponent("agent-sessions")
        homeDir = tmpRoot.appendingPathComponent("home")
        try FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: homeDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tmpRoot {
            try? FileManager.default.removeItem(at: tmpRoot)
        }
    }

    private func makeContext(
        env: [String: String] = [:],
        cwd: String = "/tmp/demo-project",
        now: Date = Date(timeIntervalSince1970: 1_750_000_000)
    ) -> HookBridgeContext {
        HookBridgeContext(
            stateDir: stateDir,
            homeDir: homeDir,
            currentDirectoryPath: cwd,
            environment: env,
            now: now
        )
    }

    private func feed(
        brand: BrandKind,
        _ payload: [String: Any],
        env: [String: String] = [:],
        now: Date = Date(timeIntervalSince1970: 1_750_000_000)
    ) throws -> HookBridgeOutcome {
        let data = try JSONSerialization.data(withJSONObject: payload)
        return HookBridgeProcessor.process(
            brand: brand,
            stdinData: data,
            context: makeContext(env: env, now: now)
        )
    }

    // MARK: - 1. Grok Build Fixtures

    func testGrokLifecycleToolsAttentionAndStalePromptId() throws {
        let sid = "grok-sess-1234567890"
        let t0 = Date(timeIntervalSince1970: 1_750_000_000)

        // Native session title in ~/.grok/agent-host/sessions/<sid>/meta.json
        let grokMetaDir = homeDir.appendingPathComponent(".grok/agent-host/sessions/\(sid)")
        try FileManager.default.createDirectory(at: grokMetaDir, withIntermediateDirectories: true)
        try #"{"title":"优化 HookBridge 架构"}"#.write(
            to: grokMetaDir.appendingPathComponent("meta.json"),
            atomically: true,
            encoding: .utf8
        )

        // Turn 1 start
        let startOut = try feed(brand: .grok, [
            "hookEventName": "UserPromptSubmit",
            "sessionId": sid,
            "promptId": "p-1",
            "workspaceRoot": "/tmp/NotchFlow",
            "prompt": "开始重构 Adapter 架构"
        ], now: t0)
        XCTAssertNil(startOut.stdoutText)
        XCTAssertEqual(startOut.requests.count, 1)
        guard case .start(let def) = startOut.requests[0] else {
            return XCTFail("Expected .start")
        }
        XCTAssertEqual(def.id, "grok-grok-sess-123456")
        XCTAssertEqual(def.title, "优化 HookBridge 架构")
        XCTAssertEqual(def.subtitle, "NotchFlow")
        XCTAssertEqual(def.brand, .grok)

        // Tool start (Shell with long command prefers description)
        let preOut = try feed(brand: .grok, [
            "hookEventName": "PreToolUse",
            "sessionId": sid,
            "toolUseId": "tu-1",
            "toolName": "Shell",
            "toolInput": [
                "command": "swift test --filter HookBridgeFixtureTests && ./scripts/bundle-app.sh",
                "description": "Run tests and bundle app"
            ]
        ], now: t0.addingTimeInterval(2))
        XCTAssertEqual(preOut.requests, [
            .activity(
                workflowId: def.id,
                entryId: "tu-1",
                action: "Shell",
                detail: "Run tests and bundle app",
                status: .running,
                attentionKind: nil
            )
        ])

        // Interactive tool AskQuestion -> waitingForInput(.question)
        let askOut = try feed(brand: .grok, [
            "hookEventName": "PreToolUse",
            "sessionId": sid,
            "toolUseId": "tu-ask",
            "toolName": "AskQuestion",
            "toolInput": [
                "questions": [["prompt": "选择重构策略？"]]
            ]
        ], now: t0.addingTimeInterval(4))
        XCTAssertEqual(askOut.requests, [
            .activity(
                workflowId: def.id,
                entryId: "tu-ask",
                action: "AskQuestion",
                detail: "选择重构策略？",
                status: .waitingForInput,
                attentionKind: .question
            )
        ])

        // Notification permission_prompt -> waitingForInput(.permission)
        let notifOut = try feed(brand: .grok, [
            "hookEventName": "Notification",
            "sessionId": sid,
            "notificationType": "permission_prompt",
            "title": "Run Shell",
            "message": "Allow rm -rf dist?"
        ], now: t0.addingTimeInterval(5))
        XCTAssertEqual(notifOut.requests.count, 1)
        if case .activity(let wid, _, let action, let detail, let status, let kind) = notifOut.requests[0] {
            XCTAssertEqual(wid, def.id)
            XCTAssertEqual(action, "Run Shell")
            XCTAssertEqual(detail, "Allow rm -rf dist?")
            XCTAssertEqual(status, .waitingForInput)
            XCTAssertEqual(kind, .permission)
        } else {
            XCTFail("Expected permission activity")
        }

        // Subagent Stop must be ignored
        let subagentStop = try feed(brand: .grok, [
            "hookEventName": "Stop",
            "sessionId": sid,
            "promptId": "p-1",
            "subagentType": "explore"
        ], now: t0.addingTimeInterval(6))
        XCTAssertTrue(subagentStop.requests.isEmpty)

        // Stale promptId Stop must be ignored
        let staleStop = try feed(brand: .grok, [
            "hookEventName": "Stop",
            "sessionId": sid,
            "promptId": "p-old"
        ], now: t0.addingTimeInterval(7))
        XCTAssertTrue(staleStop.requests.isEmpty)

        // Valid Stop with markdown summary finishes cleanly
        let stopOut = try feed(brand: .grok, [
            "hookEventName": "Stop",
            "sessionId": sid,
            "promptId": "p-1",
            "lastAssistantMessage": "```bash\nswift test\n```\n### 已完成全部测试并通过"
        ], now: t0.addingTimeInterval(10))
        XCTAssertEqual(stopOut.requests, [
            .finish(workflowId: def.id, message: "已完成全部测试并通过")
        ])

        let saved = HookBridgeProcessor.loadState(for: "grok-\(sid)", brand: .grok, sessionId: sid, in: stateDir)
        XCTAssertFalse(saved.started)
        XCTAssertEqual(saved.lastStatus, .succeeded)
        XCTAssertEqual(saved.lastMessage, "已完成全部测试并通过")
    }

    func testGrokStopCancelledAndStopFailure() throws {
        let sid = "grok-cancel-sess"
        _ = try feed(brand: .grok, [
            "hookEventName": "UserPromptSubmit",
            "sessionId": sid,
            "promptId": "p-1",
            "prompt": "测试取消"
        ])
        let cancelOut = try feed(brand: .grok, [
            "hookEventName": "StopCancelled",
            "sessionId": sid,
            "promptId": "p-1",
            "reason": "user_interrupt"
        ])
        XCTAssertEqual(cancelOut.requests, [
            .cancel(workflowId: "grok-grok-cancel-sess", message: "Cancelled by user")
        ])

        // Next turn fails with rate_limit
        _ = try feed(brand: .grok, [
            "hookEventName": "UserPromptSubmit",
            "sessionId": sid,
            "promptId": "p-2",
            "prompt": "第二轮"
        ])
        let failOut = try feed(brand: .grok, [
            "hookEventName": "StopFailure",
            "sessionId": sid,
            "promptId": "p-2",
            "error": "rate_limit"
        ])
        XCTAssertEqual(failOut.requests, [
            .fail(workflowId: "grok-grok-cancel-sess", message: "Rate limit reached")
        ])
    }

    // MARK: - 2. Claude Code Fixtures

    func testClaudeSkipsGrokRuntimeHarnessCompatibility() throws {
        let out = try feed(brand: .claude, [
            "hookEventName": "UserPromptSubmit",
            "sessionId": "grok-123",
            "workspaceRoot": "/tmp/demo",
            "prompt": "hello"
        ], env: ["GROK_SESSION_ID": "grok-123"])
        XCTAssertTrue(out.requests.isEmpty)
    }

    func testClaudeParkedBackgroundJobRoutesToParentAndSpareIsSkipped() throws {
        let sessionsDir = homeDir.appendingPathComponent(".claude/sessions")
        try FileManager.default.createDirectory(at: sessionsDir, withIntermediateDirectories: true)

        // Interactive parent session with parkedJobId = "job-42"
        try #"{"pid":1001,"sessionId":"parent-sess-999999","name":"主会话任务","kind":"interactive","parkedJobId":"job-42"}"#
            .write(to: sessionsDir.appendingPathComponent("1001.json"), atomically: true, encoding: .utf8)
        // Parked background job session
        try #"{"pid":1002,"sessionId":"bg-job-session-42","kind":"bg","jobId":"job-42"}"#
            .write(to: sessionsDir.appendingPathComponent("1002.json"), atomically: true, encoding: .utf8)
        // Spare worker session
        try #"{"pid":1003,"sessionId":"spare-worker-01","kind":"bg","spare":true,"unwatched":true}"#
            .write(to: sessionsDir.appendingPathComponent("1003.json"), atomically: true, encoding: .utf8)

        // Spare worker is dropped completely
        let spareOut = try feed(brand: .claude, [
            "hook_event_name": "PreToolUse",
            "session_id": "spare-worker-01",
            "tool_name": "Read",
            "tool_input": ["file_path": "/tmp/a.swift"]
        ])
        XCTAssertTrue(spareOut.requests.isEmpty)

        // Parked bg job routes to parent-sess-999999 and inherits native title
        let bgOut = try feed(brand: .claude, [
            "hook_event_name": "PreToolUse",
            "session_id": "bg-job-session-42",
            "cwd": "/tmp/NotchFlow",
            "tool_use_id": "toolu_bg1",
            "tool_name": "Bash",
            "tool_input": ["command": "swift build"]
        ])
        XCTAssertEqual(bgOut.requests.count, 2)
        guard case .start(let def) = bgOut.requests[0] else {
            return XCTFail("Expected .start routed to parent")
        }
        XCTAssertEqual(def.id, "claude-parent-sess-9999")
        XCTAssertEqual(def.title, "主会话任务")
        XCTAssertEqual(bgOut.requests[1], .activity(
            workflowId: "claude-parent-sess-9999",
            entryId: "toolu_bg1",
            action: "Bash",
            detail: "swift build",
            status: .running,
            attentionKind: nil
        ))
    }

    func testClaudePermissionRequestAndDeclinedPostToolUseFailure() throws {
        let sid = "claude-perm-0001"
        _ = try feed(brand: .claude, [
            "hook_event_name": "UserPromptSubmit",
            "session_id": sid,
            "cwd": "/tmp/NotchFlow",
            "prompt": "修复路由问题"
        ])

        let permOut = try feed(brand: .claude, [
            "hook_event_name": "PermissionRequest",
            "session_id": sid,
            "tool_use_id": "toolu_perm1",
            "tool_name": "Bash",
            "tool_input": ["command": "git push origin main"]
        ])
        XCTAssertEqual(permOut.requests, [
            .activity(
                workflowId: "claude-claude-perm-0001",
                entryId: "toolu_perm1",
                action: "Bash",
                detail: "git push origin main",
                status: .waitingForInput,
                attentionKind: .permission
            )
        ])

        // PostToolUse after approval marks tool succeeded (clears waiting)
        let postOut = try feed(brand: .claude, [
            "hook_event_name": "PostToolUse",
            "session_id": sid,
            "tool_use_id": "toolu_perm1",
            "tool_name": "Bash",
            "tool_input": ["command": "git push origin main"],
            "tool_response": ["exit_code": 0]
        ])
        XCTAssertEqual(postOut.requests, [
            .activity(
                workflowId: "claude-claude-perm-0001",
                entryId: "toolu_perm1",
                action: "Bash",
                detail: "git push origin main",
                status: .succeeded,
                attentionKind: nil
            )
        ])

        // Declining AskUserQuestion via PostToolUseFailure cancels the turn
        let declineOut = try feed(brand: .claude, [
            "hook_event_name": "PostToolUseFailure",
            "session_id": sid,
            "tool_use_id": "toolu_ask1",
            "tool_name": "AskUserQuestion",
            "is_interrupt": true,
            "error": "User doesn't want to proceed"
        ])
        XCTAssertEqual(declineOut.requests, [
            .cancel(workflowId: "claude-claude-perm-0001", message: "User doesn't want to proceed")
        ])
    }

    // MARK: - 3. Pi Agent Fixtures

    func testPiLifecycleAndUIPromptSymmetry() throws {
        let sid = "pi-99100"
        let startOut = try feed(brand: .pi, [
            "hook_event_name": "UserPromptSubmit",
            "session_id": sid,
            "cwd": "/tmp/NotchFlow",
            "prompt": "运行测试并汇报"
        ])
        XCTAssertEqual(startOut.requests.count, 1)

        // UIPromptStart confirm -> waitingForInput(.permission)
        let promptStart = try feed(brand: .pi, [
            "hook_event_name": "UIPromptStart",
            "session_id": sid,
            "cwd": "/tmp/NotchFlow",
            "kind": "confirm",
            "title": "Overwrite config?"
        ])
        XCTAssertEqual(promptStart.requests, [
            .activity(
                workflowId: "pi-pi-99100",
                entryId: "attn-1",
                action: "Confirm",
                detail: "Overwrite config?",
                status: .waitingForInput,
                attentionKind: .permission
            )
        ])

        // UIPromptEnd (non-idle) -> succeeded activity
        let promptEnd = try feed(brand: .pi, [
            "hook_event_name": "UIPromptEnd",
            "session_id": sid,
            "cwd": "/tmp/NotchFlow",
            "kind": "confirm",
            "title": "Overwrite config?",
            "is_idle": false
        ])
        XCTAssertEqual(promptEnd.requests, [
            .activity(
                workflowId: "pi-pi-99100",
                entryId: "attn-1",
                action: "Confirm",
                detail: "Overwrite config?",
                status: .succeeded,
                attentionKind: nil
            )
        ])

        // UIPromptEnd (is_idle: true) -> finishes turn
        _ = try feed(brand: .pi, [
            "hook_event_name": "UIPromptStart",
            "session_id": sid,
            "kind": "select",
            "title": "Pick target"
        ])
        let idleEnd = try feed(brand: .pi, [
            "hook_event_name": "UIPromptEnd",
            "session_id": sid,
            "kind": "select",
            "title": "Pick target",
            "is_idle": true
        ])
        XCTAssertEqual(idleEnd.requests, [
            .finish(workflowId: "pi-pi-99100", message: nil)
        ])
    }

    // MARK: - 4. Antigravity CLI Fixtures

    func testAntigravityProtoJSONStdoutPreInvocationSubagentAndNestedToolCall() throws {
        let convId = "afab7537-06c8-4c42-9102-fa1af010162c"

        // Empty stdin still emits `{}\n` for Antigravity
        let emptyOut = HookBridgeProcessor.process(
            brand: .antigravity,
            stdinData: Data(),
            context: makeContext()
        )
        XCTAssertEqual(emptyOut.stdoutText, "{}\n")
        XCTAssertTrue(emptyOut.requests.isEmpty)

        // PreInvocation invocationNum == 0 starts turn
        let inv0 = try feed(brand: .antigravity, [
            "hookEventName": "PreInvocation",
            "conversationId": convId,
            "rootConversationId": convId,
            "invocationNum": 0,
            "cwd": "/tmp/NotchFlow",
            "lastUserInput": "查看当前分支与 main 的关系"
        ])
        XCTAssertEqual(inv0.stdoutText, "{}\n")
        XCTAssertEqual(inv0.requests.count, 1)
        guard case .start(let def) = inv0.requests[0] else {
            return XCTFail("Expected .start")
        }
        XCTAssertEqual(def.id, "antigravity-afab7537-06c8-4c")
        XCTAssertEqual(def.title, "查看当前分支与 main 的关系")

        // PreInvocation invocationNum == 1 within same turn does NOT restart turn
        let inv1 = try feed(brand: .antigravity, [
            "hookEventName": "PreInvocation",
            "conversationId": convId,
            "rootConversationId": convId,
            "invocationNum": 1,
            "cwd": "/tmp/NotchFlow"
        ])
        XCTAssertEqual(inv1.stdoutText, "{}\n")
        XCTAssertTrue(inv1.requests.isEmpty)

        // Nested toolCall payload (`toolCall: { id, name, args }`)
        let toolOut = try feed(brand: .antigravity, [
            "hookEventName": "PreToolUse",
            "conversationId": convId,
            "rootConversationId": convId,
            "toolCall": [
                "id": "call_123",
                "name": "run_command",
                "args": ["CommandLine": "git fetch origin && git status -sb"]
            ]
        ])
        XCTAssertEqual(toolOut.stdoutText, "{}\n")
        XCTAssertEqual(toolOut.requests, [
            .activity(
                workflowId: def.id,
                entryId: "call_123",
                action: "run_command",
                detail: "git fetch origin && git status -sb",
                status: .running,
                attentionKind: nil
            )
        ])

        // Subagent event (rootConversationId != conversationId) is ignored but still emits `{}\n`
        let subOut = try feed(brand: .antigravity, [
            "hookEventName": "Stop",
            "conversationId": "sub-conv-999",
            "rootConversationId": convId,
            "terminationReason": "COMPLETE"
        ])
        XCTAssertEqual(subOut.stdoutText, "{}\n")
        XCTAssertTrue(subOut.requests.isEmpty)

        // Stop with USER_CANCELED cancels cleanly
        let stopCancel = try feed(brand: .antigravity, [
            "hookEventName": "Stop",
            "conversationId": convId,
            "rootConversationId": convId,
            "terminationReason": "USER_CANCELED"
        ])
        XCTAssertEqual(stopCancel.stdoutText, "{}\n")
        XCTAssertEqual(stopCancel.requests, [
            .cancel(workflowId: def.id, message: "Cancelled by user")
        ])
    }

    // MARK: - 5. Codex CLI Fixtures

    func testCodexLifecyclePermissionInterruptAndSessionEnd() throws {
        let tid = "01a12f6e-6325-7d88-9012"

        let startOut = try feed(brand: .codex, [
            "hook_event_name": "UserPromptSubmit",
            "thread_id": tid,
            "turn_id": "turn-1",
            "cwd": "/tmp/NotchFlow",
            "prompt": "修复测试失败"
        ])
        XCTAssertNil(startOut.stdoutText)
        XCTAssertEqual(startOut.requests.count, 1)
        guard case .start(let def) = startOut.requests[0] else {
            return XCTFail("Expected .start")
        }
        XCTAssertEqual(def.id, "codex-01a12f6e-6325-7d")

        // PermissionRequest
        let permOut = try feed(brand: .codex, [
            "hook_event_name": "PermissionRequest",
            "thread_id": tid,
            "turn_id": "turn-1",
            "tool_use_id": "codex-call-1",
            "tool_name": "shell",
            "tool_input": ["command": "rm -rf .build"]
        ])
        XCTAssertEqual(permOut.requests, [
            .activity(
                workflowId: def.id,
                entryId: "codex-call-1",
                action: "shell",
                detail: "rm -rf .build",
                status: .waitingForInput,
                attentionKind: .permission
            )
        ])

        // PostToolUse with non-zero exit_code -> failed activity
        let postFail = try feed(brand: .codex, [
            "hook_event_name": "PostToolUse",
            "thread_id": tid,
            "turn_id": "turn-1",
            "tool_use_id": "codex-call-1",
            "tool_name": "shell",
            "tool_input": ["command": "swift test"],
            "tool_response": ["exit_code": 1]
        ])
        XCTAssertEqual(postFail.requests, [
            .activity(
                workflowId: def.id,
                entryId: "codex-call-1",
                action: "shell",
                detail: "swift test (exit 1)",
                status: .failed,
                attentionKind: nil
            )
        ])

        // Interrupt cancels active turn
        let intOut = try feed(brand: .codex, [
            "hook_event_name": "Interrupt",
            "thread_id": tid,
            "turn_id": "turn-1",
            "reason": "user_interrupt"
        ])
        XCTAssertEqual(intOut.requests, [
            .cancel(workflowId: def.id, message: "Cancelled by user")
        ])

        // New turn ended by SessionEnd
        _ = try feed(brand: .codex, [
            "hook_event_name": "UserPromptSubmit",
            "thread_id": tid,
            "turn_id": "turn-2",
            "prompt": "继续"
        ])
        let endOut = try feed(brand: .codex, [
            "hook_event_name": "SessionEnd",
            "thread_id": tid
        ])
        XCTAssertEqual(endOut.requests, [
            .cancel(workflowId: def.id, message: "Session ended")
        ])
    }
}
