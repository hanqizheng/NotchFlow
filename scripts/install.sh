#!/usr/bin/env bash
set -euo pipefail

# NotchFlow One-Line Installer for macOS (Apple Silicon, macOS 14+)
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/hanqizheng/NotchFlow/main/scripts/install.sh | bash
# Optional env vars:
#   NOTCHFLOW_VERSION=0.1.0   Pin a specific release tag (default: latest release)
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
  echo "Warning: Prebuilt DMGs target Apple Silicon (arm64). Detected '$ARCH'; build from source instead:" >&2
  echo "  git clone https://github.com/$REPO.git && cd NotchFlow && ./scripts/bundle-app.sh" >&2
  exit 1
fi

TMP_DIR="$(mktemp -d)"
MOUNT_POINT="$TMP_DIR/mnt"
mkdir -p "$MOUNT_POINT"

cleanup() {
  if mount | grep -q "$MOUNT_POINT"; then
    hdiutil detach "$MOUNT_POINT" -force >/dev/null 2>&1 || true
  fi
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

if [[ -n "${NOTCHFLOW_VERSION:-}" ]]; then
  TAG="v${NOTCHFLOW_VERSION#v}"
  DMG_URL="https://github.com/$REPO/releases/download/$TAG/NotchFlow-${TAG#v}-arm64.dmg"
  SHA_URL="${DMG_URL}.sha256"
else
  echo "Resolving latest NotchFlow release..."
  RELEASE_JSON="$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest")"
  DMG_URL="$(python3 -c 'import json,sys; d=json.load(sys.stdin); print(next(a["browser_download_url"] for a in d.get("assets",[]) if a["name"].endswith("-arm64.dmg")))' <<< "$RELEASE_JSON")"
  SHA_URL="$(python3 -c 'import json,sys; d=json.load(sys.stdin); print(next((a["browser_download_url"] for a in d.get("assets",[]) if a["name"].endswith("-arm64.dmg.sha256")), ""))' <<< "$RELEASE_JSON")"
fi

DMG_FILE="$TMP_DIR/NotchFlow.dmg"
echo "Downloading $DMG_URL ..."
curl -fL --progress-bar "$DMG_URL" -o "$DMG_FILE"

if [[ -n "$SHA_URL" ]]; then
  EXPECTED_SHA="$(curl -fsSL "$SHA_URL" | awk '{print $1}')"
  ACTUAL_SHA="$(shasum -a 256 "$DMG_FILE" | awk '{print $1}')"
  if [[ "$EXPECTED_SHA" != "$ACTUAL_SHA" ]]; then
    echo "Error: SHA-256 mismatch! Expected $EXPECTED_SHA, got $ACTUAL_SHA" >&2
    exit 1
  fi
  echo "✓ Verified SHA-256 ($ACTUAL_SHA)"
fi

echo "Mounting installer image..."
hdiutil attach "$DMG_FILE" -mountpoint "$MOUNT_POINT" -nobrowse -quiet

if pgrep -x NotchFlowApp >/dev/null 2>&1; then
  pkill -x NotchFlowApp || true
  sleep 0.4
fi

echo "Installing to $APP_DST ..."
rm -rf "$APP_DST"
ditto "$MOUNT_POINT/NotchFlow.app" "$APP_DST"
xattr -cr "$APP_DST" 2>/dev/null || true

CLI_BIN="$APP_DST/Contents/MacOS/notchflow"
if [[ "${NOTCHFLOW_NO_SETUP:-0}" != "1" ]]; then
  echo "Linking CLI & auto-connecting detected AI CLIs / iTerm2..."
  "$CLI_BIN" setup
fi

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
