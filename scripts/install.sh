#!/usr/bin/env bash
set -euo pipefail

# NotchFlow One-Line Installer for macOS (Apple Silicon, macOS 14+)
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/hanqizheng/NotchFlow/main/scripts/install.sh | bash
# Optional env vars:
#   NOTCHFLOW_VERSION=0.7.1   Pin a signed release tag (default: latest release)
#   NOTCHFLOW_NO_SETUP=1      Skip automatic CLI/hook setup (`notchflow setup`)
#   NOTCHFLOW_NO_LAUNCH=1     Skip launching NotchFlow.app after install

REPO="hanqizheng/NotchFlow"
APP_DST="/Applications/NotchFlow.app"
ARCH="$(uname -m)"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Error: NotchFlow is a native macOS app (macOS 14.0+)." >&2
  exit 1
fi

if [[ "$ARCH" != "arm64" ]]; then
  echo "Warning: Prebuilt ZIPs target Apple Silicon (arm64). Detected '$ARCH'; build from source instead:" >&2
  echo "  git clone https://github.com/$REPO.git && cd NotchFlow && ./scripts/bundle-app.sh" >&2
  exit 1
fi

TMP_DIR="$(mktemp -d)"
STAGE=""
COMMITTED=0
cleanup() {
  if [[ -n "$STAGE" ]]; then
    if [[ "$COMMITTED" == 0 && -d "$STAGE/previous.app" ]]; then
      if [[ -e "$APP_DST" ]]; then
        mv "$APP_DST" "$STAGE/failed.app" || return 1
      fi
      mv "$STAGE/previous.app" "$APP_DST" || return 1
      echo "Restored previous NotchFlow.app." >&2
    fi
    rm -rf "$STAGE"
  fi
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

if [[ -n "${NOTCHFLOW_VERSION:-}" ]]; then
  TAG="v${NOTCHFLOW_VERSION#v}"
else
  echo "Resolving latest NotchFlow release..."
  # Use GitHub's public redirect, which doesn't consume the shared API quota.
  LATEST_URL="$(curl -fsSIL -o /dev/null -w '%{url_effective}' "https://github.com/$REPO/releases/latest")"
  TAG="${LATEST_URL##*/}"
fi

if [[ ! "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Error: invalid release tag." >&2
  exit 1
fi
ZIP_URL="https://github.com/$REPO/releases/download/$TAG/NotchFlow-${TAG#v}-arm64.zip"
SHA_URL="${ZIP_URL}.sha256"
EXPECTED_SHA="$(curl -fsSL "$SHA_URL" | awk '{print tolower($1)}')"
if [[ ! "$EXPECTED_SHA" =~ ^[0-9a-f]{64}$ ]]; then
  echo "Error: invalid SHA-256 file." >&2
  exit 1
fi

ZIP_FILE="$TMP_DIR/NotchFlow.zip"
echo "Downloading $ZIP_URL ..."
curl -fL --progress-bar "$ZIP_URL" -o "$ZIP_FILE"
ACTUAL_SHA="$(shasum -a 256 "$ZIP_FILE" | awk '{print $1}')"
if [[ "$EXPECTED_SHA" != "$ACTUAL_SHA" ]]; then
  echo "Error: SHA-256 mismatch! Expected $EXPECTED_SHA, got $ACTUAL_SHA" >&2
  exit 1
fi
echo "✓ Verified SHA-256 ($ACTUAL_SHA)"

echo "Extracting NotchFlow.app..."
ditto -x -k "$ZIP_FILE" "$TMP_DIR/unpacked"
[[ -d "$TMP_DIR/unpacked/NotchFlow.app" && ! -L "$TMP_DIR/unpacked/NotchFlow.app" ]] || exit 1

# Stage on the destination volume so replacement and recovery use renames.
STAGE="$(mktemp -d "$(dirname "$APP_DST")/.notchflow.XXXXXXXX")"
CANDIDATE="$STAGE/NotchFlow.app"
ditto "$TMP_DIR/unpacked/NotchFlow.app" "$CANDIDATE"
for binary in NotchFlowApp notchflow; do
  executable="$CANDIDATE/Contents/MacOS/$binary"
  if [[ ! -f "$executable" || ! -x "$executable" || -L "$executable" ]]; then
    echo "Error: missing or invalid $binary in bundle." >&2
    exit 1
  fi
done
# Check the public signing team as well as the release checksum before
# replacing the app or running the embedded setup tool.
DEVELOPER_ID='anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "4LCUBLV68G"'
codesign --verify --deep --strict -R="$DEVELOPER_ID and identifier \"com.notchflow.app\"" "$CANDIDATE"
codesign --verify --strict -R="$DEVELOPER_ID and identifier \"com.notchflow.app.cli\"" "$CANDIDATE/Contents/MacOS/notchflow"
if [[ "$(plutil -extract CFBundleShortVersionString raw "$CANDIDATE/Contents/Info.plist")" != "${TAG#v}" ]]; then
  echo "Error: app version does not match $TAG." >&2
  exit 1
fi
spctl --assess --type execute --verbose=2 "$CANDIDATE"

if pgrep -x NotchFlowApp >/dev/null 2>&1; then
  pkill -x NotchFlowApp || true
  sleep 0.4
fi

echo "Installing to $APP_DST ..."
if [[ -e "$APP_DST" ]]; then
  [[ -d "$APP_DST" && ! -L "$APP_DST" ]] || exit 1
  mv "$APP_DST" "$STAGE/previous.app"
fi
mv "$CANDIDATE" "$APP_DST"

CLI_BIN="$APP_DST/Contents/MacOS/notchflow"
if [[ "${NOTCHFLOW_NO_SETUP:-0}" != "1" ]]; then
  echo "Linking CLI & auto-connecting detected AI CLIs / iTerm2..."
  "$CLI_BIN" setup
fi
COMMITTED=1

if [[ "${NOTCHFLOW_NO_LAUNCH:-0}" != "1" ]]; then
  echo "Launching NotchFlow..."
  open "$APP_DST"
  sleep 1.2
  "$CLI_BIN" doctor || true
fi

echo ""
echo "✓ NotchFlow installed successfully."
echo "  App:      $APP_DST"
echo "  CLI:      ~/.local/bin/notchflow (ensure ~/.local/bin is in PATH)"
echo "  Hotkey:   ⌥⇧N to toggle Dynamic Island visibility"
