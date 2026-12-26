<div align="center">

<img src="assets/AppIcon.png" width="88" height="88" alt="NotchFlow Icon" />

# NotchFlow

**A calm, native macOS Dynamic Island anchored to your MacBook notch — glanceable live status for AI coding CLIs and multi-step workflows.**

[English](README.md) · [简体中文](README_ZH.md) · [AI Install Guide (`llms.txt`)](llms.txt)

[![macOS 14+](https://img.shields.io/badge/macOS-14.0%2B-000000?style=flat-square&logo=apple)](https://github.com/hanqizheng/NotchFlow/releases)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org)
[![License: CC BY-NC-SA 4.0](https://img.shields.io/badge/License-CC%20BY--NC--SA%204.0-lightgrey?style=flat-square)](LICENSE)

</div>

---

## Why NotchFlow

When you run AI coding agents or long builds across multiple terminal tabs, switching back just to check *"is it still running, finished, or waiting for my approval?"* breaks focus.

NotchFlow follows the active window when you switch apps and follows the pointer across displays. When a permission request, question or confirmation stays open for one second, a preview appears without taking focus. Related alerts within three seconds share a preview. Hover to keep it open. After a standard five-second preview a small row stays visible until the agent resumes, finishes or cancels. Unseen requests get one more reminder after a minute.

New agent and structured workflow results appear for five seconds on success and normally three on failure. After lock, sleep or two minutes of inactivity, a 12-second summary groups waiting requests, failures and completions observed while away. Click a live row to return to the task. Archived results count toward totals only.

### At a glance in v0.6.0

The compact island shows what needs a decision and how long the current request has waited. Multiple requests show only waiting sources and a pending count. Routine status shows elapsed time, a running count or workflow progress. Fresh results have up to 15 seconds of compact visibility. Click a task directly in a prominent alert. All island controls stay inline.

**Settings → Alerts & Privacy → Island content** applies to previews, the return summary and the expanded list. New installs default to Standard, with project names and recognized action categories. Private shows only source, status, time and progress. Detailed can include session titles, commands, questions and error excerpts. Upgrades preserve disabled content previews as Private.

### Desktop agents and harnesses in v0.5.0

Run `notchflow doctor` or open Settings to check both configuration and the last event received. Each receipt stores only the integration, host and timestamp under `~/Library/Caches/NotchFlow/receipts`. An installed hook can still be waiting for host approval. Focus and jump use the host application, with no automatic approvals.

| Source | What appears on the island |
| --- | --- |
| ChatGPT Work and Codex | Local Codex turns, questions, approvals and interrupts. Review pending hooks in `/hooks`. Ordinary chats and cloud tasks without local events are outside coverage. |
| Grok Build / Cursor Agents Window | Submissions, tool results, failures, cancellations and completion via `~/.cursor/hooks.json`. No tool permission hooks. Grok CLI keeps its separate integration. |
| Antigravity App, IDE and CLI | Shared hooks in `~/.gemini/config/hooks.json`. The transcript path identifies the host without opening the transcript. Active desktop turns can surface approvals when a compatible local step database is available. |
| DeepSeek Harness | The local dsh plugin reports turns, questions and approvals for the profile that loads it. Automatic approvals resolved within 600 ms stay silent. |

Use `notchflow integrate install grok-desktop` for Agents Window. For DeepSeek, run `notchflow integrate install deepseek` to prepare the plugin, then run `dsh plugin --profile <name> add ~/.local/share/notchflow/dsh` with your profile name and restart that profile. To disconnect, run `dsh plugin --profile <name> remove dsh-notchflow` and `notchflow integrate uninstall deepseek`. NotchFlow leaves profile selection to you.

### Prominent background alerts in v0.4.1

Enabled by default. Switch apps or move to another display with **Follow the working display** enabled to see a larger 12-second preview for input requests, failures and repeated failures. The island keeps keyboard focus in your current app. An unseen request can upgrade once if you leave its host after the ordinary preview. Resuming or cancelling clears the request. Success and inactivity retain the standard preview.

Orca uses app-level focus. With Window Automation authorized, iTerm2 and Terminal can also identify a different active tab. Uncertain focus keeps the standard preview. Privacy, sound, mute and snooze preferences still apply. Turn off **Settings → Alerts & Privacy → Prominent background alerts** to restore the previous behavior.

### Single-level task overview

Expand the island or choose **Overview** in the menu bar. Requests come first, followed by failures, fresh completions, progress warnings and running work. Deferred tasks appear last. Use the folder button to group tasks by project. Each row summarizes step progress or subagents. The list excludes archived work. Click a row marked with an arrow to return to its host. Other tasks stay selected in the same list. Browsing the list leaves requests unread.

- Pin a task within its group from **Session alerts** in the menu bar. Snooze a request for five minutes or undo a snooze directly on the row. The menu bar’s **Session alerts** offers mute, results only and 5, 15 or 30 minute snoozes. Pin and mute settings last until removal or app exit. A new request clears the snooze.
- **Progress alerts** warn once after five minutes without new agent activity, extended to 15 minutes for builds, tests and similar work. Three consecutive matching failures in two minutes also trigger a warning. Alerts rely on reported events and never stop a task. Disable them in Alerts & Privacy.
- **Today's wait times** in the menu bar shows count, total, average and longest observed wait today. Parallel and open requests count individually. Timing ends on resume, cancellation, replacement or removal. Only aggregate values for closed intervals are saved locally.
- **⌥⇧B** returns to the original app after a chain of jumps. With existing Accessibility permission it also tries to raise the original window. Within one supported terminal, Window Automation can restore the original tab. Optional automatic return is off by default and requires a verified foreground terminal tab, resumed work and no other waiting requests.
- **⌥⇧K** visits pinned requests first, then the oldest remaining requests, skipping muted, results-only and snoozed sessions.
- **⌥⇧J** goes to the previewed or selected task. **⌥⇧E** expands or collapses the island. You can also open the queue from the menu bar.
- **⌥⇧←/→** and **⇧⌘←/→** switch tasks and windows. **⌥⇧N** toggles routine status. Alerts stay enabled by default. Use **Pause alerts** in the menu bar for silence.

Open **Settings → Alerts & Privacy** to choose which events interrupt you. You can turn off display following to prefer the physical notch. Sound and macOS notifications are opt-in. Notifications omit task text and arrive for progress warnings, results and escalated requests, or on the first request when the one-minute reminder is disabled. For iTerm2 and Apple Terminal, enable **Window Automation** and allow macOS access to jump to the exact session and suppress alerts from its verified foreground tab. If the session cannot be identified, alerts stay enabled and navigation falls back to the host app or the corresponding task row.

---

## Two Modes

### 1. Live AI CLI, ADE & Terminal Mode (`activity`)
Native lifecycle hooks for **Grok Build CLI**, **Claude Code**, **Pi Agent**, **Antigravity**, and **Codex CLI** — plus native ADE & editor host sync (**Orca**, **Cursor**, **VS Code**, **Windsurf**, **Zed**), multi-terminal tab sync (**iTerm2**, **Terminal**, **Ghostty**, **WezTerm**, **Kitty**, **Warp**), three sync modes (Active Tasks / Mirror All Tabs / AI Agents Only), window and ADE shortcuts with click-to-jump, overlapping compact status badges, inline subagent tracking, custom command filters, and recognition for **DeepSeek**, **Node.js**, **Go**, and **Rust**. Tracks real session titles, current tool calls, per-turn elapsed time, and waiting-for-input states.

<div align="center">
  <img src="assets/mode-activity.gif" alt="NotchFlow Live AI CLI & Terminal Mode" width="680" />
</div>

### 2. Structured Workflow Mode (`structured`)
Push multi-step pipelines with weighted progress, segmented neon bars, and live step timelines from any shell script, CI job, or AI agent via the local Unix Domain Socket (`notchflow` CLI).

<div align="center">
  <img src="assets/mode-structured.gif" alt="NotchFlow Structured Workflow Mode" width="680" />
</div>

---

## Quick Install

### One-Line Install (macOS 14+, Apple Silicon)

Run this command to download the latest release ZIP, install `/Applications/NotchFlow.app`, link `~/.local/bin/notchflow`, connect detected AI CLIs and iTerm2, and launch the app.

```bash
curl -fsSL https://raw.githubusercontent.com/hanqizheng/NotchFlow/main/scripts/install.sh | bash
```

To pin a signed release (v0.6.0 or later), replace `| bash` above with `| NOTCHFLOW_VERSION=0.6.0 bash`, substituting the version you want.

The installer checks the ZIP against its matching `.zip.sha256` file, verifies the Developer ID signatures of the app and CLI, and requires macOS Gatekeeper to accept the app before replacement. If replacement or setup fails during an upgrade, the installer restores the previous app. Resolve any configuration conflict before retrying.

Startup, rescans and `notchflow setup` respect native hooks you disconnected. Reconnect in Settings or run `notchflow integrate install <target>`. `notchflow doctor` checks each required event and its handler.

Open a new shell once after upgrading the Zsh hook. Later duration changes apply to the next tracked command. Explicit `--threshold` and `--agent-threshold` values override the corresponding settings.

If `setup` encounters an unrelated file or link at `~/.local/bin/notchflow`, or a hook configuration it cannot safely update, it stops and leaves that item intact. On a fresh installation, resolve the conflict and rerun `/Applications/NotchFlow.app/Contents/MacOS/notchflow setup`.

### Let Your AI Agent Install & Wire It Up

Paste this into **Claude Code**, **Grok Build**, **Pi**, or **Codex**:

```text
Install and configure NotchFlow by following https://raw.githubusercontent.com/hanqizheng/NotchFlow/main/llms.txt, then run `notchflow doctor` to verify.
```

### Manual ZIP Download

Under **Assets** on [GitHub Releases](https://github.com/hanqizheng/NotchFlow/releases), download `NotchFlow-0.6.0-arm64.zip` or the corresponding ZIP for a later version. Double-click it in Finder to extract **NotchFlow.app**, drag the app into **Applications**, then open it from there. The app carries a Developer ID signature and a stapled Apple notarization ticket.

macOS may [ask you to confirm the first launch](https://support.apple.com/en-us/102445) of an app downloaded from the internet. If it cannot verify the developer or check the app for malware, stop and check the release version. DMGs from v0.2.0 and earlier lack Developer ID signing and Apple notarization.

For local development, run `./scripts/bundle-app.sh` from the repository root. By default this creates an ad hoc signed `dist/NotchFlow.app` for use on your Mac.

---

## CLI Essentials

```bash
notchflow setup                                        # Link CLI + auto-connect detected hooks
notchflow doctor                                       # Check app socket & hook status
notchflow run --title "Release" \
  --step "Build:swift build -c release" \
  --step "Test:swift test"                             # Run any commands as a Structured Workflow
```

`notchflow run -- printf '%s\n' "A B"` passes each argument literally. Use `--step`, a workflow file, or an explicit shell for pipes and expansion.

NotchFlow prunes inactive Hook sessions at launch and daily, keeping up to 500 for at most 30 days. Run `notchflow cache prune` to apply those limits now or `notchflow cache clear` to remove all inactive entries. Running and waiting sessions are preserved. Set `NOTCHFLOW_PRIVATE=1` in the agent environment to omit titles, working directories, messages and activity text from future Hook cache writes. Session IDs and state remain on disk.

Full CLI & IPC reference: [`llms.txt`](llms.txt).

---

## License

Licensed under **Creative Commons Attribution-NonCommercial-ShareAlike 4.0 International ([CC BY-NC-SA 4.0](LICENSE))**. Free for personal, educational, and non-commercial use. Commercial use requires prior permission.
