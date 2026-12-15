## Summary
<!-- 1–3 concise bullet points explaining WHAT changed and WHY. -->
- 

## Related Issue
<!-- Link issue(s), e.g., Fixes #12 -->
Fixes #

## Scope & Impact
- [ ] `NotchFlowCore` (Models / IPC / Discovery / Integrations)
- [ ] `NotchFlowApp` (UI / Window / Settings / Sync)
- [ ] `NotchFlowCLI` (`notchflow` commands / `HookBridge`)
- [ ] Packaging / Docs / CI

## Verification
<!-- Paste concrete test/build evidence so human & AI reviewers can verify quickly. -->
- [ ] `swift test` passes locally
- [ ] `./scripts/bundle-app.sh` builds cleanly
- [ ] Manual macOS verification (describe what you tested, or attach screenshot/GIF for UI changes)

## Design & Performance Guardrails (Required for Review)
- [ ] **Calm UI**: No borders, no flashy pulse animations, no redundant descriptive labels, no hardcoded personal paths or macOS usernames.
- [ ] **Low CPU**: No SwiftUI `withAnimation(.repeatForever)` loops or high-frequency disk polling (steady-state CPU stays `< 1%`).
- [ ] **Non-Destructive Hooks**: Hook changes preserve unrelated user config and cleanly settle both answered and cancelled/declined prompts.
- [ ] **No Demo / Debug Clutter**: Production UI and CLI stay clean.
