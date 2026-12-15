#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/NotchFlow.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ASSETS_DIR="$ROOT_DIR/assets"
VERSION="${NOTCHFLOW_VERSION:-0.1.0}"
BUILD_NUMBER="${NOTCHFLOW_BUILD_NUMBER:-1}"
SIGN_IDENTITY="${NOTCHFLOW_SIGN_IDENTITY:--}"

echo "Building NotchFlow v${VERSION} (release)..."
cd "$ROOT_DIR"
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_DIR/NotchFlowApp" "$MACOS_DIR/NotchFlowApp"
cp "$BIN_DIR/notchflow" "$DIST_DIR/notchflow"
cp "$BIN_DIR/notchflow" "$MACOS_DIR/notchflow"

if [ -d "$BIN_DIR/NotchFlow_NotchFlowApp.bundle" ]; then
  rm -rf "$RESOURCES_DIR/NotchFlow_NotchFlowApp.bundle"
  cp -R "$BIN_DIR/NotchFlow_NotchFlowApp.bundle" "$RESOURCES_DIR/"
fi

mkdir -p "$RESOURCES_DIR/Brands"
cp "$ROOT_DIR/Sources/NotchFlowApp/Resources/Brands/"*.svg "$RESOURCES_DIR/Brands/"

# Resolve AppIcon.icns:
# 1. If assets/AppIcon.icns exists, copy directly.
# 2. Else if assets/AppIcon.png (1024x1024 recommended) exists, compile to AppIcon.icns via iconutil.
ICON_PLIST_ENTRY=""
if [ -f "$ASSETS_DIR/AppIcon.icns" ]; then
  cp "$ASSETS_DIR/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
  ICON_PLIST_ENTRY="    <key>CFBundleIconFile</key>
    <string>AppIcon</string>"
elif [ -f "$ASSETS_DIR/AppIcon.png" ]; then
  ICONSET_DIR="$(mktemp -d)/AppIcon.iconset"
  mkdir -p "$ICONSET_DIR"
  for sz in 16 32 128 256 512; do
    sips -z "$sz" "$sz" "$ASSETS_DIR/AppIcon.png" --out "$ICONSET_DIR/icon_${sz}x${sz}.png" >/dev/null
    sz2=$((sz * 2))
    sips -z "$sz2" "$sz2" "$ASSETS_DIR/AppIcon.png" --out "$ICONSET_DIR/icon_${sz}x${sz}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"
  rm -rf "$(dirname "$ICONSET_DIR")"
  ICON_PLIST_ENTRY="    <key>CFBundleIconFile</key>
    <string>AppIcon</string>"
fi

cat > "$CONTENTS_DIR/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>NotchFlowApp</string>
    <key>CFBundleIdentifier</key>
    <string>com.notchflow.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>NotchFlow</string>
    <key>CFBundleDisplayName</key>
    <string>NotchFlow</string>
${ICON_PLIST_ENTRY}
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE" >/dev/null 2>&1 || true

echo "Built bundle: $APP_BUNDLE"
echo "Built CLI:    $DIST_DIR/notchflow"
