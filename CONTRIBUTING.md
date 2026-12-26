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

## Maintainer release

On an Apple Silicon Mac, sign in to the project's developer team in Xcode with access to cloud-managed Developer ID signing. Run `swift test` and `bash Tests/ReleaseScripts.sh`, then run `./scripts/release.sh submit`. Xcode signs the app and its embedded CLI and submits the build to Apple's notary service.

After processing, run the `./scripts/release.sh export` command printed by the submission step. It checks the extracted ZIP's signing team, identifiers, notarization ticket and Gatekeeper assessment before writing the release files. If Apple is still processing, retry the export with the same archive.

Upload only the versioned `NotchFlow-<version>-arm64.zip` and its matching `.zip.sha256` from `dist/` to the corresponding GitHub release. Keep Xcode archives, distribution logs, signing credentials and personal account details off GitHub. The development bundle and DMG layout preview are for local use.

## Guidelines

1. **Follow [`AGENTS.md`](AGENTS.md)** for UI discipline, CPU budget (`< 1%`), and native hook state-machine invariants.
2. **Use Issue Templates** when filing bugs, feature ideas, or new CLI hook requests — structured fields speed up both human and AI triage.
3. **Keep PRs focused** and complete every item in the Pull Request template, including `swift test` results and a short screenshot/GIF for UI changes.
4. **License**: Contributions are submitted under the repository's [CC BY-NC-SA 4.0](LICENSE) license.
