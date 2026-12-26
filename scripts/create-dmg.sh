#!/usr/bin/env bash
# Local Finder layout preview only. Use release.sh for notarized GitHub builds.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
ASSETS_DIR="$ROOT_DIR/assets"
ARCH="$(uname -m)"
VOLUME_NAME="NotchFlow Installer"
APP_BUNDLE="$DIST_DIR/NotchFlow.app"
BG_PNG="$ASSETS_DIR/dmg-background.png"

# Ensure latest release app bundle exists (or pass SKIP_BUILD=1 to reuse dist/NotchFlow.app)
if [ "${SKIP_BUILD:-0}" != "1" ] || [ ! -d "$APP_BUNDLE" ]; then
  "$ROOT_DIR/scripts/bundle-app.sh"
fi

# Even when reusing a build, name the image after the app it contains.
VERSION="$(plutil -extract CFBundleShortVersionString raw "$APP_BUNDLE/Contents/Info.plist")"
if [[ ! "$VERSION" =~ ^[0-9][A-Za-z0-9.+-]*$ || "$VERSION" != "${NOTCHFLOW_VERSION:-$VERSION}" ]]; then
  echo "Invalid or mismatched app version: $VERSION (requested ${NOTCHFLOW_VERSION:-default})" >&2
  exit 1
fi
DMG_NAME="NotchFlow-${VERSION}-${ARCH}.dmg"
FINAL_DMG="$DIST_DIR/$DMG_NAME"

# Generate curved-grid studio background if not already present (or regenerate with REGEN_BG=1)
if [ "${REGEN_BG:-0}" = "1" ] || [ ! -f "$BG_PNG" ]; then
  python3 "$ROOT_DIR/scripts/generate-dmg-bg.py" "$BG_PNG"
fi

source "$ROOT_DIR/scripts/release-staging.sh"
begin_staging "$DIST_DIR"
WORK_DIR="$STAGE"
STAGE_DIR="$WORK_DIR/stage"
RW_DMG="$WORK_DIR/NotchFlow-rw.dmg"
MOUNT_DIR="/Volumes/$VOLUME_NAME"

cleanup() {
  if [ -d "$MOUNT_DIR" ]; then
    hdiutil detach "$MOUNT_DIR" -force >/dev/null 2>&1 || true
  fi
  finish_staging
}
trap cleanup EXIT

# Detach any stale installer mount with the same name
if [ -d "$MOUNT_DIR" ]; then
  hdiutil detach "$MOUNT_DIR" -force >/dev/null 2>&1 || true
fi

mkdir -p "$STAGE_DIR/.background"
cp -R "$APP_BUNDLE" "$STAGE_DIR/NotchFlow.app"
ln -s /Applications "$STAGE_DIR/Applications"
cp "$BG_PNG" "$STAGE_DIR/.background/background.png"

# Optional volume icon matching the app icon
if [ -f "$APP_BUNDLE/Contents/Resources/AppIcon.icns" ]; then
  cp "$APP_BUNDLE/Contents/Resources/AppIcon.icns" "$STAGE_DIR/.VolumeIcon.icns"
fi

echo "Creating writable DMG image..."
hdiutil create \
  -srcfolder "$STAGE_DIR" \
  -volname "$VOLUME_NAME" \
  -fs HFS+ \
  -fsargs "-c c=64,a=16,e=16" \
  -format UDRW \
  -size 60m \
  "$RW_DMG" >/dev/null

echo "Mounting DMG for Finder layout customization..."
hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG" >/dev/null
sleep 1

# Enable custom volume icon flag if .VolumeIcon.icns is present
if [ -f "$MOUNT_DIR/.VolumeIcon.icns" ] && command -v SetFile >/dev/null 2>&1; then
  SetFile -a C "$MOUNT_DIR" || true
fi

# Style the Finder installer window: 640x400 pt clean canvas, 112pt icons, NotchFlow -> Applications
osascript << EOF
tell application "Finder"
  tell disk "$VOLUME_NAME"
    open
    delay 0.8
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set bounds of container window to {260, 180, 900, 608}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 112
    set text size of viewOptions to 13
    set background picture of viewOptions to file ".background:background.png"
    set position of item "NotchFlow.app" of container window to {185, 195}
    set position of item "Applications" of container window to {455, 195}
    close
    open
    update without registering applications
    delay 1.2
    close
  end tell
end tell
EOF

# Keep .background hidden and ensure Spotlight doesn't pollute the DMG
if command -v SetFile >/dev/null 2>&1; then
  SetFile -a V "$MOUNT_DIR/.background" || true
fi
rm -rf "$MOUNT_DIR/.fseventsd" "$MOUNT_DIR/.Trashes" 2>/dev/null || true

sync
sleep 0.5
hdiutil detach "$MOUNT_DIR" >/dev/null

echo "Compressing final UDZO DMG..."
hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -o "$STAGE/$DMG_NAME" >/dev/null

# Use the basename so `shasum -a 256 -c` works anywhere.
(cd "$STAGE" && shasum -a 256 "$DMG_NAME" > "$DMG_NAME.sha256")
publish_pair "$DMG_NAME" "$DMG_NAME.sha256"

echo ""
echo "Created DMG: $FINAL_DMG"
echo "Local preview only. Use scripts/release.sh for public distribution."
echo "Checksum:    $FINAL_DMG.sha256"
cat "$FINAL_DMG.sha256"
