import Foundation
import SQLite3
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

        // Subagent lifecycle (rootConversationId != conversationId) routes cleanly to parent workflow as `.subagent`
        // without ever stopping or overwriting the parent turn, and still emits `{}\n`.
        let subStart = try feed(brand: .antigravity, [
            "hookEventName": "PreInvocation",
            "invocationNum": 0,
            "conversationId": "sub-conv-999",
            "rootConversationId": convId,
            "subagentType": "explorer",
            "lastUserInput": "Scan API routes"
        ])
        XCTAssertEqual(subStart.stdoutText, "{}\n")
        XCTAssertEqual(subStart.requests, [
            .subagent(
                workflowId: def.id,
                subagentId: "sub-conv-999",
                agentType: "explorer",
                label: "Scan API routes",
                action: nil,
                detail: nil,
                status: .running
            )
        ])

        let subOut = try feed(brand: .antigravity, [
            "hookEventName": "Stop",
            "conversationId": "sub-conv-999",
            "rootConversationId": convId,
            "terminationReason": "COMPLETE"
        ])
        XCTAssertEqual(subOut.stdoutText, "{}\n")
        XCTAssertEqual(subOut.requests, [
            .subagent(
                workflowId: def.id,
                subagentId: "sub-conv-999",
                agentType: "subagent",
                label: nil,
                action: nil,
                detail: nil,
                status: .succeeded
            )
        ])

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

    // MARK: - 6. Subagent Lifecycle Fixtures (Claude Code + Grok Build + On-Disk Discovery)

    func testClaudeAndGrokSubagentLifecyclePreservesMainSessionTurn() throws {
        // 1. Claude Code SubagentStart -> tool activity -> SubagentStop
        let claudeSid = "claude-sub-session-001"
        _ = try feed(brand: .claude, [
            "hook_event_name": "UserPromptSubmit",
            "session_id": claudeSid,
            "cwd": "/tmp/NotchFlow",
            "prompt": "/review"
        ])
        let wid = "claude-\(String(claudeSid.prefix(16)))"

        let subStart = try feed(brand: .claude, [
            "hook_event_name": "SubagentStart",
            "session_id": claudeSid,
            "agent_id": "acc03c59",
            "agent_type": "general-purpose",
            "description": "/code-review"
        ])
        XCTAssertEqual(subStart.requests, [
            .subagent(
                workflowId: wid,
                subagentId: "acc03c59",
                agentType: "general-purpose",
                label: "/code-review",
                action: nil,
                detail: nil,
                status: .running
            )
        ])

        // Subagent PreToolUse routes to subagent row, never main activityLog
        let subTool = try feed(brand: .claude, [
            "hook_event_name": "PreToolUse",
            "session_id": claudeSid,
            "agent_id": "acc03c59",
            "agent_type": "general-purpose",
            "tool_name": "Bash",
            "tool_input": ["command": "git diff main"]
        ])
        XCTAssertEqual(subTool.requests, [
            .subagent(
                workflowId: wid,
                subagentId: "acc03c59",
                agentType: "general-purpose",
                label: nil,
                action: "Bash",
                detail: "git diff main",
                status: .running
            )
        ])

        // Subagent Stop event with agent_type must NOT finish the main session
        let straySubStop = try feed(brand: .claude, [
            "hook_event_name": "Stop",
            "session_id": claudeSid,
            "agent_id": "acc03c59",
            "agent_type": "general-purpose"
        ])
        XCTAssertTrue(straySubStop.requests.isEmpty)

        // SubagentStop completes only the subagent
        let subDone = try feed(brand: .claude, [
            "hook_event_name": "SubagentStop",
            "session_id": claudeSid,
            "agent_id": "acc03c59",
            "agent_type": "general-purpose",
            "last_assistant_message": "Reviewed 4 files, no regressions."
        ])
        XCTAssertEqual(subDone.requests, [
            .subagent(
                workflowId: wid,
                subagentId: "acc03c59",
                agentType: "general-purpose",
                label: nil,
                action: "Reviewed 4 files, no regressions.",
                detail: nil,
                status: .succeeded
            )
        ])

        // Main session state is still started and persisted with subagent state
        let persisted = HookBridgeProcessor.loadState(
            for: "claude-\(claudeSid)",
            brand: .claude,
            sessionId: claudeSid,
            in: stateDir
        )
        XCTAssertTrue(persisted.started)
        XCTAssertEqual(persisted.subagents?.count, 1)
        XCTAssertEqual(persisted.subagents?.first?.status, .succeeded)

        // 2. Grok Build SubagentStart / SubagentStop
        let grokSid = "grok-sub-parent-01"
        _ = try feed(brand: .grok, [
            "hookEventName": "UserPromptSubmit",
            "sessionId": grokSid,
            "prompt": "Explore codebase"
        ])
        let grokWid = "grok-\(String(grokSid.prefix(16)))"
        let gStart = try feed(brand: .grok, [
            "hookEventName": "SubagentStart",
            "parentConversationId": grokSid,
            "subagentId": "sub-explore-1",
            "subagentType": "explore",
            "task": "Find all IPC handlers"
        ])
        XCTAssertEqual(gStart.requests, [
            .subagent(
                workflowId: grokWid,
                subagentId: "sub-explore-1",
                agentType: "explore",
                label: "Find all IPC handlers",
                action: nil,
                detail: nil,
                status: .running
            )
        ])
        let gStop = try feed(brand: .grok, [
            "hookEventName": "SubagentStop",
            "parentConversationId": grokSid,
            "subagentId": "sub-explore-1",
            "subagentType": "explore",
            "summary": "Found 6 IPC handlers"
        ])
        XCTAssertEqual(gStop.requests, [
            .subagent(
                workflowId: grokWid,
                subagentId: "sub-explore-1",
                agentType: "explore",
                label: nil,
                action: "Found 6 IPC handlers",
                detail: nil,
                status: .succeeded
            )
        ])
    }

    func testClaudeOnDiskSubagentDiscoveryReadsMetaAndTranscriptTail() throws {
        let cwd = "/tmp/demo_repo"
        let sid = "2ab975e9-f4ee-419e-a7b3-9725e3b34d20"
        let subDir = homeDir.appendingPathComponent(".claude/projects/-tmp-demo-repo/\(sid)/subagents")
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

        let metaJSON = """
        {"agentType":"general-purpose","description":"/code-review","name":"code-review","spawnDepth":1}
        """
        try metaJSON.write(
            to: subDir.appendingPathComponent("agent-acc03c59.meta.json"),
            atomically: true,
            encoding: .utf8
        )
        let jsonl = """
        {"type":"assistant","timestamp":"2026-12-18T09:53:13.904Z","message":{"content":[{"type":"tool_use","id":"tu1","name":"Bash","input":{"command":"git status -sb","description":"Check git status"}}]}}
        """
        try jsonl.write(
            to: subDir.appendingPathComponent("agent-acc03c59.jsonl"),
            atomically: true,
            encoding: .utf8
        )

        let discovered = ClaudeAdapter.loadSubagents(
            cwd: cwd,
            sessionId: sid,
            homeDir: homeDir,
            sessionIsIdle: false,
            now: Date()
        )
        XCTAssertEqual(discovered.count, 1)
        XCTAssertEqual(discovered[0].id, "acc03c59")
        XCTAssertEqual(discovered[0].label, "/code-review")
        XCTAssertEqual(discovered[0].status, .running)
        XCTAssertEqual(discovered[0].currentAction, "Bash")
        XCTAssertEqual(discovered[0].currentDetail, "Check git status")
    }

    // MARK: - 7. ADE Host App Detection & Multi-Window Grouping (Orca)

    func testOrcaHostAppDetectionGroupingAndReconcilePreservation() throws {
        // 1. Detect Orca via __CFBundleIdentifier or ORCA_PANE_KEY / workspace path
        let orcaOut = try feed(
            brand: .pi,
            [
                "hook_event_name": "UserPromptSubmit",
                "session_id": "pi-8650",
                "cwd": "/Users/demo/.orca/bots/blue-design",
                "prompt": "Check open worktrees"
            ],
            env: ["__CFBundleIdentifier": "com.stablyai.orca"]
        )
        guard case .start(let orcaDef) = orcaOut.requests.first else {
            return XCTFail("Expected .start for Orca Pi session")
        }
        XCTAssertEqual(orcaDef.hostApp, .orca)

        // 2. Engine groups Orca separately from terminal windows and preserves headless ADE card on terminal reconcile
        var engine = WorkflowEngine()
        _ = engine.start(orcaDef)
        let termTab = DiscoveredTerminalTab(
            workflowId: "claude-term-1",
            tty: "ttys001",
            pid: 1001,
            brand: .claude,
            title: "NotchFlow",
            subtitle: "NotchFlow",
            currentAction: "Edit",
            currentDetail: "CompactIslandView.swift",
            isActivelyExecuting: true,
            terminalApp: .iterm2,
            windowId: "win-1",
            windowIndex: 1,
            tabIndex: 1,
            startedAt: Date()
        )
        _ = engine.reconcileDiscoveredTabs([termTab], enabledBrand: { _ in true })
        XCTAssertEqual(engine.activeWorkflows.count, 2, "Headless Orca session must not be evicted by terminal tab sync")

        let groups = WorkflowState.prioritizedWindowGroups(engine.activeWorkflows)
        XCTAssertEqual(groups.count, 2)
        XCTAssertTrue(groups.contains(where: { $0.key == "ade-orca" }))
        XCTAssertTrue(groups.contains(where: { $0.key == "win-1" }))

        let nextWin = WorkflowState.adjacentWindowWorkflowId(
            in: engine.activeWorkflows,
            currentId: "claude-term-1",
            step: 1
        )
        XCTAssertEqual(nextWin, orcaDef.id)
    }

    func testOrcaSQLiteOpenTabDiscoveryPersistsAcrossRelayRecycleAndReconcile() throws {
        // 1. Build a synthetic Orca `agent-session-domain.db` with two open tabs:
        //    - Tab 0: live relay process (PID 59212) with legacy PID-based hook cache `pi-pi-59212.json`
        //    - Tab 1: recycled/idle relay (no ownerProcess.pid) with stable Pi transcript UUID & cached hook state
        let orcaDir = tmpRoot.appendingPathComponent("orca")
        try FileManager.default.createDirectory(at: orcaDir, withIntermediateDirectories: true)
        let dbURL = orcaDir.appendingPathComponent("agent-session-domain.db")

        let transcriptPath0 = "/tmp/pi-sessions/2026-12-18T09-07-34-984Z_01a28868-1fc8-75e6-9538-2a784beaea04.jsonl"
        let transcriptPath1 = "/tmp/pi-sessions/2026-12-18T09-09-38-089Z_01a2886a-00a9-7012-b723-f13022e16d14.jsonl"

        // Save legacy PID-based hook state for tab 0 (still running PID 59212)
        let liveHookState = HookBridgeSessionState(
            turn: 1,
            workflowId: "pi-pi-59212",
            started: false,
            stepSeq: 1,
            initialTitle: "我需要学习 orca",
            lastTurnStartedAt: 1_750_000_000,
            lastTurnFinishedAt: 1_750_000_029,
            lastAction: "可以！我们可以由浅入深来学 Orca。",
            lastStatus: .succeeded,
            lastMessage: "可以！我们可以由浅入深来学 Orca。",
            workspaceRoot: "/Users/demo/global_bgc_web",
            hostApp: .orca
        )
        HookBridgeProcessor.saveState(liveHookState, for: "pi-pi-59212", in: stateDir)

        // Save stable UUID hook state for tab 1 (relay already recycled, no live PID)
        let stableUUID = "01a2886a-00a9-7012-b723-f13022e16d14"
        let recycledHookState = HookBridgeSessionState(
            turn: 2,
            workflowId: "pi-01a2886a-00a9-70",
            started: true, // stale started=true from before relay exit must settle when PID is absent
            stepSeq: 3,
            initialTitle: "重塑 bgc-dev 灵魂",
            lastTurnStartedAt: 1_750_000_100,
            lastTurnFinishedAt: nil,
            lastAction: "read",
            lastDetail: "SOUL.md",
            lastStatus: .succeeded,
            lastMessage: "新版灵魂已就位",
            workspaceRoot: "/Users/demo/.orca/bots/bgc-dev",
            hostApp: .orca
        )
        HookBridgeProcessor.saveState(recycledHookState, for: "pi-\(stableUUID)", in: stateDir)

        let record0: [String: Any] = [
            "sessionId": "orca-sess-0",
            "provider": "pi",
            "location": [
                "workspaceId": "ws-uuid::/Users/demo/global_bgc_web",
                "workspaceKind": "git-worktree"
            ],
            "lease": [
                "ownerProcess": ["pid": 59212]
            ],
            "lastTurn": [
                "state": "settled",
                "outcome": "success",
                "at": 1_750_000_029_000.0,
                "prompt": "我需要学习 orca",
                "reply": "可以！我们可以由浅入深来学 Orca。"
            ]
        ]
        let record1: [String: Any] = [
            "sessionId": "orca-sess-1",
            "provider": "pi",
            "launchDirectory": "/Users/demo/.orca/bots/bgc-dev",
            "location": [
                "workspaceId": "folder:bd7500a9",
                "workspaceKind": "folder"
            ],
            "lastTurn": [
                "state": "settled",
                "outcome": "success",
                "at": 1_750_000_200_000.0,
                "prompt": "hi 我重新塑造了你的灵魂",
                "reply": "新版灵魂已就位"
            ]
        ]

        try createSyntheticOrcaDB(
            at: dbURL,
            rows: [
                (0, "orca-sess-0", record0, transcriptPath0),
                (1, "orca-sess-1", record1, transcriptPath1)
            ]
        )

        // 2. Discover tabs when PID 59212 is alive -> both tabs are returned with hostApp = .orca
        let discovered = OrcaSessionDiscovery.discoverTabs(
            livePids: [59212],
            homeDir: homeDir,
            stateDir: stateDir,
            dbURL: dbURL,
            now: Date(timeIntervalSince1970: 1_750_000_300)
        )
        XCTAssertEqual(discovered.count, 2)
        XCTAssertEqual(discovered[0].workflowId, "pi-pi-59212")
        XCTAssertEqual(discovered[0].hostApp, .orca)
        XCTAssertNil(discovered[0].terminalApp)
        XCTAssertEqual(discovered[0].title, "我需要学习 orca")
        XCTAssertEqual(discovered[0].subtitle, "global_bgc_web")
        XCTAssertFalse(discovered[0].isActivelyExecuting)

        XCTAssertEqual(discovered[1].workflowId, "pi-01a2886a-00a9-70")
        XCTAssertEqual(discovered[1].hostApp, .orca)
        XCTAssertEqual(discovered[1].title, "重塑 bgc-dev 灵魂")
        XCTAssertEqual(discovered[1].subtitle, "bgc-dev")
        XCTAssertFalse(discovered[1].isActivelyExecuting, "Recycled relay without live PID must settle instead of spinning")

        // 3. Reconcile into WorkflowEngine -> both Orca cards persist under `ade-orca` group
        var engine = WorkflowEngine()
        let firstSync = engine.reconcileDiscoveredTabs(discovered, enabledBrand: { _ in true })
        XCTAssertEqual(firstSync.added, 2)
        XCTAssertEqual(engine.activeWorkflows.count, 2)
        XCTAssertTrue(engine.activeWorkflows.allSatisfy { $0.hostApp == .orca && $0.windowGroupKey == "ade-orca" })

        // 4. Closing Tab 1 inside Orca removes only Tab 1 on next reconcile while Tab 0 persists
        let afterClose = engine.reconcileDiscoveredTabs(
            [discovered[0]],
            enabledBrand: { _ in true },
            authoritativeHosts: HostAppAdapterRegistry.authoritativeHosts
        )
        XCTAssertEqual(afterClose.removed, 1)
        XCTAssertEqual(engine.activeWorkflows.map(\.id), ["pi-pi-59212"])

        // 5. Quitting Orca yields 0 Orca tabs -> authoritative host reconciliation removes all Orca tabs,
        //    while non-authoritative ADE cards (e.g. Cursor IPC-only) remain preserved.
        _ = engine.start(WorkflowDefinition(
            id: "claude-cursor-ipc",
            title: "Cursor Chat",
            brand: .claude,
            mode: .activity,
            hostApp: .cursor
        ))
        let afterOrcaQuit = engine.reconcileDiscoveredTabs(
            [],
            enabledBrand: { _ in true },
            authoritativeHosts: HostAppAdapterRegistry.authoritativeHosts
        )
        XCTAssertEqual(afterOrcaQuit.removed, 1)
        XCTAssertEqual(engine.activeWorkflows.map(\.id), ["claude-cursor-ipc"])

        // 6. OrcaHostAdapter tracks GUI `Orca` process as lifecycle anchor (ignoring lingering `Orca Agents` daemon alone)
        let adapter = OrcaHostAdapter()
        let daemonOnly = [HostProcessSnapshot(pid: 60033, ppid: 1, comm: "Orca Agents")]
        let guiAndDaemon = daemonOnly + [HostProcessSnapshot(pid: 59043, ppid: 1, comm: "Orca")]
        XCTAssertFalse(adapter.isHostRunning(in: daemonOnly))
        XCTAssertTrue(adapter.isHostRunning(in: guiAndDaemon))
        XCTAssertEqual(adapter.hostWatchPids(in: guiAndDaemon), [59043])
        XCTAssertTrue(HostAppAdapterRegistry.authoritativeHosts.contains(.orca))
    }

    private func createSyntheticOrcaDB(
        at url: URL,
        rows: [(position: Int, sessionId: String, record: [String: Any], nativeId: String)]
    ) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }

        let schema = """
        CREATE TABLE agent_session_tabs (
          tab_id TEXT PRIMARY KEY,
          session_id TEXT NOT NULL,
          position INTEGER NOT NULL
        );
        CREATE TABLE agent_session_records (
          session_id TEXT PRIMARY KEY,
          record_json TEXT NOT NULL,
          adopted_native_id TEXT
        );
        """
        XCTAssertEqual(sqlite3_exec(db, schema, nil, nil, nil), SQLITE_OK)

        for row in rows {
            let jsonData = try JSONSerialization.data(withJSONObject: row.record)
            let jsonStr = String(data: jsonData, encoding: .utf8)!

            var tabStmt: OpaquePointer?
            XCTAssertEqual(
                sqlite3_prepare_v2(db, "INSERT INTO agent_session_tabs (tab_id, session_id, position) VALUES (?, ?, ?);", -1, &tabStmt, nil),
                SQLITE_OK
            )
            sqlite3_bind_text(tabStmt, 1, "tab-\(row.sessionId)", -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            sqlite3_bind_text(tabStmt, 2, row.sessionId, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            sqlite3_bind_int(tabStmt, 3, Int32(row.position))
            XCTAssertEqual(sqlite3_step(tabStmt), SQLITE_DONE)
            sqlite3_finalize(tabStmt)

            var recStmt: OpaquePointer?
            XCTAssertEqual(
                sqlite3_prepare_v2(db, "INSERT INTO agent_session_records (session_id, record_json, adopted_native_id) VALUES (?, ?, ?);", -1, &recStmt, nil),
                SQLITE_OK
            )
            sqlite3_bind_text(recStmt, 1, row.sessionId, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            sqlite3_bind_text(recStmt, 2, jsonStr, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            sqlite3_bind_text(recStmt, 3, row.nativeId, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            XCTAssertEqual(sqlite3_step(recStmt), SQLITE_DONE)
            sqlite3_finalize(recStmt)
        }
    }
}
