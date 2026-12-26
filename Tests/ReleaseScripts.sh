#!/usr/bin/env bash
# Exercise the real scripts with temporary app paths and simulated platform tools.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp" TMPDIR="$tmp" PATH="$tmp/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export NOTCHFLOW_NO_LAUNCH=1 NOTCHFLOW_NO_SETUP=0
unset NOTCHFLOW_VERSION NOTCHFLOW_SIGN_IDENTITY
mkdir -p "$tmp/bin" "$tmp/NotchFlow.app" "$tmp/dist/NotchFlow.app" "$tmp/scripts"
touch "$tmp/NotchFlow.app/old" "$tmp/dist/NotchFlow.app/old"
echo old > "$tmp/dist/notchflow"
sed 's|^APP_DST=.*|APP_DST="$HOME/NotchFlow.app"|' "$root/scripts/install.sh" > "$tmp/install.sh"
grep -Fqx 'APP_DST="$HOME/NotchFlow.app"' "$tmp/install.sh"
cp "$root/scripts/bundle-app.sh" "$root/scripts/release-staging.sh" "$root/scripts/release.sh" \
  "$root/scripts/NotchFlow.entitlements" "$tmp/scripts/"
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
record() { echo "$1" >> "$HOME/actions"; }
case "$(basename "$0")" in
  uname) if [[ "$1" == -s ]]; then echo Darwin; else echo arm64; fi ;;
  pgrep) exit 1 ;;
  pkill|open) exit 88 ;;
  curl)
    version="${NOTCHFLOW_VERSION:-0.6.0}"
    version="${version#v}"
    name="NotchFlow-$version-arm64.zip"
    url="https://github.com/hanqizheng/NotchFlow/releases/download/v$version/$name"
    case "$*" in
      *"https://github.com/hanqizheng/NotchFlow/releases/latest")
        [[ "$*" == *'%{url_effective}'* ]]
        record latest
        if [[ "$FAIL" == redirect ]]; then
          echo 'https://github.com/hanqizheng/NotchFlow/releases'
        else
          echo 'https://github.com/hanqizheng/NotchFlow/releases/tag/v0.6.0'
        fi
        ;;
      *"$url.sha256")
        record checksum
        case "$FAIL" in
          missing) exit 22 ;;
          malformed) echo bad ;;
          mismatch) printf 'bad' | shasum -a 256 ;;
          *) printf 'image' | shasum -a 256 ;;
        esac ;;
      *"$url -o "*) record download; printf 'image' > "${!#}" ;;
      *) exit 22 ;;
    esac ;;
  hdiutil)
    case "$1" in
      attach) touch "$HOME/mounted" ;;
      convert) touch "${!#}" ;;
    esac ;;
  osascript|sync|sleep|SetFile) exit 0 ;;
  xcodebuild)
    [[ "$1" == -exportNotarizedApp && "$2" == -archivePath && -d "$3/Submissions" && "$4" == -exportPath ]]
    record export
    mkdir -p "$5"
    cp -R "$HOME/dist/NotchFlow.app" "$5/" ;;
  shasum)
    if [[ "${!#}" == NotchFlow-*.zip ]]; then record hash; fi
    exec /usr/bin/shasum "$@" ;;
  ditto)
    # Real ZIP round trip on the fixture app, independent of the download mock.
    if [[ "${!#}" == "$HOME/dist/"* ]]; then
      case "$1" in
        -c) record pack ;;
        -x) record unpack ;;
        *) exit 1 ;;
      esac
      exec /usr/bin/ditto "$@"
    fi
    if [[ "$1" == -x ]]; then
      [[ "$2" == -k && -f "$3" && "$4" == */unpacked ]]
      record extract
      [[ "$FAIL" != extract ]] || exit 10
      app="$4/NotchFlow.app"
      if [[ "$FAIL" == symlink ]]; then
        mkdir -p "$4"
        ln -s "$HOME/build" "$app"
        exit 0
      fi
      mkdir -p "$app/Contents/MacOS"
      version="${NOTCHFLOW_VERSION:-0.6.0}"
      if [[ "$FAIL" == version ]]; then version=0.2.0; fi
      plutil -create xml1 "$app/Contents/Info.plist"
      plutil -insert CFBundleShortVersionString -string "${version#v}" "$app/Contents/Info.plist"
      printf '#!/bin/bash\necho setup >> "$HOME/actions"\n[[ "$FAIL" != setup ]]\n' > "$app/Contents/MacOS/notchflow"
      chmod +x "$app/Contents/MacOS/notchflow"
      if [[ "$FAIL" != incomplete ]]; then cp "$app/Contents/MacOS/notchflow" "$app/Contents/MacOS/NotchFlowApp"; fi
      exit 0
    fi
    [[ "$1" == */unpacked/NotchFlow.app && "$2" == */.notchflow.*/NotchFlow.app ]]
    record copy
    [[ "$FAIL" != copy ]] || exit 10
    cp -R "$1" "$2" ;;
  mv)
    if [[ "$FAIL" == swap && "$1" == */.notchflow.*/NotchFlow.app ]]; then exit 11; fi
    if [[ "$FAIL" == second && "$1" == */.notchflow.*/notchflow ]]; then exit 12; fi
    exec /bin/mv "$@" ;;
  codesign)
    if [[ "$1" == --verify ]]; then
      [[ "$*" == *--strict* && -e "${!#}" ]]
      if [[ "${!#}" != "$HOME/dist/"* || "${!#}" == */check/NotchFlow.app* ]]; then
        [[ "$*" == *"-R=anchor apple generic"* && "$*" == *"certificate leaf[subject.OU]"* ]]
        if [[ "${!#}" == */NotchFlow.app ]]; then
          [[ "$*" == *'identifier "com.notchflow.app"'* ]]
        else
          [[ "$*" == *'identifier "com.notchflow.app.cli"'* ]]
        fi
      fi
      if [[ "${!#}" == */NotchFlow.app ]]; then
        [[ "$*" == *--deep* ]]
        record verify-app
        [[ "$FAIL" != signature ]]
      else
        [[ "${!#}" == */Contents/MacOS/notchflow ]]
        record verify-cli
        [[ "$FAIL" != cli-signature ]]
      fi
    else
      [[ "$*" == *"--options runtime"* && "$*" != *--deep* ]]
      if [[ -n "${NOTCHFLOW_SIGN_IDENTITY:-}" ]]; then
        [[ "$*" == *"--sign $NOTCHFLOW_SIGN_IDENTITY"* && "$*" == *--timestamp* ]]
      else
        [[ "$*" == *"--sign - "* && "$*" != *--timestamp* ]]
      fi
      if [[ "${!#}" == */NotchFlow.app ]]; then
        [[ "$*" == *"--entitlements $HOME/scripts/NotchFlow.entitlements"* ]]
        record sign-app
      else
        [[ "${!#}" == */Contents/MacOS/notchflow && "$*" != *--entitlements* && "$*" == *"--identifier com.notchflow.app.cli"* ]]
        record sign-cli
      fi
    fi ;;
  spctl)
    [[ "$*" == *"--assess --type execute"* && "${!#}" == */NotchFlow.app ]]
    record gatekeeper
    [[ "$FAIL" != gatekeeper ]] ;;
  syspolicy_check)
    [[ "$1" == distribution && "$2" == */check/NotchFlow.app ]]
    record policy
    [[ "$FAIL" != policy ]] ;;
  swift) echo "$HOME/build" ;;
  xcrun)
    if [[ "$1" == strip ]]; then
      [[ "$2" == -S && "$3" == */Contents/MacOS/NotchFlowApp && "$4" == */Contents/MacOS/notchflow ]]
      record strip
    elif [[ "$1" == stapler ]]; then
      [[ "$2" == validate && "$3" == */check/NotchFlow.app ]]
      record ticket
      [[ "$FAIL" != ticket ]]
    fi ;;
  xattr) record xattr ;;
esac
MOCK
chmod +x "$tmp/bin/mock"
for tool in uname pgrep pkill open curl hdiutil ditto mv codesign spctl swift xcrun xattr \
  xcodebuild syspolicy_check shasum osascript sync sleep SetFile; do
  ln -s mock "$tmp/bin/$tool"
done
for failure in redirect missing malformed mismatch extract symlink copy incomplete version signature cli-signature gatekeeper swap setup; do
  : > "$tmp/actions"
  if FAIL="$failure" bash "$tmp/install.sh" > "$tmp/log" 2>&1; then
    echo "Installer ignored $failure" >&2
    exit 1
  fi
  [[ -f "$tmp/NotchFlow.app/old" ]]
  case "$failure" in
    redirect) [[ "$(xargs < "$tmp/actions")" == 'latest' ]] ;;
    missing|malformed) [[ "$(xargs < "$tmp/actions")" == 'latest checksum' ]] ;;
    mismatch) [[ "$(xargs < "$tmp/actions")" == 'latest checksum download' ]] ;;
    extract|symlink) [[ "$(xargs < "$tmp/actions")" == 'latest checksum download extract' ]] ;;
    *) grep -qx extract "$tmp/actions" ;;
  esac
  if [[ "$failure" != setup ]] && grep -qx setup "$tmp/actions"; then exit 1; fi
done
: > "$tmp/actions"
FAIL=none bash "$tmp/install.sh" > "$tmp/log"
[[ -x "$tmp/NotchFlow.app/Contents/MacOS/notchflow" && ! -e "$tmp/NotchFlow.app/old" ]]
[[ "$(xargs < "$tmp/actions")" == 'latest checksum download extract copy verify-app verify-cli gatekeeper setup' ]]
: > "$tmp/actions"
FAIL=none NOTCHFLOW_VERSION=v0.6.1 bash "$tmp/install.sh" > "$tmp/log"
[[ "$(xargs < "$tmp/actions")" == 'checksum download extract copy verify-app verify-cli gatekeeper setup' ]]
[[ "$(plutil -extract CFBundleShortVersionString raw "$tmp/NotchFlow.app/Contents/Info.plist")" == 0.6.1 ]]
for failure in signature cli-signature swap second; do
  if FAIL="$failure" bash "$tmp/scripts/bundle-app.sh" > "$tmp/log" 2>&1; then
    echo "Packaging ignored $failure" >&2
    exit 1
  fi
  [[ -f "$tmp/dist/NotchFlow.app/old" && "$(cat "$tmp/dist/notchflow")" == old ]]
done
: > "$tmp/actions"
FAIL=none bash "$tmp/scripts/bundle-app.sh" > "$tmp/log"
[[ "$(xargs < "$tmp/actions")" == 'strip sign-cli sign-app verify-cli verify-app' ]]
[[ "$(cat "$tmp/dist/notchflow")" == new && ! -e "$tmp/dist/NotchFlow.app/old" ]]
plist="$tmp/dist/NotchFlow.app/Contents/Info.plist"
[[ "$(plutil -extract CFBundleShortVersionString raw "$plist")" == 0.6.0 ]]

# Export must assess the copy inside the actual ZIP before replacing either file.
archive="$tmp/NotchFlow.xcarchive"
mkdir -p "$archive/Submissions"
zip=NotchFlow-0.6.0-arm64.zip
echo previous > "$tmp/dist/$zip"
echo previous-sha > "$tmp/dist/$zip.sha256"
for failure in signature cli-signature ticket gatekeeper policy; do
  : > "$tmp/actions"
  if FAIL="$failure" bash "$tmp/scripts/release.sh" export "$archive" > "$tmp/log" 2>&1; then
    echo "Release export ignored $failure" >&2
    exit 1
  fi
  [[ "$(cat "$tmp/dist/$zip")" == previous && "$(cat "$tmp/dist/$zip.sha256")" == previous-sha ]]
  if grep -qx hash "$tmp/actions"; then exit 1; fi
done
: > "$tmp/actions"
FAIL=none bash "$tmp/scripts/release.sh" export "$archive" > "$tmp/log"
[[ "$(xargs < "$tmp/actions")" == 'export pack unpack verify-app verify-cli ticket gatekeeper policy hash' ]]
(cd "$tmp/dist" && shasum -a 256 -c "$zip.sha256")

: > "$tmp/actions"
FAIL=none NOTCHFLOW_SIGN_IDENTITY='Developer ID Application: Test' NOTCHFLOW_VERSION=0.2.3 bash "$tmp/scripts/bundle-app.sh" > "$tmp/log"
[[ "$(xargs < "$tmp/actions")" == 'strip sign-cli sign-app verify-cli verify-app' ]]
[[ "$(plutil -extract CFBundleShortVersionString raw "$plist")" == 0.2.3 ]]
FAIL=none SKIP_BUILD=1 bash "$tmp/scripts/create-dmg.sh" > "$tmp/log"
[[ -f "$tmp/dist/NotchFlow-0.2.3-arm64.dmg.sha256" ]]
if FAIL=none SKIP_BUILD=1 NOTCHFLOW_VERSION=0.2.4 bash "$tmp/scripts/create-dmg.sh" > "$tmp/log" 2>&1; then
  echo "DMG version override incorrectly relabeled a reused app" >&2
  exit 1
fi
grep -q 'mismatched app version' "$tmp/log"
echo "Release script regression tests passed"
