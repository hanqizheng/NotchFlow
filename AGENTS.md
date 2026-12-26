# AGENTS.md — AI Maintainer & Reviewer Guide for NotchFlow

This document defines architectural invariants, design guardrails, and review checklists for AI coding agents reviewing Issues, triaging bugs, or auditing Pull Requests in **NotchFlow**.

## Repository Map
- `Sources/NotchFlowCore/`: Pure Swift models (`WorkflowSchema.swift`, `WorkflowEngine.swift`), Unix Socket NDJSON IPC (`IPCProtocol.swift`, `UnixSocketServer.swift`, `UnixSocketClient.swift`), kernel iTerm2 process discovery (`ITermSessionDiscovery.swift`), and non-destructive hook installers (`IntegrationManager.swift`).
- `Sources/NotchFlowApp/`: macOS `NSPanel` Dynamic Island (`NotchGeometry.swift`, `NotchPanelController.swift`), SwiftUI/Core Animation UI (`CompactIslandView.swift`, `ExpandedIslandView.swift`, `BrandIcons.swift`, `HardwareSpinnerView.swift`, `NeonStyle.swift`), tab lifecycle monitor (`ITermTabSyncMonitor.swift`), and Settings UI (`SettingsWindow.swift`).
- `Sources/NotchFlowCLI/`: `notchflow` CLI (`NotchFlowCLI.swift`), workflow runner (`WorkflowRunner.swift`), Zsh hook generator (`ZshHookGenerator.swift`), and native hook bridge (`HookBridge.swift`).
- `Tests/NotchFlowCoreTests/`: Unit & IPC concurrency tests (`swift test`).
- `scripts/`: `install.sh` (one-line installer), `bundle-app.sh` (app + `actool` icon compiler), `create-dmg.sh` (custom DMG), `generate-mode-gifs.swift` (README GIF renderer).

## Non-Negotiable Review Guardrails

### 1. Visual & UX Discipline
- **Never use popover-style UI in the Dynamic Island.** Keep the island WYSIWYG with one scrollable expanded surface. Every visible control must act directly. Never introduce drill-down pages, hidden action trays, back navigation, or content that appears only after opening a control. Show progress and subagents inline. Keep advanced controls outside the island. This applies to every island state and includes SwiftUI popovers, AppKit popovers, popup and context menus, floating tooltips, and custom detached overlays. The separate macOS menu bar and Settings window are outside this rule.
- **Zero borders** on cards, tabs, pills, or island edges.
- **Calm, restrained indicators**: Compact mode uses pure black background, brand logo + small corner status dot on the left wing, and compact duration or colored status text on the right wing — never loud solid capsules, radar pulses, or neon blooms in compact mode.
- **Zero redundant labels**: Do not prefix tab/header titles with brand names (the logo already identifies the brand), never display the macOS username or `ttys00x` noise, and never ship demo buttons/commands in the production app or CLI.

### 2. Performance & CPU Budget
- Steady-state CPU must remain near **`0.0%–0.4%`**.
- **Never** introduce SwiftUI `withAnimation(.repeatForever)` loops (they trigger 60fps `NSDisplayCycle` layout passes). Use GPU-composited `CAShapeLayer` / `CABasicAnimation` (`HardwareSpinnerView`).
- **Never** poll AppleScript/System Events or read full session JSON files on a fast timer. `ITermTabSyncMonitor` must rely on `DispatchSource` process exit events and `ITermSessionDiscovery.quickTabFingerprint()` (single `sysctl` + stat-only mtimes).

### 3. Native Hook State Machine Integrity
When reviewing any PR or Issue touching `HookBridge.swift` or `IntegrationManager.swift`, verify all four transitions:
1. **Start / Resume**: Turn start or tool start transitions to `.running` (and preserves `initialTitle` across multi-turn chats).
2. **Waiting for User Input**: Permission prompts, user questions, and mode confirmations enter `.waitingForInput` with accurate `AttentionKind`.
3. **Answered / Approved**: Subsequent `PostToolUse`, `ui_prompt_end` (non-idle), or next tool call clears `.waitingForInput` back to `.running`.
4. **Cancelled / Declined / Esc / Ctrl+C**: Must never stick in `.waitingForInput` or `.running` — verify `StopCancelled`, `PostToolUseFailure` (`is_interrupt` / declined), `ui_prompt_end` (`is_idle`), or host idle reconciliation (`hostIdleAt`).
5. **Subagent / Out-of-order Safety**: Ignore `subagentType` turn stops on main session state, and guard stale `promptId` stops.

### 4. Privacy & Open-Source Hygiene
- Never hardcode user home paths (`/Users/...`), tokens, or internal URLs.
- Preserve existing unrelated entries when editing `~/.claude/settings.json` or `~/.zshrc`.
- Keep `README.md`, `README_ZH.md`, and `llms.txt` in sync when CLI commands or install flows change.

## AI Issue Triage Rubric
When summarizing or triaging a new Issue:
1. Classify into `bug`, `enhancement`, `integration`, or `question`.
2. Check if `notchflow doctor` output and reproduction steps are present; if missing, ask for the minimal missing diagnostic once.
3. Identify the exact source file(s) and state transition involved before proposing a fix.

## AI PR Review Checklist
1. Does `swift test` pass and cover new engine/state-machine behavior?
2. Are all four Guardrail sections above satisfied?
3. Are macOS 14+ / Swift 6 strict concurrency (`Sendable`, `@MainActor`) rules respected without unsafe hacks?
4. Do packaging/install scripts pass `bash -n`?
