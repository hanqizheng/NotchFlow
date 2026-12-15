# Contributing to NotchFlow

Thanks for helping improve NotchFlow!

## Quick Dev Setup

Requires **macOS 14.0+** and **Xcode 16+ / Swift 6.0+**.

```bash
git clone https://github.com/hanqizheng/NotchFlow.git
cd NotchFlow
swift test
./scripts/bundle-app.sh
open dist/NotchFlow.app
```

## Guidelines

1. **Follow [`AGENTS.md`](AGENTS.md)** for UI discipline, CPU budget (`< 1%`), and native hook state-machine invariants.
2. **Use Issue Templates** when filing bugs, feature ideas, or new CLI hook requests — structured fields speed up both human and AI triage.
3. **Keep PRs focused** and complete every item in the Pull Request template, including `swift test` results and a short screenshot/GIF for UI changes.
4. **License**: Contributions are submitted under the repository's [CC BY-NC-SA 4.0](LICENSE) license.
