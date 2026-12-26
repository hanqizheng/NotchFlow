import Foundation
import SQLite3
import XCTest
@testable import NotchFlowCore

final class WorkflowEngineTests: XCTestCase {
    func testWeightedProgressAndStepLifecycle() {
        var engine = WorkflowEngine()
        let t0 = Date(timeIntervalSince1970: 1_000)

        let def = WorkflowDefinition(
            id: "wf-1",
            title: "Build & Ship",
            steps: [
                WorkflowStepDefinition(id: "s1", title: "Compile", weight: 1.0),
                WorkflowStepDefinition(id: "s2", title: "Test", weight: 3.0)
            ]
        )

        let started = engine.start(def, now: t0)
        XCTAssertEqual(started.overallProgress, 0.0, accuracy: 0.0001)
        XCTAssertEqual(started.currentStepIndexDisplay, "0/2")

        let afterS1 = engine.updateStep(
            workflowId: "wf-1",
            stepId: "s1",
            status: .succeeded,
            progress: 1.0,
            detail: "ok",
            now: t0.addingTimeInterval(5)
        )
        XCTAssertEqual(afterS1?.overallProgress ?? -1, 0.25, accuracy: 0.0001)

        let midS2 = engine.updateStep(
            workflowId: "wf-1",
            stepId: "s2",
            status: .running,
            progress: 0.5,
            detail: "halfway",
            now: t0.addingTimeInterval(12)
        )
        // (1.0 * 1.0 + 3.0 * 0.5) / 4.0 = 2.5 / 4.0 = 0.625
        XCTAssertEqual(midS2?.overallProgress ?? -1, 0.625, accuracy: 0.0001)
        XCTAssertEqual(midS2?.currentStepIndexDisplay, "2/2")

        let finished = engine.complete(
            workflowId: "wf-1",
            status: .succeeded,
            message: "done",
            now: t0.addingTimeInterval(20)
        )
        XCTAssertEqual(finished?.overallProgress ?? -1, 1.0, accuracy: 0.0001)
        XCTAssertEqual(finished?.elapsedDuration(at: t0.addingTimeInterval(30)) ?? -1, 20.0, accuracy: 0.0001)
    }

    func testDynamicUpsertStepsAndMultiWorkflowSelection() {
        var engine = WorkflowEngine(maxHistoryCount: 2)
        _ = engine.start(WorkflowDefinition(
            id: "a",
            title: "Alpha",
            steps: [WorkflowStepDefinition(id: "a1", title: "Step A1")]
        ))
        _ = engine.start(WorkflowDefinition(
            id: "b",
            title: "Beta",
            steps: [WorkflowStepDefinition(id: "b1", title: "Step B1")]
        ))

        XCTAssertEqual(engine.primaryWorkflow?.id, "b")
        engine.select(workflowId: "a")
        XCTAssertEqual(engine.primaryWorkflow?.id, "a")

        let upserted = engine.upsertSteps(
            workflowId: "a",
            steps: [
                WorkflowStepDefinition(id: "a1", title: "Step A1 Updated", status: .succeeded),
                WorkflowStepDefinition(id: "a2", title: "Step A2 Dynamic", status: .running, progress: 0.5)
            ]
        )
        XCTAssertEqual(upserted?.steps.count, 2)
        XCTAssertEqual(upserted?.steps[0].title, "Step A1 Updated")
        XCTAssertEqual(upserted?.overallProgress ?? -1, 0.75, accuracy: 0.0001)

        _ = engine.dismiss(workflowId: "a")
        XCTAssertEqual(engine.primaryWorkflow?.id, "b")
        XCTAssertEqual(engine.recentHistory.count, 1)
    }

    func testBrandDetectionAndActivityModeStream() {
        XCTAssertEqual(BrandKind.detect(fromCommand: "claude --continue"), .claude)
        XCTAssertEqual(BrandKind.detect(fromCommand: "NODE_ENV=dev pnpm run build"), .node)
        XCTAssertEqual(BrandKind.detect(fromCommand: "grok -p 'hello'"), .grok)
        XCTAssertEqual(BrandKind.detect(fromCommand: "codex exec fix"), .codex)
        XCTAssertEqual(BrandKind.detect(fromCommand: "antigravity agent run"), .antigravity)
        XCTAssertEqual(BrandKind.detect(fromCommand: "pi --continue"), .pi)
        XCTAssertNil(BrandKind.detect(fromCommand: "swift build"))

        var engine = WorkflowEngine()
        let started = engine.start(WorkflowDefinition(
            id: "act-1",
            title: "重构 IPC 协议",
            subtitle: "Claude Code · NotchFlow",
            brand: .claude,
            mode: .activity,
            currentAction: "读取文件",
            currentDetail: "IPCProtocol.swift"
        ))
        XCTAssertTrue(started.isActivityMode)
        XCTAssertEqual(started.brand, .claude)
        XCTAssertEqual(started.liveActionTitle, "读取文件")

        let updated = engine.recordActivity(
            workflowId: "act-1",
            entryId: "tool-2",
            action: "编辑代码",
            detail: "WorkflowSchema.swift",
            status: .running
        )
        XCTAssertEqual(updated?.liveActionTitle, "编辑代码")
        XCTAssertEqual(updated?.activityLog.count, 2)
        XCTAssertEqual(updated?.activityLog.first?.status, .succeeded)

        // Multi-turn reuse on the same session ID keeps 1 tab and appends activity history
        _ = engine.complete(workflowId: "act-1", status: .succeeded)
        XCTAssertEqual(engine.activeWorkflows.count, 1)
        let round2 = engine.start(WorkflowDefinition(
            id: "act-1",
            title: "第二轮对话任务",
            brand: .claude,
            mode: .activity,
            currentAction: "Bash",
            currentDetail: "swift test"
        ))
        XCTAssertEqual(engine.activeWorkflows.count, 1)
        XCTAssertEqual(round2.status, .running)
        XCTAssertEqual(round2.title, "第二轮对话任务")
        XCTAssertEqual(round2.activityLog.count, 3)

        // Auto-focus switches to another running workflow when the currently focused one finishes
        _ = engine.start(WorkflowDefinition(
            id: "act-2",
            title: "Pi Build",
            brand: .pi,
            mode: .activity,
            currentAction: "bash"
        ))
        XCTAssertEqual(engine.selectedWorkflowId, "act-2")
        _ = engine.complete(workflowId: "act-2", status: .succeeded, autoFocusNextRunning: true)
        XCTAssertEqual(engine.selectedWorkflowId, "act-1")

        // When selected workflow is terminal and another running workflow logs activity, auto-focus switches to it
        _ = engine.complete(workflowId: "act-1", status: .succeeded, autoFocusNextRunning: true)
        XCTAssertEqual(engine.selectedWorkflowId, "act-1")
        _ = engine.start(WorkflowDefinition(id: "act-2", title: "Pi Round 2", brand: .pi, mode: .activity), autoFocusRunning: false)
        XCTAssertEqual(engine.selectedWorkflowId, "act-1")
        _ = engine.recordActivity(workflowId: "act-2", action: "read", detail: "README.md", autoFocusRunning: true)
        XCTAssertEqual(engine.selectedWorkflowId, "act-2")

        // Seeding an already-open terminal tab does not duplicate when a live hook later starts on the same ID
        let seeded = engine.seedDiscoveredTab(DiscoveredTerminalTab(
            workflowId: "grok-12345678",
            tty: "ttys009",
            pid: 99999,
            brand: .grok,
            title: "Grok Build · NotchFlow",
            subtitle: "NotchFlow",
            currentAction: "grok",
            currentDetail: "NotchFlow",
            isActivelyExecuting: false,
            startedAt: Date().addingTimeInterval(-120)
        ))
        XCTAssertTrue(seeded)
        XCTAssertEqual(engine.activeWorkflows.count, 3)
        XCTAssertEqual(engine.activeWorkflows.last?.status, .succeeded)

        // Duplicate seed is ignored
        XCTAssertFalse(engine.seedDiscoveredTab(DiscoveredTerminalTab(
            workflowId: "grok-12345678",
            tty: "ttys009",
            pid: 99999,
            brand: .grok,
            title: "Grok Build · NotchFlow",
            subtitle: "NotchFlow",
            currentAction: "grok",
            currentDetail: "NotchFlow",
            isActivelyExecuting: false,
            startedAt: Date()
        )))

        // Live hook event merges cleanly onto the seeded tab
        let liveTurn = engine.start(WorkflowDefinition(
            id: "grok-12345678",
            title: "Fix bug",
            brand: .grok,
            mode: .activity,
            currentAction: "Read"
        ))
        XCTAssertEqual(engine.activeWorkflows.count, 3)
        XCTAssertEqual(liveTurn.status, .running)
        XCTAssertEqual(engine.selectedWorkflowId, "grok-12345678")

        // DurationFormatter formats short, medium, and long durations compactly (e.g. 1h34m)
        XCTAssertEqual(DurationFormatter.compact(0), "0s")
        XCTAssertEqual(DurationFormatter.compact(42), "42s")
        XCTAssertEqual(DurationFormatter.compact(112), "1:52")
        XCTAssertEqual(DurationFormatter.compact(3600), "1h")
        XCTAssertEqual(DurationFormatter.compact(5640), "1h34m")
        XCTAssertEqual(DurationFormatter.compact(151 * 3600 + 35 * 60), "6d7h")
    }

    func testReconcileDiscoveredTabsLifecycle() {
        var engine = WorkflowEngine()
        let now = Date()

        // Add a structured workflow — reconciliation must NEVER touch structured workflows
        _ = engine.start(WorkflowDefinition(
            id: "deploy-1",
            title: "Structured Deploy",
            steps: [WorkflowStepDefinition(id: "s1", title: "Build")]
        ), now: now)

        let tab1 = DiscoveredTerminalTab(
            workflowId: "grok-aaa111",
            tty: "ttys002",
            shellPid: 1001,
            pid: 1002,
            brand: .grok,
            title: "Grok Build · NotchFlow",
            subtitle: "NotchFlow",
            currentAction: "NotchFlow",
            currentDetail: "ttys002",
            isActivelyExecuting: false,
            startedAt: now
        )
        let tab2 = DiscoveredTerminalTab(
            workflowId: "iterm-tty-ttys003",
            tty: "ttys003",
            shellPid: 2001,
            pid: 2001,
            brand: .terminal,
            title: "ttys003",
            subtitle: nil,
            currentAction: "zsh",
            currentDetail: "ttys003",
            isActivelyExecuting: false,
            startedAt: now
        )

        // With pure .terminal disabled by default, only tab1 is synced
        let r1 = engine.reconcileDiscoveredTabs(
            [tab1, tab2],
            enabledBrand: { $0 != .terminal },
            now: now
        )
        XCTAssertEqual(r1.added, 1)
        XCTAssertEqual(r1.removed, 0)
        XCTAssertEqual(engine.activeWorkflows.map(\.id).sorted(), ["deploy-1", "grok-aaa111"])

        // New Claude tab opens while Grok tab closes -> Claude added, Grok pruned, structured preserved
        let tab3 = DiscoveredTerminalTab(
            workflowId: "claude-bbb222",
            tty: "ttys008",
            shellPid: 3001,
            pid: 3002,
            brand: .claude,
            title: "macOS app 图标制作",
            subtitle: nil,
            currentAction: "macOS app 图标制作",
            currentDetail: nil,
            isActivelyExecuting: false,
            startedAt: now
        )
        let r2 = engine.reconcileDiscoveredTabs(
            [tab3],
            enabledBrand: { $0 != .terminal },
            now: now
        )
        XCTAssertEqual(r2.added, 1)
        XCTAssertEqual(r2.removed, 1)
        XCTAssertEqual(engine.activeWorkflows.map(\.id).sorted(), ["claude-bbb222", "deploy-1"])

        // tabDisplayTitle strips redundant "Brand · " prefix when brand logo is already shown
        let prefixedState = WorkflowState(from: WorkflowDefinition(
            id: "grok-pref",
            title: "Grok Build · heavenPro_en",
            brand: .grok,
            mode: .activity
        ))
        XCTAssertEqual(prefixedState.tabDisplayTitle, "heavenPro_en")

        // Reconcile upgrades generic brand title once CLI session title becomes available
        let upgradedTab = DiscoveredTerminalTab(
            workflowId: "grok-upgrade",
            tty: "ttys010",
            shellPid: 4001,
            pid: 4002,
            brand: .grok,
            title: "Grok Build",
            subtitle: nil,
            currentAction: "Grok Build",
            currentDetail: nil,
            isActivelyExecuting: false,
            startedAt: now
        )
        _ = engine.reconcileDiscoveredTabs([tab3, upgradedTab], enabledBrand: { $0 != .terminal }, now: now)
        let renamedTab = DiscoveredTerminalTab(
            workflowId: "grok-upgrade",
            tty: "ttys010",
            shellPid: 4001,
            pid: 4002,
            brand: .grok,
            title: "天堂之声 iOS Swift 重构",
            subtitle: "heavenPro_en",
            currentAction: "天堂之声 iOS Swift 重构",
            currentDetail: nil,
            isActivelyExecuting: false,
            startedAt: now
        )
        _ = engine.reconcileDiscoveredTabs([tab3, renamedTab], enabledBrand: { $0 != .terminal }, now: now)
        XCTAssertEqual(engine.activeWorkflows.first(where: { $0.id == "grok-upgrade" })?.tabDisplayTitle, "天堂之声 iOS Swift 重构")
    }

    func testWaitingForInputAttentionPriorityAndRecovery() {
        var engine = WorkflowEngine()
        let t0 = Date(timeIntervalSince1970: 5_000)

        // Two concurrently running CLI tasks
        _ = engine.start(WorkflowDefinition(id: "grok-1", title: "Task A", brand: .grok, mode: .activity), now: t0)
        _ = engine.start(WorkflowDefinition(id: "claude-1", title: "Task B", brand: .claude, mode: .activity), now: t0.addingTimeInterval(1))
        XCTAssertEqual(engine.selectedWorkflowId, "claude-1")

        // Background task A triggers a permission request -> immediately takes focus as urgent attention state
        let waiting = engine.recordActivity(
            workflowId: "grok-1",
            entryId: "perm-1",
            action: "Shell",
            detail: "rm -rf build/",
            status: .waitingForInput,
            attentionKind: .permission,
            now: t0.addingTimeInterval(2),
            autoFocusRunning: true
        )
        XCTAssertEqual(waiting?.status, .waitingForInput)
        XCTAssertEqual(waiting?.attentionKind, .permission)
        XCTAssertEqual(engine.attentionCount, 1)
        XCTAssertEqual(engine.selectedWorkflowId, "grok-1")

        // Once user approves and tool finishes / next step runs -> status automatically recovers to running
        let resumed = engine.recordActivity(
            workflowId: "grok-1",
            entryId: "perm-1",
            action: "Shell",
            detail: "rm -rf build/",
            status: .succeeded,
            now: t0.addingTimeInterval(5)
        )
        XCTAssertEqual(resumed?.status, .running)
        XCTAssertNil(resumed?.attentionKind)
        XCTAssertEqual(engine.attentionCount, 0)

        // AskQuestion enters waitingForInput(.question) and clears on finish
        let asking = engine.recordActivity(
            workflowId: "claude-1",
            entryId: "ask-1",
            action: "AskQuestion",
            detail: "Choose license",
            status: .waitingForInput,
            attentionKind: .question,
            now: t0.addingTimeInterval(6)
        )
        XCTAssertEqual(asking?.status, .waitingForInput)
        XCTAssertEqual(asking?.attentionKind, .question)
        XCTAssertEqual(engine.selectedWorkflowId, "claude-1")

        let finished = engine.complete(workflowId: "claude-1", status: .succeeded, now: t0.addingTimeInterval(10), autoFocusNextRunning: true)
        XCTAssertEqual(finished?.status, .succeeded)
        XCTAssertNil(finished?.attentionKind)
        XCTAssertEqual(engine.selectedWorkflowId, "grok-1")

        // If Claude declines AskUserQuestion and goes idle without firing Stop, hostIdleAt reconciles waitingForInput -> cancelled
        _ = engine.start(WorkflowDefinition(id: "claude-1", title: "Task B", brand: .claude, mode: .activity), now: t0.addingTimeInterval(11))
        _ = engine.recordActivity(
            workflowId: "claude-1",
            entryId: "ask-2",
            action: "AskUserQuestion",
            detail: "Pick option",
            status: .waitingForInput,
            attentionKind: .question,
            now: t0.addingTimeInterval(12)
        )
        let idleTab = DiscoveredTerminalTab(
            workflowId: "claude-1",
            tty: "ttys008",
            shellPid: 60880,
            pid: 61635,
            brand: .claude,
            title: "Task B",
            subtitle: nil,
            currentAction: "Task B",
            currentDetail: nil,
            isActivelyExecuting: false,
            hostIdleAt: t0.addingTimeInterval(13),
            startedAt: t0.addingTimeInterval(11),
            finishedAt: t0.addingTimeInterval(13)
        )
        _ = engine.reconcileDiscoveredTabs([idleTab], enabledBrand: { _ in true }, now: t0.addingTimeInterval(14))
        let settled = engine.activeWorkflows.first(where: { $0.id == "claude-1" })
        XCTAssertEqual(settled?.status, .cancelled)
        XCTAssertNil(settled?.attentionKind)
    }

    func testThreeSyncModesAndCommandFilteringPolicy() {
        let now = Date(timeIntervalSince1970: 10_000)

        let agentTab = DiscoveredTerminalTab(
            workflowId: "claude-aaa111",
            tty: "ttys001",
            shellPid: 100,
            pid: 101,
            brand: .claude,
            title: "Refactor Sync",
            subtitle: "NotchFlow",
            currentAction: "Read",
            currentDetail: nil,
            isActivelyExecuting: false,
            isIdleShell: false,
            rawCommand: "claude",
            terminalApp: .iterm2,
            windowId: "iterm2-w1",
            windowIndex: 1,
            tabIndex: 1,
            isInFocusedWindow: true,
            startedAt: now.addingTimeInterval(-30)
        )
        let idleShellTab = DiscoveredTerminalTab(
            workflowId: "term-tty-ttys002",
            tty: "ttys002",
            shellPid: 200,
            pid: 200,
            brand: .terminal,
            title: "NotchFlow",
            subtitle: nil,
            currentAction: "zsh",
            currentDetail: "NotchFlow",
            isActivelyExecuting: false,
            isIdleShell: true,
            rawCommand: nil,
            terminalApp: .ghostty,
            windowId: nil,
            isInFocusedWindow: true,
            startedAt: now
        )
        let shortCmdTab = DiscoveredTerminalTab(
            workflowId: "term-tty-ttys003",
            tty: "ttys003",
            shellPid: 300,
            pid: 301,
            brand: .node,
            title: "npm run lint",
            subtitle: "web",
            currentAction: "npm run lint",
            currentDetail: "npm run lint",
            isActivelyExecuting: true,
            isIdleShell: false,
            rawCommand: "npm run lint",
            terminalApp: .iterm2,
            windowId: "iterm2-w1",
            windowIndex: 1,
            tabIndex: 2,
            isInFocusedWindow: true,
            startedAt: now.addingTimeInterval(-1)
        )
        let longCmdTab = DiscoveredTerminalTab(
            workflowId: "term-tty-ttys004",
            tty: "ttys004",
            shellPid: 400,
            pid: 401,
            brand: .rust,
            title: "cargo build",
            subtitle: "core",
            currentAction: "cargo build",
            currentDetail: "cargo build",
            isActivelyExecuting: true,
            isIdleShell: false,
            rawCommand: "cargo build",
            terminalApp: .iterm2,
            windowId: "iterm2-w1",
            windowIndex: 1,
            tabIndex: 3,
            isInFocusedWindow: true,
            startedAt: now.addingTimeInterval(-6)
        )
        let ignoredCmdTab = DiscoveredTerminalTab(
            workflowId: "term-tty-ttys005",
            tty: "ttys005",
            shellPid: 500,
            pid: 501,
            brand: .terminal,
            title: "vim README.md",
            subtitle: nil,
            currentAction: "vim README.md",
            currentDetail: "vim README.md",
            isActivelyExecuting: true,
            isIdleShell: false,
            rawCommand: "vim README.md",
            terminalApp: .appleTerminal,
            windowId: "terminal-w2",
            windowIndex: 2,
            tabIndex: 1,
            isInFocusedWindow: false,
            startedAt: now.addingTimeInterval(-60)
        )

        let allTabs = [agentTab, idleShellTab, shortCmdTab, longCmdTab, ignoredCmdTab]

        // 1. Active Tasks Only: keeps AI agent + long command (>3s), hides idle shell, short command (1s), and ignored `vim`
        var activeEngine = WorkflowEngine()
        let activePolicy = TerminalVisibilityPolicy(
            syncMode: .activeTasksOnly,
            multiWindowPolicy: .flattenAll,
            minDurationSeconds: 3
        )
        _ = activeEngine.reconcileDiscoveredTabs(allTabs, policy: activePolicy, now: now)
        XCTAssertEqual(activeEngine.activeWorkflows.map(\.id).sorted(), ["claude-aaa111", "term-tty-ttys004"])

        // 2. Agents Only: keeps only AI agents
        var agentsEngine = WorkflowEngine()
        let agentsPolicy = TerminalVisibilityPolicy(syncMode: .agentsOnly)
        _ = agentsEngine.reconcileDiscoveredTabs(allTabs, policy: agentsPolicy, now: now)
        XCTAssertEqual(agentsEngine.activeWorkflows.map(\.id), ["claude-aaa111"])

        // 3. Mirror All Tabs: mirrors every open tab across terminals
        var mirrorEngine = WorkflowEngine()
        let mirrorPolicy = TerminalVisibilityPolicy(syncMode: .mirrorAllTabs)
        _ = mirrorEngine.reconcileDiscoveredTabs(allTabs, policy: mirrorPolicy, now: now)
        XCTAssertEqual(mirrorEngine.activeWorkflows.count, 5)

        // 4. Focused Window Only: filters background window tabs, but preserves urgent waitingForInput prompts
        var focusEngine = WorkflowEngine()
        let bgAgentTab = DiscoveredTerminalTab(
            workflowId: "grok-bg999",
            tty: "ttys009",
            shellPid: 900,
            pid: 901,
            brand: .grok,
            title: "Background Agent",
            subtitle: nil,
            currentAction: "Shell",
            currentDetail: nil,
            isActivelyExecuting: true,
            isIdleShell: false,
            rawCommand: "grok",
            terminalApp: .iterm2,
            windowId: "iterm2-w2",
            windowIndex: 2,
            tabIndex: 1,
            isInFocusedWindow: false,
            startedAt: now.addingTimeInterval(-20)
        )
        let focusPolicy = TerminalVisibilityPolicy(
            syncMode: .activeTasksOnly,
            multiWindowPolicy: .focusedWindowOnly,
            minDurationSeconds: 3
        )
        _ = focusEngine.reconcileDiscoveredTabs([agentTab, bgAgentTab], policy: focusPolicy, now: now)
        XCTAssertEqual(focusEngine.activeWorkflows.map(\.id), ["claude-aaa111"])

        // Urgent waitingForInput in background window must surface and not be pruned
        _ = focusEngine.start(WorkflowDefinition(id: "grok-bg999", title: "Background Agent", brand: .grok, mode: .activity), now: now)
        _ = focusEngine.recordActivity(
            workflowId: "grok-bg999",
            entryId: "perm-bg",
            action: "Shell",
            detail: "rm -rf dist",
            status: .waitingForInput,
            attentionKind: .permission,
            now: now
        )
        _ = focusEngine.reconcileDiscoveredTabs([agentTab, bgAgentTab], policy: focusPolicy, now: now.addingTimeInterval(1))
        XCTAssertTrue(focusEngine.activeWorkflows.contains(where: { $0.id == "grok-bg999" && $0.status == .waitingForInput }))

        // 5. Custom ignored commands rule matching
        var settings = NotchFlowSettings()
        settings.ignoredCommands = ["ls", "git status", "pytest"]
        XCTAssertTrue(settings.isCommandIgnored("ls -la"))
        XCTAssertTrue(settings.isCommandIgnored("FOO=1 git status -s"))
        XCTAssertTrue(settings.isCommandIgnored("/usr/bin/pytest tests/"))
        XCTAssertFalse(settings.isCommandIgnored("git commit -m 'hi'"))
    }

    func testExpandShortcutDefaultAndBackwardCompatibleDecoding() throws {
        // Legacy settings JSON without newer shortcut keys decodes cleanly with defaults
        let legacyJSON = #"{"language":"zh-Hans","islandEnabled":true}"#.data(using: .utf8)!
        let decodedLegacy = try JSONDecoder().decode(NotchFlowSettings.self, from: legacyJSON)
        XCTAssertEqual(decodedLegacy.toggleShortcut, .defaultToggleIsland)
        XCTAssertEqual(decodedLegacy.expandShortcut, .defaultToggleExpand)
        XCTAssertEqual(decodedLegacy.expandShortcut.displayLabel, "⌥⇧E")
        XCTAssertEqual(decodedLegacy.jumpShortcut, .defaultJumpToTerminal)
        XCTAssertEqual(decodedLegacy.jumpShortcut.displayLabel, "⌥⇧J")
        XCTAssertEqual(decodedLegacy.switchTabPrevShortcut, .defaultSwitchTabPrev)
        XCTAssertEqual(decodedLegacy.switchTabPrevShortcut.displayLabel, "⌥⇧←")
        XCTAssertEqual(decodedLegacy.switchTabNextShortcut, .defaultSwitchTabNext)
        XCTAssertEqual(decodedLegacy.switchTabNextShortcut.displayLabel, "⌥⇧→")
        XCTAssertEqual(decodedLegacy.switchWindowPrevShortcut, .defaultSwitchWindowPrev)
        XCTAssertEqual(decodedLegacy.switchWindowPrevShortcut.displayLabel, "⇧⌘←")
        XCTAssertEqual(decodedLegacy.switchWindowNextShortcut, .defaultSwitchWindowNext)
        XCTAssertEqual(decodedLegacy.switchWindowNextShortcut.displayLabel, "⇧⌘→")

        // Round-trip custom shortcuts
        var custom = NotchFlowSettings()
        custom.expandShortcut = ShortcutBinding(keyCode: 49, carbonModifiers: 2048, displayLabel: "⌥Space")
        custom.jumpShortcut = ShortcutBinding(keyCode: 17, carbonModifiers: 2048 | 512, displayLabel: "⌥⇧T")
        custom.switchWindowPrevShortcut = ShortcutBinding(keyCode: 123, carbonModifiers: 4096 | 256, displayLabel: "⌃⌘←")
        custom.switchWindowNextShortcut = ShortcutBinding(keyCode: 124, carbonModifiers: 4096 | 256, displayLabel: "⌃⌘→")
        custom.switchTabPrevShortcut = ShortcutBinding(keyCode: 33, carbonModifiers: 2048 | 512, displayLabel: "⌥⇧[")
        custom.switchTabNextShortcut = ShortcutBinding(keyCode: 30, carbonModifiers: 2048 | 512, displayLabel: "⌥⇧]")
        let encoded = try JSONEncoder().encode(custom)
        let roundTripped = try JSONDecoder().decode(NotchFlowSettings.self, from: encoded)
        XCTAssertEqual(roundTripped.expandShortcut, custom.expandShortcut)
        XCTAssertEqual(roundTripped.jumpShortcut, custom.jumpShortcut)
        XCTAssertEqual(roundTripped.switchWindowPrevShortcut, custom.switchWindowPrevShortcut)
        XCTAssertEqual(roundTripped.switchWindowNextShortcut, custom.switchWindowNextShortcut)
        XCTAssertEqual(roundTripped.switchTabPrevShortcut, custom.switchTabPrevShortcut)
        XCTAssertEqual(roundTripped.switchTabNextShortcut, custom.switchTabNextShortcut)
    }

    func testWindowAndTabCyclingShortcutsRespectPrioritizedOrder() {
        let now = Date(timeIntervalSince1970: 25_000)

        func makeState(id: String, win: String, status: WorkflowStatus) -> WorkflowState {
            var state = WorkflowState(from: WorkflowDefinition(id: id, title: id, brand: .grok, mode: .activity), now: now)
            state.terminalApp = .iterm2
            state.terminalWindowId = win
            state.status = status
            return state
        }

        // Window 1 has two completed tabs; Window 2 has a running tab and a completed tab; Window 3 has one completed tab
        let workflows = [
            makeState(id: "w1-t1", win: "win-1", status: .succeeded),
            makeState(id: "w1-t2", win: "win-1", status: .succeeded),
            makeState(id: "w2-t1", win: "win-2", status: .succeeded),
            makeState(id: "w2-t2", win: "win-2", status: .running),
            makeState(id: "w3-t1", win: "win-3", status: .succeeded)
        ]

        // Prioritized windows put win-2 (has running) ahead of win-1 and win-3
        let groups = WorkflowState.prioritizedWindowGroups(workflows)
        XCTAssertEqual(groups.map(\.key), ["win-2", "win-1", "win-3"])
        XCTAssertEqual(groups[0].items.map(\.id), ["w2-t2", "w2-t1"])

        // Right (+1) and left (-1) window switching
        XCTAssertEqual(WorkflowState.adjacentWindowWorkflowId(in: workflows, currentId: "w2-t2", step: 1), "w1-t1")
        XCTAssertEqual(WorkflowState.adjacentWindowWorkflowId(in: workflows, currentId: "w2-t2", step: -1), "w3-t1")
        XCTAssertEqual(WorkflowState.adjacentWindowWorkflowId(in: workflows, currentId: "w1-t1", step: -1), "w2-t2")

        // In groupByWindow mode, left/right tab switching stays within the active window
        XCTAssertEqual(WorkflowState.adjacentTabWorkflowId(in: workflows, currentId: "w2-t2", multiWindowPolicy: .groupByWindow, step: 1), "w2-t1")
        XCTAssertEqual(WorkflowState.adjacentTabWorkflowId(in: workflows, currentId: "w2-t2", multiWindowPolicy: .groupByWindow, step: -1), "w2-t1")
        XCTAssertEqual(WorkflowState.adjacentTabWorkflowId(in: workflows, currentId: "w2-t1", multiWindowPolicy: .groupByWindow, step: -1), "w2-t2")

        // In flattenAll mode, left/right tab switching traverses all prioritized tabs across windows
        XCTAssertEqual(WorkflowState.adjacentTabWorkflowId(in: workflows, currentId: "w2-t2", multiWindowPolicy: .flattenAll, step: 1), "w1-t1")
        XCTAssertEqual(WorkflowState.adjacentTabWorkflowId(in: workflows, currentId: "w2-t2", multiWindowPolicy: .flattenAll, step: -1), "w3-t1")
    }

    func testPrioritizedForDisplayPutsActiveAndWaitingTabsFirst() {
        let now = Date(timeIntervalSince1970: 20_000)

        func makeState(id: String, status: WorkflowStatus, tty: String) -> WorkflowState {
            var state = WorkflowState(from: WorkflowDefinition(id: id, title: id, brand: .grok, mode: .activity), now: now)
            state.terminalTTY = tty
            state.status = status
            return state
        }

        let input = [
            makeState(id: "tab-1-done", status: .succeeded, tty: "ttys001"),
            makeState(id: "tab-2-cancelled", status: .cancelled, tty: "ttys002"),
            makeState(id: "tab-3-running-a", status: .running, tty: "ttys003"),
            makeState(id: "tab-4-done-b", status: .succeeded, tty: "ttys004"),
            makeState(id: "tab-5-waiting", status: .waitingForInput, tty: "ttys005"),
            makeState(id: "tab-6-running-b", status: .running, tty: "ttys006"),
            makeState(id: "tab-7-failed", status: .failed, tty: "ttys007")
        ]

        let sorted = WorkflowState.prioritizedForDisplay(input)
        XCTAssertEqual(
            sorted.map(\.id),
            [
                "tab-5-waiting",
                "tab-3-running-a",
                "tab-6-running-b",
                "tab-7-failed",
                "tab-1-done",
                "tab-4-done-b",
                "tab-2-cancelled"
            ]
        )
        // Unique identity & TTY mapping remain intact after reordering
        XCTAssertEqual(sorted.first(where: { $0.id == "tab-3-running-a" })?.terminalTTY, "ttys003")
        XCTAssertEqual(sorted.first(where: { $0.id == "tab-5-waiting" })?.terminalTTY, "ttys005")
    }

    func testNestedPtyAndBackgroundClaudeWorkerExcludedFromTerminalTabs() {
        // Real iTerm2 hierarchy: iTerm2(817) -> iTermServer(1845) -> login(90744, ttys006) -> zsh(90745, ttys006) -> claude(91199, ttys006)
        // Nested background PTY spawned by Claude: claude(91199, ttys006) -> daemon(17325, no tty) -> bg-pty-host(17351, no tty) -> worker(17398, ttys007)
        let tty6: dev_t = 0x1000_0006
        let tty7: dev_t = 0x1000_0007
        let tty1: dev_t = 0x1000_0001
        let nodes: [TerminalSessionDiscovery.ProcessTreeNode] = [
            .init(pid: 817, ppid: 1, ttyDev: -1, comm: "iTerm2"),
            .init(pid: 1845, ppid: 817, ttyDev: -1, comm: "iTermServer-3.7"),
            .init(pid: 90744, ppid: 1845, ttyDev: tty6, comm: "login"),
            .init(pid: 90745, ppid: 90744, ttyDev: tty6, comm: "-zsh"),
            .init(pid: 91199, ppid: 90745, ttyDev: tty6, comm: "claude"),
            .init(pid: 17325, ppid: 91199, ttyDev: -1, comm: "claude"),
            .init(pid: 17342, ppid: 17325, ttyDev: -1, comm: "claude"),
            .init(pid: 17344, ppid: 17342, ttyDev: tty1, comm: "claude"),
            .init(pid: 17351, ppid: 17325, ttyDev: -1, comm: "claude"),
            .init(pid: 17398, ppid: 17351, ttyDev: tty7, comm: "2.1.351")
        ]

        // Interactive tab on ttys006 resolves cleanly to iTerm2
        XCTAssertEqual(
            TerminalSessionDiscovery.resolveOwnerTerminal(pid: 91199, ttyDev: tty6, nodes: nodes),
            .iterm2
        )
        // Nested background PTYs on ttys001 and ttys007 have an ancestor owning ttys006 -> must be excluded
        XCTAssertNil(
            TerminalSessionDiscovery.resolveOwnerTerminal(pid: 17344, ttyDev: tty1, nodes: nodes)
        )
        XCTAssertNil(
            TerminalSessionDiscovery.resolveOwnerTerminal(pid: 17398, ttyDev: tty7, nodes: nodes)
        )

        // Claude session JSON background worker classification
        let interactiveJSON = #"{"pid":91199,"sessionId":"4e455301","kind":"interactive","status":"busy"}"#.data(using: .utf8)!
        let bgJobJSON = #"{"pid":17398,"sessionId":"874ec69f","kind":"bg","status":"busy"}"#.data(using: .utf8)!
        let spareJSON = #"{"pid":17344,"sessionId":"4e93018b","kind":"bg","spare":true,"unwatched":true,"status":"idle"}"#.data(using: .utf8)!
        XCTAssertFalse(TerminalSessionDiscovery.isBackgroundClaudeSessionJSON(interactiveJSON))
        XCTAssertTrue(TerminalSessionDiscovery.isBackgroundClaudeSessionJSON(bgJobJSON))
        XCTAssertTrue(TerminalSessionDiscovery.isBackgroundClaudeSessionJSON(spareJSON))
    }

    func testActivityCompletionSummaryAndSeededRecentHistory() {
        var engine = WorkflowEngine()
        let t0 = Date(timeIntervalSince1970: 30_000)

        // Activity mode workflow records tool steps then completes with assistant summary
        _ = engine.start(WorkflowDefinition(
            id: "grok-summary",
            title: "优化路由跳转",
            subtitle: "AIAIG_Web",
            brand: .grok,
            mode: .activity,
            currentAction: "检查路由配置"
        ), now: t0)
        _ = engine.recordActivity(
            workflowId: "grok-summary",
            entryId: "tool-1",
            action: "read_file",
            detail: "route-feedback.tsx",
            status: .succeeded,
            now: t0.addingTimeInterval(2)
        )
        let finished = engine.complete(
            workflowId: "grok-summary",
            status: .succeeded,
            message: "已完成审查、提交与 PR #164",
            now: t0.addingTimeInterval(8)
        )
        XCTAssertEqual(finished?.liveActionTitle, "已完成审查、提交与 PR #164")
        XCTAssertEqual(finished?.statusMessage, "已完成审查、提交与 PR #164")
        XCTAssertEqual(finished?.activityLog.last?.label, "read_file")
        XCTAssertEqual(finished?.activityLog.last?.detail, "route-feedback.tsx")

        // Cancellation promotes cancellation message into hero action instead of leaving stale tool call
        _ = engine.start(WorkflowDefinition(
            id: "grok-cancel",
            title: "测试任务",
            subtitle: "NotchFlow",
            brand: .grok,
            mode: .activity,
            currentAction: "read_file",
            currentDetail: "HookBridge.swift"
        ), now: t0.addingTimeInterval(10))
        let cancelled = engine.complete(
            workflowId: "grok-cancel",
            status: .cancelled,
            message: "Cancelled by user",
            now: t0.addingTimeInterval(15)
        )
        XCTAssertEqual(cancelled?.status, .cancelled)
        XCTAssertEqual(cancelled?.liveActionTitle, "Cancelled by user")
        XCTAssertEqual(cancelled?.activityLog.first?.status, .skipped)

        // Seeding a discovered tab restores recentActivities & persisted terminal status
        let recent = [
            ActivityEntry(id: "e1", label: "Bash", detail: "git diff --name-only", status: .succeeded, timestamp: t0),
            ActivityEntry(id: "e2", label: "Bash", detail: "Verify PR body and URL", status: .succeeded, timestamp: t0.addingTimeInterval(4))
        ]
        let seededTab = DiscoveredTerminalTab(
            workflowId: "claude-seed1234",
            tty: "ttys006",
            pid: 91199,
            brand: .claude,
            title: "aiaig.com 路由跳转卡顿",
            subtitle: "AIAIG_Web",
            currentAction: "PR #164 已创建并验证通过",
            currentDetail: nil,
            recentActivities: recent,
            isActivelyExecuting: false,
            terminalStatus: .succeeded,
            statusMessage: "PR #164 已创建并验证通过",
            startedAt: t0,
            finishedAt: t0.addingTimeInterval(10)
        )
        XCTAssertTrue(engine.seedDiscoveredTab(seededTab, now: t0.addingTimeInterval(11)))
        let seededState = engine.activeWorkflows.first(where: { $0.id == "claude-seed1234" })
        XCTAssertEqual(seededState?.status, .succeeded)
        XCTAssertEqual(seededState?.liveActionTitle, "PR #164 已创建并验证通过")
        XCTAssertEqual(seededState?.activityLog.count, 2)
        XCTAssertEqual(seededState?.activityLog.last?.detail, "Verify PR body and URL")
    }

    func testPiTranscriptTailParsingAndSummaryBackfill() {
        let piJSONL = """
        {"type":"session","version":3,"id":"sess-1","timestamp":"2026-12-11T09:08:02.501Z","cwd":"/tmp/demo"}
        {"type":"message","id":"m1","timestamp":"2026-12-11T09:08:02.539Z","message":{"role":"user","content":[{"type":"text","text":"列出当前目录文件并读取 a.txt"}]}}
        {"type":"message","id":"m2","timestamp":"2026-12-11T09:08:05.847Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"call_1","name":"bash","arguments":{"command":"ls -la"}},{"type":"toolCall","id":"call_2","name":"read","arguments":{"path":"/tmp/demo/a.txt"}}]}}
        {"type":"message","id":"m3","timestamp":"2026-12-11T09:08:05.860Z","message":{"role":"toolResult","toolCallId":"call_1","toolName":"bash","isError":false}}
        {"type":"message","id":"m4","timestamp":"2026-12-11T09:08:05.861Z","message":{"role":"toolResult","toolCallId":"call_2","toolName":"read","isError":true}}
        {"type":"message","id":"m5","timestamp":"2026-12-11T09:08:09.260Z","message":{"role":"assistant","content":[{"type":"text","text":"当前目录下读取 `a.txt` 失败，文件不存在。"}]}}
        """

        let parsed = TerminalSessionDiscovery.parsePiTranscriptText(piJSONL)
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.title, "列出当前目录文件并读取 a.txt")
        XCTAssertEqual(parsed?.summary, "当前目录下读取 a.txt 失败，文件不存在。")
        XCTAssertEqual(parsed?.activities.count, 2)
        XCTAssertEqual(parsed?.activities[0].label, "bash")
        XCTAssertEqual(parsed?.activities[0].detail, "ls -la")
        XCTAssertEqual(parsed?.activities[0].status, .succeeded)
        XCTAssertEqual(parsed?.activities[1].label, "read")
        XCTAssertEqual(parsed?.activities[1].detail, "a.txt")
        XCTAssertEqual(parsed?.activities[1].status, .failed)

        // Reconciling a settled card without statusMessage backfills summary from discovered tab
        var engine = WorkflowEngine()
        let now = Date(timeIntervalSince1970: 40_000)
        _ = engine.start(WorkflowDefinition(
            id: "pi-pi-96399",
            title: "列出当前目录文件",
            subtitle: "demo",
            brand: .pi,
            mode: .activity,
            currentAction: "read",
            currentDetail: "a.txt"
        ), now: now)
        _ = engine.complete(workflowId: "pi-pi-96399", status: .succeeded, message: nil, now: now.addingTimeInterval(3))
        XCTAssertNil(engine.activeWorkflows.first?.statusMessage)

        let enrichedTab = DiscoveredTerminalTab(
            workflowId: "pi-pi-96399",
            tty: "ttys011",
            pid: 96399,
            brand: .pi,
            title: "列出当前目录文件",
            subtitle: "demo",
            currentAction: "当前目录下读取 a.txt 失败，文件不存在。",
            currentDetail: nil,
            recentActivities: parsed?.activities ?? [],
            isActivelyExecuting: false,
            terminalStatus: .succeeded,
            statusMessage: "当前目录下读取 a.txt 失败，文件不存在。",
            startedAt: now,
            finishedAt: now.addingTimeInterval(3)
        )
        _ = engine.reconcileDiscoveredTabs([enrichedTab], enabledBrand: { _ in true }, now: now.addingTimeInterval(5))
        let updated = engine.activeWorkflows.first(where: { $0.id == "pi-pi-96399" })
        XCTAssertEqual(updated?.statusMessage, "当前目录下读取 a.txt 失败，文件不存在。")
        XCTAssertEqual(updated?.liveActionTitle, "当前目录下读取 a.txt 失败，文件不存在。")
        XCTAssertEqual(updated?.activityLog.count, 2)
    }

    func testAntigravityAndCodexManagedWorkflowIdsAndIntegrationTargets() {
        XCTAssertTrue(IntegrationTarget.antigravity.isNativeHook)
        XCTAssertTrue(IntegrationTarget.codex.isNativeHook)
        XCTAssertTrue(WorkflowEngine.isManagedTerminalWorkflowId("antigravity-65137a52-e89c-4d"))
        XCTAssertTrue(WorkflowEngine.isManagedTerminalWorkflowId("codex-01a12f6e-6325-7d"))
    }

    func testAntigravitySQLiteWaitingPermissionDetectionAndRecovery() throws {
        // 1. Build a minimal synthetic Antigravity conversation SQLite DB whose latest step is WAITING (status = 9)
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("notchflow-agy-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let convId = "test-conv-1234"
        let dbURL = tmpDir.appendingPathComponent("\(convId).db")

        // Encode protobuf: field 4 (toolCall) -> { field 1: callId, field 2: "run_command", field 3: argsJSON }
        func encodeVarint(_ v: Int) -> Data {
            var val = v
            var out = Data()
            repeat {
                var byte = UInt8(val & 0x7F)
                val >>= 7
                if val != 0 { byte |= 0x80 }
                out.append(byte)
            } while val != 0
            return out
        }
        func encodeBytesField(_ fieldNum: Int, _ payload: Data) -> Data {
            var out = encodeVarint((fieldNum << 3) | 2)
            out.append(encodeVarint(payload.count))
            out.append(payload)
            return out
        }
        var toolCall = Data()
        toolCall.append(encodeBytesField(1, Data("call_999".utf8)))
        toolCall.append(encodeBytesField(2, Data("run_command".utf8)))
        toolCall.append(encodeBytesField(3, Data(#"{"CommandLine":"git fetch origin && git status"}"#.utf8)))
        let metadataBlob = encodeBytesField(4, toolCall)

        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE steps (idx INTEGER PRIMARY KEY, step_type INTEGER, status INTEGER, metadata BLOB);", nil, nil, nil), SQLITE_OK)

        var insertStmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, "INSERT INTO steps (idx, step_type, status, metadata) VALUES (?, ?, ?, ?);", -1, &insertStmt, nil), SQLITE_OK)
        sqlite3_bind_int(insertStmt, 1, 2)
        sqlite3_bind_int(insertStmt, 2, 132)
        sqlite3_bind_int(insertStmt, 3, 9) // CORTEX_STEP_STATUS_WAITING
        _ = metadataBlob.withUnsafeBytes { raw in
            sqlite3_bind_blob(insertStmt, 4, raw.baseAddress, Int32(metadataBlob.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        XCTAssertEqual(sqlite3_step(insertStmt), SQLITE_DONE)
        sqlite3_finalize(insertStmt)

        let waiting = TerminalSessionDiscovery.inspectAntigravityWaitingState(
            conversationId: convId,
            conversationsDir: tmpDir
        )
        XCTAssertNotNil(waiting)
        XCTAssertEqual(waiting?.kind, .permission)
        XCTAssertEqual(waiting?.action, "run_command")
        XCTAssertEqual(waiting?.detail, "git fetch origin && git status")

        // 2. Reconcile transitions existing running Antigravity workflow into `.waitingForInput(.permission)` and auto-focuses it
        var engine = WorkflowEngine()
        let t0 = Date(timeIntervalSince1970: 50_000)
        _ = engine.start(WorkflowDefinition(id: "grok-other", title: "Other Task", brand: .grok, mode: .activity), now: t0)
        _ = engine.start(WorkflowDefinition(id: "antigravity-test-conv-1234", title: "查看分支", brand: .antigravity, mode: .activity, currentAction: "run_command"), now: t0)
        engine.select(workflowId: "grok-other")

        let waitingTab = DiscoveredTerminalTab(
            workflowId: "antigravity-test-conv-1234",
            tty: "ttys004",
            pid: 54321,
            brand: .antigravity,
            title: "查看分支",
            subtitle: "repo",
            currentAction: "run_command",
            currentDetail: "git fetch origin && git status",
            isActivelyExecuting: true,
            attentionKind: .permission,
            startedAt: t0
        )
        _ = engine.reconcileDiscoveredTabs([waitingTab], enabledBrand: { _ in true }, now: t0.addingTimeInterval(2))
        let paused = engine.activeWorkflows.first(where: { $0.id == "antigravity-test-conv-1234" })
        XCTAssertEqual(paused?.status, .waitingForInput)
        XCTAssertEqual(paused?.attentionKind, .permission)
        XCTAssertEqual(engine.selectedWorkflowId, "antigravity-test-conv-1234")

        // 3. Once user approves and step flips from 9 (WAITING) -> 2 (RUNNING), inspect returns nil and engine recovers to `.running`
        XCTAssertEqual(sqlite3_exec(db, "UPDATE steps SET status = 2 WHERE idx = 2;", nil, nil, nil), SQLITE_OK)
        XCTAssertNil(TerminalSessionDiscovery.inspectAntigravityWaitingState(conversationId: convId, conversationsDir: tmpDir))

        let resumedTab = DiscoveredTerminalTab(
            workflowId: "antigravity-test-conv-1234",
            tty: "ttys004",
            pid: 54321,
            brand: .antigravity,
            title: "查看分支",
            subtitle: "repo",
            currentAction: "run_command",
            currentDetail: "git fetch origin && git status",
            isActivelyExecuting: true,
            liveSignal: .running,
            startedAt: t0
        )
        _ = engine.reconcileDiscoveredTabs([resumedTab], enabledBrand: { _ in true }, now: t0.addingTimeInterval(5))
        let running = engine.activeWorkflows.first(where: { $0.id == "antigravity-test-conv-1234" })
        XCTAssertEqual(running?.status, .running)
        XCTAssertNil(running?.attentionKind)
    }

    func testHostLiveSignalPriorityAndTransitions() {
        var engine = WorkflowEngine()
        let t0 = Date(timeIntervalSince1970: 60_000)

        // Start a brand-agnostic workflow that enters waitingForInput via Hook IPC
        _ = engine.start(WorkflowDefinition(
            id: "grok-signal-test",
            title: "Signal Test",
            brand: .grok,
            mode: .activity,
            currentAction: "Shell"
        ), now: t0)
        _ = engine.recordActivity(
            workflowId: "grok-signal-test",
            entryId: "perm-1",
            action: "Shell",
            detail: "rm -rf build",
            status: .waitingForInput,
            attentionKind: .permission,
            now: t0.addingTimeInterval(1)
        )

        // 1. `.none` must NOT interfere with Hook IPC `.waitingForInput`
        let noneTab = DiscoveredTerminalTab(
            workflowId: "grok-signal-test",
            tty: "ttys008",
            pid: 70001,
            brand: .grok,
            title: "Signal Test",
            subtitle: nil,
            currentAction: "Shell",
            currentDetail: "rm -rf build",
            isActivelyExecuting: true,
            liveSignal: HostLiveSignal.none,
            startedAt: t0
        )
        _ = engine.reconcileDiscoveredTabs([noneTab], enabledBrand: { _ in true }, now: t0.addingTimeInterval(2))
        XCTAssertEqual(engine.activeWorkflows.first?.status, .waitingForInput)
        XCTAssertEqual(engine.activeWorkflows.first?.attentionKind, .permission)

        // 2. `.running` authoritatively clears `.waitingForInput` -> `.running` for ANY brand
        let runningTab = DiscoveredTerminalTab(
            workflowId: "grok-signal-test",
            tty: "ttys008",
            pid: 70001,
            brand: .grok,
            title: "Signal Test",
            subtitle: nil,
            currentAction: "Shell",
            currentDetail: "rm -rf build",
            isActivelyExecuting: true,
            liveSignal: .running,
            startedAt: t0
        )
        _ = engine.reconcileDiscoveredTabs([runningTab], enabledBrand: { _ in true }, now: t0.addingTimeInterval(3))
        XCTAssertEqual(engine.activeWorkflows.first?.status, .running)
        XCTAssertNil(engine.activeWorkflows.first?.attentionKind)

        // 3. `.waiting` elevates `.running` -> `.waitingForInput` with updated action/detail
        let waitingTab = DiscoveredTerminalTab(
            workflowId: "grok-signal-test",
            tty: "ttys008",
            pid: 70001,
            brand: .grok,
            title: "Signal Test",
            subtitle: nil,
            currentAction: "Shell",
            currentDetail: nil,
            isActivelyExecuting: true,
            liveSignal: .waiting(kind: .confirmation, action: "SwitchMode", detail: "plan"),
            startedAt: t0
        )
        _ = engine.reconcileDiscoveredTabs([waitingTab], enabledBrand: { _ in true }, now: t0.addingTimeInterval(4))
        XCTAssertEqual(engine.activeWorkflows.first?.status, .waitingForInput)
        XCTAssertEqual(engine.activeWorkflows.first?.attentionKind, .confirmation)
        XCTAssertEqual(engine.activeWorkflows.first?.currentAction, "SwitchMode")
        XCTAssertEqual(engine.activeWorkflows.first?.currentDetail, "plan")

        // 4. `.idle(since:)` older than updatedAt - 0.5 is ignored; newer settles `.waitingForInput` -> `.cancelled`
        let staleIdleTab = DiscoveredTerminalTab(
            workflowId: "grok-signal-test",
            tty: "ttys008",
            pid: 70001,
            brand: .grok,
            title: "Signal Test",
            subtitle: nil,
            currentAction: "SwitchMode",
            currentDetail: "plan",
            isActivelyExecuting: true,
            liveSignal: .idle(since: t0.addingTimeInterval(2)),
            startedAt: t0
        )
        _ = engine.reconcileDiscoveredTabs([staleIdleTab], enabledBrand: { _ in true }, now: t0.addingTimeInterval(5))
        XCTAssertEqual(engine.activeWorkflows.first?.status, .waitingForInput)

        let freshIdleTab = DiscoveredTerminalTab(
            workflowId: "grok-signal-test",
            tty: "ttys008",
            pid: 70001,
            brand: .grok,
            title: "Signal Test",
            subtitle: nil,
            currentAction: "SwitchMode",
            currentDetail: "plan",
            isActivelyExecuting: true,
            liveSignal: .idle(since: t0.addingTimeInterval(6)),
            startedAt: t0
        )
        _ = engine.reconcileDiscoveredTabs([freshIdleTab], enabledBrand: { _ in true }, now: t0.addingTimeInterval(6))
        XCTAssertEqual(engine.activeWorkflows.first?.status, .cancelled)
    }

    func testAgentAdapterRegistryLookupAndWatchFingerprintShortCircuit() throws {
        // Registered adapters resolve; non-adapter brands cleanly return nil
        XCTAssertNotNil(AgentAdapterRegistry.adapter(for: .grok))
        XCTAssertNotNil(AgentAdapterRegistry.adapter(for: .claude))
        XCTAssertNotNil(AgentAdapterRegistry.adapter(for: .pi))
        XCTAssertNotNil(AgentAdapterRegistry.adapter(for: .antigravity))
        XCTAssertNotNil(AgentAdapterRegistry.adapter(for: .codex))
        XCTAssertNotNil(AgentAdapterRegistry.adapter(for: .deepseek))
        XCTAssertNil(AgentAdapterRegistry.adapter(for: .node))
        XCTAssertNil(AgentAdapterRegistry.adapter(for: .terminal))

        // Build synthetic home dir with both Claude sessions and Antigravity conversation DBs
        let tmpHome = FileManager.default.temporaryDirectory
            .appendingPathComponent("notchflow-reg-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: tmpHome.appendingPathComponent(".claude/sessions"),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: tmpHome.appendingPathComponent(".gemini/antigravity-cli/conversations"),
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: tmpHome) }

        try "{}".write(
            to: tmpHome.appendingPathComponent(".claude/sessions/1234.json"),
            atomically: true,
            encoding: .utf8
        )
        try Data([0x01, 0x02]).write(
            to: tmpHome.appendingPathComponent(".gemini/antigravity-cli/conversations/conv1.db")
        )

        // Idle (no active brands) -> zero entries (short-circuited)
        XCTAssertTrue(AgentAdapterRegistry.watchFingerprints(activeBrands: [], homeDir: tmpHome).isEmpty)

        // Only Claude active -> only `agent:claude:` entries emitted
        let claudeOnly = AgentAdapterRegistry.watchFingerprints(activeBrands: [.claude], homeDir: tmpHome)
        XCTAssertEqual(claudeOnly.count, 1)
        XCTAssertTrue(claudeOnly[0].hasPrefix("agent:claude:1234.json:"))

        // Only Antigravity active -> only `agent:antigravity:` entries emitted
        let agyOnly = AgentAdapterRegistry.watchFingerprints(activeBrands: [.antigravity], homeDir: tmpHome)
        XCTAssertEqual(agyOnly.count, 1)
        XCTAssertTrue(agyOnly[0].hasPrefix("agent:antigravity:conv1.db:"))

        // Process comm matching detects wrapped/native runtimes without scanning unrelated brands
        XCTAssertEqual(AgentAdapterRegistry.activeBrands(forProcessComms: ["-zsh", "git"]), [])
        XCTAssertEqual(AgentAdapterRegistry.activeBrands(forProcessComms: ["2.1.351"]), [.claude])
        XCTAssertEqual(AgentAdapterRegistry.activeBrands(forProcessComms: ["agy"]), [.antigravity])
        let commands = ["Codex", "CODEX", "grok-build", "pi-agent", "deepseek", "Claude", "agy", "git", "-zsh"]
        XCTAssertEqual(AgentAdapterRegistry.activeBrands(forProcessComms: commands),
                       [.codex, .grok, .pi, .deepseek, .claude, .antigravity])
        XCTAssertEqual(AgentAdapterRegistry.activeBrands(forProcessComms: ["/usr/bin/codex", "pi --help"]), [.codex, .pi])
    }

    func testNativeHookInstallableAdaptersInstallCheckUninstallRoundTrip() throws {
        let tmpHome = FileManager.default.temporaryDirectory
            .appendingPathComponent("notchflow-hook-install-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpHome, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpHome) }

        let ctx = IntegrationInstallContext(
            homeDir: tmpHome,
            hookCommandPath: "/usr/local/bin/notchflow"
        )

        // Pre-seed an unrelated user setting in Claude settings.json to verify non-destructive merge/uninstall
        let claudeDir = tmpHome.appendingPathComponent(".claude")
        try FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)
        let seedClaude = #"{"theme":"dark","hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo user"}]}]}}"#
        try seedClaude.write(to: claudeDir.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)

        let nativeTargets: [IntegrationTarget] = [.grok, .claude, .pi, .antigravity, .codex]
        XCTAssertNil(AgentAdapterRegistry.hookInstaller(for: .iterm2Zsh))
        XCTAssertFalse(IntegrationTarget.iterm2Zsh.isNativeHook)

        for target in nativeTargets {
            XCTAssertTrue(target.isNativeHook, "\(target.rawValue) should report isNativeHook == true")
            guard let installer = AgentAdapterRegistry.hookInstaller(for: target) else {
                XCTFail("Missing NativeHookInstallable adapter for \(target.rawValue)")
                continue
            }

            // Before install
            let before = installer.checkIntegration(context: ctx)
            XCTAssertEqual(before.target, target)
            XCTAssertFalse(before.installed, "\(target.rawValue) should not be installed initially")

            // Install -> check reports installed
            _ = try installer.installIntegration(context: ctx)
            let afterInstall = installer.checkIntegration(context: ctx)
            XCTAssertTrue(afterInstall.installed, "\(target.rawValue) should report installed after installIntegration")

            // Uninstall -> check reports not installed
            _ = try installer.uninstallIntegration(context: ctx)
            let afterUninstall = installer.checkIntegration(context: ctx)
            XCTAssertFalse(afterUninstall.installed, "\(target.rawValue) should report not installed after uninstallIntegration")
        }

        // Verify Claude's unrelated user setting and third-party hook survived install + uninstall intact
        let claudeData = try Data(contentsOf: claudeDir.appendingPathComponent("settings.json"))
        let claudeRoot = try XCTUnwrap(JSONSerialization.jsonObject(with: claudeData) as? [String: Any])
        XCTAssertEqual(claudeRoot["theme"] as? String, "dark")
        let claudeHooks = try XCTUnwrap(claudeRoot["hooks"] as? [String: Any])
        let stopGroups = try XCTUnwrap(claudeHooks["Stop"] as? [[String: Any]])
        XCTAssertEqual(stopGroups.count, 1)
    }

    func testPrioritizedForCompactStackOrdersWaitingFailedRunningSucceededCancelled() {
        let now = Date(timeIntervalSince1970: 50_000)
        var engine = WorkflowEngine()
        _ = engine.start(WorkflowDefinition(id: "wf-done", title: "Done", brand: .pi, mode: .activity), now: now)
        _ = engine.complete(workflowId: "wf-done", status: .succeeded, message: "ok", now: now.addingTimeInterval(2))

        _ = engine.start(WorkflowDefinition(id: "wf-run-1", title: "Run 1", brand: .claude, mode: .activity), now: now)
        _ = engine.start(WorkflowDefinition(id: "wf-run-2", title: "Run 2", brand: .grok, mode: .activity), now: now)
        _ = engine.start(WorkflowDefinition(id: "wf-wait", title: "Wait", brand: .codex, mode: .activity), now: now)
        _ = engine.recordActivity(workflowId: "wf-wait", action: "Confirm", status: .waitingForInput, attentionKind: .permission, now: now)

        _ = engine.start(WorkflowDefinition(id: "wf-fail", title: "Fail", brand: .antigravity, mode: .activity), now: now)
        _ = engine.complete(workflowId: "wf-fail", status: .failed, message: "err", now: now.addingTimeInterval(3))

        _ = engine.start(WorkflowDefinition(id: "wf-cancel", title: "Cancel", brand: .terminal, mode: .activity), now: now)
        _ = engine.complete(workflowId: "wf-cancel", status: .cancelled, message: "abort", now: now.addingTimeInterval(4))

        let ordered = WorkflowState.prioritizedForCompactStack(engine.activeWorkflows, preferredId: "wf-run-1")
        XCTAssertEqual(ordered.map(\.id), ["wf-wait", "wf-fail", "wf-run-1", "wf-run-2", "wf-done", "wf-cancel"])

        // When only running tasks exist, preferredId rises to the top of the stack
        let runningOnly = engine.activeWorkflows.filter { $0.status == .running }
        let orderedRunning = WorkflowState.prioritizedForCompactStack(runningOnly, preferredId: "wf-run-1")
        XCTAssertEqual(orderedRunning.first?.id, "wf-run-1")
    }

    func testEnabledHostAppsBackwardCompatibleDecodingAndReconcileEviction() throws {
        // Legacy settings JSON without enabledHostApps defaults all HostAppKinds to enabled
        let legacyJSON = #"{"language":"zh-Hans","islandEnabled":true}"#
        let decoded = try JSONDecoder().decode(NotchFlowSettings.self, from: Data(legacyJSON.utf8))
        for app in HostAppKind.allCases {
            XCTAssertTrue(decoded.isHostAppEnabled(app), "\(app.rawValue) should default to enabled")
        }

        // Disabling Orca suppresses fingerprint/discovery and evicts existing Orca workflows
        var settings = decoded
        settings.setHostApp(.orca, enabled: false)
        XCTAssertFalse(settings.isHostAppEnabled(.orca))
        XCTAssertTrue(settings.isHostAppEnabled(.cursor))

        let orcaProcs = [HostProcessSnapshot(pid: 59043, ppid: 1, comm: "Orca")]
        let fpDisabled = HostAppAdapterRegistry.watchFingerprints(
            in: orcaProcs,
            enabledHostApps: settings.enabledHostAppSet
        )
        XCTAssertEqual(fpDisabled, ["ade:orca:running:0"])

        var engine = WorkflowEngine()
        let now = Date(timeIntervalSince1970: 70_000)
        _ = engine.start(WorkflowDefinition(
            id: "pi-orca-1",
            title: "Orca Task",
            brand: .pi,
            mode: .activity,
            hostApp: .orca
        ), now: now)
        _ = engine.start(WorkflowDefinition(
            id: "claude-cursor-1",
            title: "Cursor Task",
            brand: .claude,
            mode: .activity,
            hostApp: .cursor
        ), now: now)

        let policy = TerminalVisibilityPolicy(settings: settings)
        _ = engine.reconcileDiscoveredTabs(
            [],
            policy: policy,
            authoritativeHosts: HostAppAdapterRegistry.authoritativeHosts,
            now: now.addingTimeInterval(1)
        )
        XCTAssertEqual(engine.activeWorkflows.map(\.id), ["claude-cursor-1"])
    }
}

final class UnixSocketIPCTests: XCTestCase {
    func testEndToEndSocketCommunicationAndConcurrency() async throws {
        let tempSocket = "/tmp/notchflow-test-\(UUID().uuidString.prefix(8)).sock"
        let stateBox = EngineActor()

        let server = UnixSocketServer(socketPath: tempSocket) { request in
            await stateBox.handle(request)
        }
        try server.start()
        defer { server.stop() }

        let pingResp = try UnixSocketClient.sendOnce(.ping, socketPath: tempSocket)
        XCTAssertEqual(pingResp?.ok, true)
        XCTAssertEqual(pingResp?.activeCount, 0)

        // Persistent streaming client
        let streamClient = UnixSocketClient(socketPath: tempSocket)
        try streamClient.connect()
        defer { streamClient.disconnect() }

        let startResp = try streamClient.send(.start(workflow: WorkflowDefinition(
            id: "ipc-wf",
            title: "IPC Streaming",
            steps: [
                WorkflowStepDefinition(id: "one", title: "One"),
                WorkflowStepDefinition(id: "two", title: "Two")
            ]
        )))
        XCTAssertEqual(startResp?.activeCount, 1)

        // Concurrent burst from multiple short-lived clients
        let errorBox = ErrorBox()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            let group = DispatchGroup()
            for i in 1...10 {
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    defer { group.leave() }
                    do {
                        let p = Double(i) / 10.0
                        _ = try UnixSocketClient.sendOnce(
                            .step(workflowId: "ipc-wf", stepId: "one", status: .running, progress: p, detail: "chunk \(i)", title: nil),
                            socketPath: tempSocket
                        )
                    } catch {
                        errorBox.record(error)
                    }
                }
            }
            group.notify(queue: .global()) {
                cont.resume()
            }
        }
        if let burstError = errorBox.firstError {
            throw burstError
        }

        _ = try streamClient.send(.finish(workflowId: "ipc-wf", message: "all good"))

        let snapshot = await stateBox.snapshot()
        XCTAssertEqual(snapshot.primaryWorkflow?.status, .succeeded)
        XCTAssertEqual(snapshot.primaryWorkflow?.overallProgress ?? -1, 1.0, accuracy: 0.0001)
    }
}

private actor EngineActor {
    private var engine = WorkflowEngine()

    func handle(_ request: IPCRequest) -> IPCResponse {
        switch request {
        case .ping:
            return .success(activeCount: engine.activeWorkflows.count)
        case .start(let wf):
            _ = engine.start(wf)
            return .success(activeCount: engine.activeWorkflows.count)
        case .step(let wid, let sid, let status, let progress, let detail, let title):
            guard engine.updateStep(workflowId: wid, stepId: sid, status: status, progress: progress, detail: detail, title: title) != nil else {
                return .failure("not found")
            }
            return .success(activeCount: engine.activeWorkflows.count)
        case .upsertSteps(let wid, let steps):
            guard engine.upsertSteps(workflowId: wid, steps: steps) != nil else {
                return .failure("not found")
            }
            return .success(activeCount: engine.activeWorkflows.count)
        case .activity(let wid, let entryId, let action, let detail, let status, let attentionKind):
            guard engine.recordActivity(workflowId: wid, entryId: entryId, action: action, detail: detail, status: status ?? .running, attentionKind: attentionKind) != nil else {
                return .failure("not found")
            }
            return .success(activeCount: engine.activeWorkflows.count)
        case .subagent(let wid, let subId, let agentType, let label, let action, let detail, let status):
            guard engine.upsertSubagent(workflowId: wid, subagentId: subId, agentType: agentType, label: label, action: action, detail: detail, status: status) != nil else {
                return .failure("not found")
            }
            return .success(activeCount: engine.activeWorkflows.count)
        case .finish(let wid, let msg):
            guard engine.complete(workflowId: wid, status: .succeeded, message: msg) != nil else {
                return .failure("not found")
            }
            return .success(activeCount: engine.activeWorkflows.count)
        case .fail(let wid, let msg):
            guard engine.complete(workflowId: wid, status: .failed, message: msg) != nil else {
                return .failure("not found")
            }
            return .success(activeCount: engine.activeWorkflows.count)
        case .cancel(let wid, let msg):
            guard engine.complete(workflowId: wid, status: .cancelled, message: msg) != nil else {
                return .failure("not found")
            }
            return .success(activeCount: engine.activeWorkflows.count)
        case .dismiss(let wid):
            _ = engine.dismiss(workflowId: wid)
            return .success(activeCount: engine.activeWorkflows.count)
        }
    }

    func snapshot() -> WorkflowEngine {
        engine
    }
}

private final class ErrorBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Error?

    var firstError: Error? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func record(_ error: Error) {
        lock.lock()
        if stored == nil {
            stored = error
        }
        lock.unlock()
    }
}
