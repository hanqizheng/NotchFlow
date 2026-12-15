<div align="center">

# NotchFlow

**A native macOS Dynamic Island anchored to your MacBook notch for AI Coding CLIs, iTerm2 sessions, and structured CLI workflows.**

[English](README.md) · [简体中文](README_ZH.md)

[![macOS 14+](https://img.shields.io/badge/macOS-14.0%2B-000000?style=flat-square&logo=apple)](https://github.com/hanqizheng/NotchFlow/releases)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org)
[![License: CC BY-NC-SA 4.0](https://img.shields.io/badge/License-CC%20BY--NC--SA%204.0-lightgrey?style=flat-square)](LICENSE)

</div>

---

## Overview

NotchFlow turns your MacBook Pro physical notch into an ultra-lightweight, zero-clutter live status island built with **Swift 6 + SwiftUI + AppKit (`NSPanel`)**.

It supports two core modes:

1. **Live Terminal & AI CLI Mode (`activity`)**: Automatically integrates with **iTerm2** and native lifecycle hooks for **Grok Build CLI**, **Claude Code**, and **Pi Agent** — plus shell recognition for **Codex**, **Antigravity**, **DeepSeek**, **Node.js**, **Go**, and **Rust**.
2. **Structured Workflow Mode (`structured`)**: Push custom multi-step pipelines with weighted progress, segmented neon progress bars, and step timelines from any script or CI tool via a fast local Unix Domain Socket (`notchflow` CLI).

---

## Highlights

- **Ultra-Low Footprint**: GPU-composited hardware spinners (`CAShapeLayer` + `CABasicAnimation`) and kernel-level process exit listeners (`DispatchSource`) keep steady-state CPU around **0.0%–0.4%** and memory ~**21 MB**.
- **Native AI CLI Hooks & Auto-Detection**: Automatically discovers installed **Grok Build**, **Claude Code**, **Pi Agent**, and **iTerm2** on launch and wires up native hooks non-destructively.
- **Live iTerm2 Tab Lifecycle Sync**: Restores already-open iTerm2 AI CLI tabs on startup, displays real session task titles (matching your iTerm2 tabs), stays in sync when you open or close tabs, and reuses the same tab across multi-turn conversations.
- **Smart Auto-Focus**: Automatically switches focus to an actively running task when the current task completes or another background task starts.
- **Official Normalized Brand Logos**: Distinct brand logos for Claude Code, Grok Build, Codex, Antigravity, Pi, DeepSeek, Node.js, Go, and Rust, with a subtle bottom-right status badge.
- **Global Toggle Hotkey & Bilingual Settings**: Raycast-style dark settings window with Simplified Chinese / English switching and a global shortcut (default `⌥⇧N`, customizable) to hide/show the island instantaneously.

---

## Installation

### Option 1: Download Prebuilt DMG (Recommended)

1. Go to the [Releases](https://github.com/hanqizheng/NotchFlow/releases) page and download the latest `NotchFlow-x.y.z-arm64.dmg`.
2. Open the DMG and drag **NotchFlow** into **Applications**.
3. Launch **NotchFlow** from `/Applications`.

> **First-Launch Gatekeeper Notice (Unsigned / Ad-hoc Signed Build)**  
> Because open-source builds are currently not notarized with a paid Apple Developer ID certificate, macOS may show *"NotchFlow cannot be opened because the developer cannot be verified"* or *"is damaged"* on first launch.  
> Clear the quarantine attribute once and open normally:
> ```bash
> xattr -cr /Applications/NotchFlow.app
> open /Applications/NotchFlow.app
> ```
> Alternatively, go to **System Settings → Privacy & Security** and click **Open Anyway**.

### Option 2: Build from Source

Requires **macOS 14.0+** and **Xcode 16+ / Swift 6.0+**.

```bash
git clone https://github.com/hanqizheng/NotchFlow.git
cd NotchFlow
./scripts/bundle-app.sh
open dist/NotchFlow.app
```

To build the custom DMG installer locally:

```bash
./scripts/create-dmg.sh
# Output: dist/NotchFlow-0.1.0-arm64.dmg
```

---

## Quick Start

### 1. Connect Terminal & AI CLIs

Open **NotchFlow → Menu Bar Icon → Settings (`⌘,`) → Terminal Tasks**:

- **Auto-Detect & Connect**: Automatically installs native hooks for detected **Grok Build** (`~/.grok/hooks/notchflow.json`), **Claude Code** (`~/.claude/settings.json`), and **Pi Agent** (`~/.pi/agent/extensions/notchflow.ts`), plus the optional **iTerm2 Zsh** hook in `~/.zshrc`.
- **CLI Symlink**: NotchFlow links the bundled CLI to `~/.local/bin/notchflow`. Make sure `~/.local/bin` is in your `$PATH`.

### 2. Push Structured Workflows via CLI

```bash
# Run a declarative JSON workflow
notchflow run --file examples/sample-workflow.json

# Or push granular steps from any script over Unix Socket IPC
notchflow start --id deploy-1 --title "Production Release" \
  --step build:"Build Release" \
  --step test:"Run Tests" \
  --step rollout:"Deploy Cluster"

notchflow step --id deploy-1 --step build --status running --progress 0.5 --detail "Compiling arm64..."
notchflow step --id deploy-1 --step build --status succeeded --progress 1.0
notchflow finish --id deploy-1 --message "Deployed successfully"
```

### 3. Global Hotkey

Press **`⌥⇧N`** (customizable in **Settings → General**) at any time to hide or show the Dynamic Island so it never blocks other menu bar apps.

---

## Architecture

- **`NotchFlowCore`**: Shared workflow models, `WorkflowEngine`, Unix Domain Socket (`~/Library/Caches/NotchFlow/ipc.sock`) NDJSON IPC server/client, `ITermSessionDiscovery` (Darwin `sysctl` + `libproc`), `IntegrationManager`, and persistent settings.
- **`NotchFlowApp`**: Native macOS menu bar app (`LSUIElement`), borderless `NSPanel` geometry anchored to the notch, hardware-accelerated SwiftUI/AppKit views, `ITermTabSyncMonitor`, Carbon `GlobalHotKeyManager`, and Raycast-style Settings UI.
- **`NotchFlowCLI` (`notchflow`)**: High-speed CLI client, workflow runner, Zsh hook generator, and native hook bridge for Grok Build / Claude Code / Pi Agent.

---

## License

This project is licensed under **Creative Commons Attribution-NonCommercial-ShareAlike 4.0 International ([CC BY-NC-SA 4.0](LICENSE))**.

- **Free for personal, educational, and non-commercial use**, modification, and sharing (with attribution and ShareAlike).
- **Commercial use is not granted under this license** without prior written permission from the author.

Third-party brand logos included in `Sources/NotchFlowApp/Resources/Brands/` remain the trademarks and property of their respective owners and are used solely to identify local developer tools running on the user's machine.
