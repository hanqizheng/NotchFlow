<div align="center">

<img src="assets/readme/icon.png" width="88" height="88" alt="NotchFlow" />

# NotchFlow

**See which coding agent needs you, right at the MacBook notch.**<br>
Jump to the request, answer in the original app, then get back to work.

[Quick install](#quick-install) · [Download for Mac](https://github.com/hanqizheng/NotchFlow/releases/latest) · [Supported apps](#supported-apps) · [简体中文](README_ZH.md)

<img src="assets/readme/requests-en.gif" width="800" alt="Codex asks to run a command and Claude Code asks a question. Both requests stay pending after the preview closes, then clear individually as each agent resumes." />

*Development preview recorded on macOS with sample tasks and a simulated menu bar.*<br>
*The installation instructions below cover [v0.6.0](https://github.com/hanqizheng/NotchFlow/releases/tag/v0.6.0).*

</div>

## Quick Install

The release ZIP requires **macOS 14 or later on Apple silicon**. Run the [installer](scripts/install.sh) in Terminal.

```bash
curl -fsSL https://raw.githubusercontent.com/hanqizheng/NotchFlow/main/scripts/install.sh | bash
```

The installer puts `NotchFlow.app` in `/Applications`, links `~/.local/bin/notchflow`, runs `setup` to connect supported tools it detects, and opens the app. Setup can edit agent hook files and `~/.zshrc`.

**Check your connection** with `~/.local/bin/notchflow doctor`. Start a new local turn in Claude Code or Codex and look for its icon at the notch. A configured hook may still need approval in the host. In Codex, check `/hooks`. Open a new shell after installing or updating the Zsh hook.

<details>
<summary>Manual download, installation without setup, and troubleshooting</summary>

- **Finder** — Download `NotchFlow-0.6.0-arm64.zip` from [Releases](https://github.com/hanqizheng/NotchFlow/releases) or the ZIP for a newer version. Extract it, drag the app into Applications and open it. The v0.6.0 app is Developer ID signed and notarized. If Gatekeeper cannot verify it, stop and check the download.
- **Install without connecting** — Replace `| bash` above with `| NOTCHFLOW_NO_SETUP=1 NOTCHFLOW_NO_LAUNCH=1 bash`. Before launch, inspect the configuration with `/Applications/NotchFlow.app/Contents/MacOS/notchflow doctor`. An unreachable app is expected while it is closed. First launch enables automatic hook setup by default. In v0.6.0, opening Settings or choosing **Rescan** can also write hooks when auto-connect is enabled.
- **Pin a version** — Use `| NOTCHFLOW_VERSION=0.6.0 bash` for a specific signed release. The installer checks the ZIP's SHA-256, app and CLI signatures, version and Gatekeeper assessment before replacement. If replacement or setup fails during an upgrade, it restores the previous app.
- **Resolve a conflict** — Keep any unrelated file or link at `~/.local/bin/notchflow` and inspect the reported configuration conflict. Once resolved, rerun the installer or, on a fresh install, `/Applications/NotchFlow.app/Contents/MacOS/notchflow setup`.
- **Install with an agent** — Ask it to follow [llms.txt](llms.txt) and run `notchflow doctor` to verify the connection.

</details>

## When an agent needs you

Imagine Codex needs permission to run a command in **Atlas** while Claude Code has a question about **Orbit**. The notch shows the pending count. After a second, a preview appears without taking keyboard focus. Requests arriving within three seconds share that preview.

Press **⌥⇧E** to see both tasks. Click a row with an arrow or press **⌥⇧J** to open the selected task. **You approve or answer in the original app.** When Atlas resumes, Orbit stays at the top until you answer it. Use **⌥⇧B** to return to the app where you started.

<p align="center">
  <img src="assets/readme/overview-en.png" width="600" alt="Development preview of the overview. Atlas needs permission, Orbit needs a reply, Aurora failed, Harbor finished and Release is running step 2 of 3." />
</p>

**Development preview** · The screenshot shows two pending requests above a failure, a completed task and a running build. **Clear finished** removes completed, failed and cancelled tasks while keeping active work. `2/3` means the second step is running. These changes and the new icon are not in v0.6.0.

| Shortcut | What it does |
| --- | --- |
| **⌥⇧E** | Expand or collapse the overview. Use the folder button to group by project. |
| **⌥⇧J** | Jump to the previewed or selected task. |
| **⌥⇧K** | Visit the next pending request, pinned first and then oldest first. |
| **⌥⇧B** | Return to your original app, even after several jumps. |
| **⌥⇧N** | Toggle routine status. Alerts stay on by default. Select **Pause alerts** in the menu bar for quiet time. |

<details>
<summary>Alerts, snoozing and the summary when you return</summary>

- Hover to hold a preview open. A standard preview lasts five seconds, then a small row stays visible until the agent resumes or stops. An unseen request gets one more reminder after a minute.
- When you work in another app or on another display, a request or failure can expand for 12 seconds. Adjust **Follow the working display** and **Prominent background alerts** in **Settings → Alerts & Privacy**. Sound and macOS notifications are opt-in. System notifications omit task text.
- Snooze a row for five minutes. In the menu bar, **Session alerts** lets you pin, mute, keep results only, or snooze for 5, 15 or 30 minutes. **⌥⇧K** skips muted, results-only and snoozed sessions.
- **Progress alerts** flag five minutes without activity, extended to 15 minutes for builds and tests, or three identical consecutive failures within two minutes. The task keeps running.
- After a lock, sleep or two minutes away, a 12-second summary shows requests, failures and completions. **Today's wait times** in the menu bar counts parallel requests separately. Only aggregate wait statistics for closed intervals persist.

</details>

<details>
<summary>Other changes in the development preview</summary>

- Closing a grouped preview keeps the requests unread. A new request can still trigger an alert.
- Opening Settings and choosing **Rescan** only check status. Use **Scan & Connect** to update integrations. If settings are damaged, **Back up and repair** preserves the original file before recovering readable values.
- **⌥⇧←/→** switches tasks and **⇧⌘←/→** switches windows or hosts. The preview disables these four shortcuts on new installs and preserves existing bindings on upgrade. Each can be enabled separately under **Settings → Shortcuts**.

</details>

## Supported apps

| Source | What NotchFlow can see |
| --- | --- |
| Claude Code, Codex CLI, Grok Build CLI, Pi Agent | Local hooks report turns, tool calls and requests for input. Events vary by tool. |
| ChatGPT Work and Codex | Local Codex turns, approvals, questions and interruptions. Ordinary chats and cloud tasks without local events stay outside the overview. |
| Grok Build / Cursor Agents Window | Submissions, results, failures and cancellations through Cursor hooks. Tool permission prompts are unavailable here. Grok CLI uses its own hooks. |
| Antigravity App, IDE and CLI | Shared hooks. Desktop approval detection also requires a compatible local step database. |
| DeepSeek Harness | The dsh plugin reports turns, questions and approvals for the profile that loads it. |
| Orca, Cursor, VS Code, Windsurf, Zed | Group tasks by the app hosting each session. |
| iTerm2, Terminal, Ghostty, WezTerm, Kitty, Warp | Track active tasks, mirror tabs or show only AI agents. Filter commands in Settings. |

**Jump to an exact tab** in iTerm2 or Apple Terminal by turning on **Settings → Alerts & Privacy → Window Automation** and granting macOS access. If NotchFlow cannot identify the tab, it opens the host app or locates the row in the overview. Automatic return is off by default.

<details>
<summary>Connect a specific integration or diagnose missing events</summary>

```bash
notchflow doctor                       # Check the connection, hooks and last event
notchflow integrate status             # List integrations
notchflow integrate install codex       # Connect or reconnect one source
notchflow integrate uninstall codex     # Disconnect it
```

For Agents Window, use `notchflow integrate install grok-desktop`. For DeepSeek, run `notchflow integrate install deepseek`, then `dsh plugin --profile <name> add ~/.local/share/notchflow/dsh` with your profile name and restart that profile. `BUNDLE READY` means the plugin files are present. Check the last event to confirm the profile has loaded them. See the [agent guide](llms.txt) for hook locations and removal steps.

</details>

## Privacy

Choose **Settings → Alerts & Privacy → Island content** before sharing your screen. **Private** hides projects and task text. **Standard**, the default on new installs, adds project names and action categories. **Detailed** can show commands, questions and error excerpts.

The on-screen setting is separate from the local hook cache. Set `NOTCHFLOW_PRIVATE=1` in the agent's environment to omit titles, directories, messages and activity text from future cache writes. IDs, state and timestamps remain. Event receipts store only the integration, host and timestamp.

At launch and daily, NotchFlow keeps at most 500 inactive hook records for up to 30 days. `notchflow cache prune` applies those limits immediately. `notchflow cache clear` removes inactive records. Both preserve running and waiting sessions.

## Track a command

In a Swift package, run `notchflow run -- swift test` to follow a test run. Arguments after `--` are passed literally. Use an explicit shell for pipes or expansion.

<details>
<summary><strong>Advanced · Report multiple steps with Workflow</strong></summary>

Agent tracking needs no Workflow configuration. For a build script with named stages, run trusted commands in sequence.

```bash
notchflow run --title "Release" \
  --step "Build:swift build -c release" \
  --step "Test:swift test"
```

`run --step` and `run --file` execute shell commands. The [sample JSON](examples/sample-workflow.json) expects the repository root and an existing `dist/notchflow`. To report progress from a script that already executes its own commands, use `start`, `step` and one of `finish`, `fail` or `cancel`. See [local IPC v2 examples](llms.txt).

</details>

## Development and license

Build with Swift 6 using `./scripts/bundle-app.sh`. It creates an ad hoc signed `dist/NotchFlow.app` for local use. See [Contributing](CONTRIBUTING.md) for tests and packaging.

[CC BY-NC-SA 4.0](LICENSE) allows personal, educational and other non-commercial use under its terms. Commercial use requires prior permission.
