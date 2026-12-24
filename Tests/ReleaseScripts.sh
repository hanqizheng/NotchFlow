#!/usr/bin/env bash
# Exercise the real scripts with temporary app paths and simulated platform tools.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp" TMPDIR="$tmp" PATH="$tmp/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export NOTCHFLOW_NO_LAUNCH=1 NOTCHFLOW_NO_SETUP=0
unset NOTCHFLOW_VERSION
mkdir -p "$tmp/bin" "$tmp/NotchFlow.app" "$tmp/dist/NotchFlow.app" "$tmp/scripts"
touch "$tmp/NotchFlow.app/old" "$tmp/dist/NotchFlow.app/old"
echo old > "$tmp/dist/notchflow"
sed 's|^APP_DST=.*|APP_DST="$HOME/NotchFlow.app"|' "$root/scripts/install.sh" > "$tmp/install.sh"
grep -Fqx 'APP_DST="$HOME/NotchFlow.app"' "$tmp/install.sh"
cp "$root/scripts/bundle-app.sh" "$root/scripts/release-staging.sh" "$tmp/scripts/"
sed 's|^MOUNT_DIR=.*|MOUNT_DIR="$HOME/mock-volume"|' "$root/scripts/create-dmg.sh" > "$tmp/scripts/create-dmg.sh"
grep -Fqx 'MOUNT_DIR="$HOME/mock-volume"' "$tmp/scripts/create-dmg.sh"
mkdir -p "$tmp/assets"
touch "$tmp/assets/dmg-background.png"
mkdir -p "$tmp/Sources/NotchFlowApp/Resources/Brands" "$tmp/build"
touch "$tmp/Sources/NotchFlowApp/Resources/Brands/test.svg" "$tmp/build/NotchFlowApp"
echo new > "$tmp/build/notchflow"
cat > "$tmp/bin/mock" <<'MOCK'
#!/usr/bin/env bash
set -eu
case "$(basename "$0")" in
  uname) if [[ "$1" == -s ]]; then echo Darwin; else echo arm64; fi ;;
  pgrep) exit 1 ;;
  pkill|open) exit 88 ;;
  curl)
    case "$*" in
      *latest*)
        sha=NotchFlow-arm64.dmg.sha256
        if [[ "$FAIL" == missing ]]; then sha=wrong-arm64.dmg.sha256; fi
        printf '{"assets":[{"name":"NotchFlow-arm64.dmg","browser_download_url":"mock/NotchFlow-arm64.dmg"},{"name":"%s","browser_download_url":"mock/%s"}]}' "$sha" "$sha"
        ;;
      *sha256)
        case "$FAIL" in
          malformed) echo bad ;;
          mismatch) printf 'bad' | shasum -a 256 ;;
          *) printf 'image' | shasum -a 256 ;;
        esac ;;
      *) printf 'image' > "$5" ;;
    esac ;;
  hdiutil)
    case "$1" in
      attach) touch "$HOME/mounted" ;;
      convert) touch "${!#}" ;;
    esac ;;
  osascript|sync|sleep|SetFile) exit 0 ;;
  ditto)
    [[ "$FAIL" != copy ]] || exit 10
    mkdir -p "$2/Contents/MacOS"
    printf '#!/bin/bash\n[[ "$FAIL" != setup ]]\n' > "$2/Contents/MacOS/notchflow"
    chmod +x "$2/Contents/MacOS/notchflow"
    if [[ "$FAIL" != incomplete ]]; then cp "$2/Contents/MacOS/notchflow" "$2/Contents/MacOS/NotchFlowApp"; fi ;;
  mv)
    if [[ "$FAIL" == swap && "$1" == */.notchflow.*/NotchFlow.app ]]; then exit 11; fi
    if [[ "$FAIL" == second && "$1" == */.notchflow.*/notchflow ]]; then exit 12; fi
    exec /bin/mv "$@" ;;
  codesign) [[ "$FAIL" != signature ]] ;;
  swift) echo "$HOME/build" ;;
  xcrun|xattr) exit 0 ;;
esac
MOCK
chmod +x "$tmp/bin/mock"
for tool in uname pgrep pkill open curl hdiutil ditto mv codesign swift xcrun xattr osascript sync sleep SetFile; do
  ln -s mock "$tmp/bin/$tool"
done
for failure in missing malformed mismatch copy incomplete signature swap setup; do
  if FAIL="$failure" bash "$tmp/install.sh" > "$tmp/log" 2>&1; then
    echo "Installer ignored $failure" >&2
    exit 1
  fi
  [[ -f "$tmp/NotchFlow.app/old" ]]
  case "$failure" in
    missing|malformed|mismatch) [[ ! -e "$tmp/mounted" ]] ;;
    *) [[ -f "$tmp/mounted" ]] ;;
  esac
done
FAIL=none bash "$tmp/install.sh" > "$tmp/log"
[[ -x "$tmp/NotchFlow.app/Contents/MacOS/notchflow" && ! -e "$tmp/NotchFlow.app/old" ]]
for failure in signature swap second; do
  if FAIL="$failure" bash "$tmp/scripts/bundle-app.sh" > "$tmp/log" 2>&1; then
    echo "Packaging ignored $failure" >&2
    exit 1
  fi
  [[ -f "$tmp/dist/NotchFlow.app/old" && "$(cat "$tmp/dist/notchflow")" == old ]]
done
FAIL=none bash "$tmp/scripts/bundle-app.sh" > "$tmp/log"
[[ "$(cat "$tmp/dist/notchflow")" == new && ! -e "$tmp/dist/NotchFlow.app/old" ]]
plist="$tmp/dist/NotchFlow.app/Contents/Info.plist"
[[ "$(plutil -extract CFBundleShortVersionString raw "$plist")" == 0.2.0 ]]
FAIL=none NOTCHFLOW_VERSION=0.2.3 bash "$tmp/scripts/bundle-app.sh" > "$tmp/log"
[[ "$(plutil -extract CFBundleShortVersionString raw "$plist")" == 0.2.3 ]]
FAIL=none SKIP_BUILD=1 bash "$tmp/scripts/create-dmg.sh" > "$tmp/log"
[[ -f "$tmp/dist/NotchFlow-0.2.3-arm64.dmg.sha256" ]]
if FAIL=none SKIP_BUILD=1 NOTCHFLOW_VERSION=0.2.4 bash "$tmp/scripts/create-dmg.sh" > "$tmp/log" 2>&1; then
  echo "DMG version override incorrectly relabeled a reused app" >&2
  exit 1
fi
grep -q 'mismatched app version' "$tmp/log"
echo "Release script regression tests passed"
