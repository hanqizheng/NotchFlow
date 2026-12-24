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

When a permission request, question or confirmation stays open for one second, the notch briefly expands without taking focus. Related alerts within three seconds share a preview. Hover to keep it open. After five seconds the preview folds away, but the request remains in the queue until the agent resumes, finishes or cancels. Unseen requests can remind you once more after a minute. New agent and structured workflow failures get a separate three-second preview.

- **⌥⇧K** cycles through pending requests, starting with the oldest.
- **⌥⇧J** goes to the previewed or selected task. **⌥⇧E** expands or collapses the island. You can also open the queue from the menu bar.
- **⌥⇧←/→** and **⇧⌘←/→** switch tasks and windows. **⌥⇧N** hides or shows the island.

Open **Settings → Alerts & Privacy** to choose which events interrupt you. Automatic previews hide task text by default. The queue and task details can show sensitive information. For iTerm2 and Apple Terminal, enable **Window Automation** and allow macOS access to jump to the exact session and suppress alerts from its verified foreground tab. If the session cannot be identified, alerts stay enabled and navigation falls back to the host app or task details.

---

## Two Modes

### 1. Live AI CLI, ADE & Terminal Mode (`activity`)
Native lifecycle hooks for **Grok Build CLI**, **Claude Code**, **Pi Agent**, **Antigravity**, and **Codex CLI** — plus native ADE & editor host sync (**Orca**, **Cursor**, **VS Code**, **Windsurf**, **Zed**), multi-terminal tab sync (**iTerm2**, **Terminal**, **Ghostty**, **WezTerm**, **Kitty**, **Warp**), three sync modes (Active Tasks / Mirror All Tabs / AI Agents Only), multi-window & ADE grouping with click-to-jump, overlapping compact status badges, inline subagent tracking, custom command filters, and recognition for **DeepSeek**, **Node.js**, **Go**, and **Rust**. Tracks real session titles, current tool calls, per-turn elapsed time, and waiting-for-input states.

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

Downloads the latest verified DMG, installs `/Applications/NotchFlow.app`, links `~/.local/bin/notchflow`, auto-connects detected AI CLIs / iTerm2, and launches the app:

```bash
curl -fsSL https://raw.githubusercontent.com/hanqizheng/NotchFlow/main/scripts/install.sh | bash
```

The installer requires a matching SHA-256 file and checks the staged app signature before replacement. If replacement or setup fails during an upgrade, the previous app bundle is restored. Resolve any configuration conflict before retrying the installer.

Startup, rescans and `notchflow setup` respect native hooks you disconnected. Reconnect in Settings or run `notchflow integrate install <target>`. `notchflow doctor` checks each required event and its handler.

Open a new shell once after upgrading the Zsh hook. Later duration changes apply to the next tracked command. Explicit `--threshold` and `--agent-threshold` values override the corresponding settings.

If `setup` encounters an unrelated file or link at `~/.local/bin/notchflow`, or a hook configuration it cannot safely update, it stops and leaves that item intact. On a fresh installation, resolve the conflict and rerun `/Applications/NotchFlow.app/Contents/MacOS/notchflow setup`.

### Let Your AI Agent Install & Wire It Up

Paste this into **Claude Code**, **Grok Build**, **Pi**, or **Codex**:

```text
Install and configure NotchFlow by following https://raw.githubusercontent.com/hanqizheng/NotchFlow/main/llms.txt, then run `notchflow doctor` to verify.
```

### Manual DMG Download

Download the latest `NotchFlow-x.y.z-arm64.dmg` from [Releases](https://github.com/hanqizheng/NotchFlow/releases), drag **NotchFlow** into **Applications**, and clear macOS quarantine on first launch (unsigned open-source build):

```bash
xattr -cr /Applications/NotchFlow.app && open /Applications/NotchFlow.app
```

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
