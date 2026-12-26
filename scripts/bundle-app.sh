#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
source "$ROOT_DIR/scripts/release-staging.sh"
begin_staging "$DIST_DIR"
trap finish_staging EXIT
APP_BUNDLE="$STAGE/NotchFlow.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ASSETS_DIR="$ROOT_DIR/assets"
VERSION="${NOTCHFLOW_VERSION:-0.6.0}"
BUILD_NUMBER="${NOTCHFLOW_BUILD_NUMBER:-1}"
SIGN_IDENTITY="${NOTCHFLOW_SIGN_IDENTITY:--}"

SDK_VERSION="$(xcrun --show-sdk-version 2>/dev/null || echo 14.0)"
SDK_PATH="$(xcrun --show-sdk-path 2>/dev/null || true)"

echo "Building NotchFlow v${VERSION} (release, macOS SDK ${SDK_VERSION})..."
cd "$ROOT_DIR"
if [ -n "$SDK_PATH" ]; then
  swift build -c release \
    -Xswiftc -sdk -Xswiftc "$SDK_PATH" \
    -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "$SDK_VERSION"
else
  swift build -c release
fi

BIN_DIR="$(swift build -c release --show-bin-path)"

mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_DIR/NotchFlowApp" "$MACOS_DIR/NotchFlowApp"
cp "$BIN_DIR/notchflow" "$MACOS_DIR/notchflow"
# Drop local debug paths from the distributed copies before signing.
xcrun strip -S "$MACOS_DIR/NotchFlowApp" "$MACOS_DIR/notchflow"

if [ -d "$BIN_DIR/NotchFlow_NotchFlowApp.bundle" ]; then
  cp -R "$BIN_DIR/NotchFlow_NotchFlowApp.bundle" "$RESOURCES_DIR/"
fi

mkdir -p "$RESOURCES_DIR/Brands" "$RESOURCES_DIR/MenuBar"
cp "$ROOT_DIR/Sources/NotchFlowApp/Resources/Brands/"*.svg "$RESOURCES_DIR/Brands/"
if [ -d "$ROOT_DIR/Sources/NotchFlowApp/Resources/MenuBar" ]; then
  cp "$ROOT_DIR/Sources/NotchFlowApp/Resources/MenuBar/"*.png "$RESOURCES_DIR/MenuBar/"
fi
if [ -f "$ASSETS_DIR/AppIcon.png" ]; then
  cp "$ASSETS_DIR/AppIcon.png" "$RESOURCES_DIR/AppIcon.png"
fi

# Compile App Icon:
# 1. Prefer Icon Composer `assets/AppIcon.icon` compiled via `actool` (produces Liquid Glass `Assets.car` + `AppIcon.icns`).
# 2. Fallback to `assets/AppIcon.icns` or `assets/AppIcon.png` via `sips` + `iconutil`.
ICON_PLIST_ENTRY=""
if [ -d "$ASSETS_DIR/AppIcon.icon" ] && command -v actool >/dev/null 2>&1; then
  TMP_ACT="$(mktemp -d "$STAGE/icons.XXXXXXXX")"
  actool "$ASSETS_DIR/AppIcon.icon" \
    --compile "$TMP_ACT" \
    --output-format human-readable-text \
    --output-partial-info-plist "$TMP_ACT/partial.plist" \
    --app-icon AppIcon \
    --include-all-app-icons \
    --enable-on-demand-resources NO \
    --development-region en \
    --target-device mac \
    --minimum-deployment-target 14.0 \
    --platform macosx >/dev/null
  [ -f "$TMP_ACT/Assets.car" ] && cp "$TMP_ACT/Assets.car" "$RESOURCES_DIR/Assets.car"
  [ -f "$TMP_ACT/AppIcon.icns" ] && cp "$TMP_ACT/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
  rm -rf "$TMP_ACT"
  ICON_PLIST_ENTRY="    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIconName</key>
    <string>AppIcon</string>"
elif [ -f "$ASSETS_DIR/AppIcon.icns" ]; then
  cp "$ASSETS_DIR/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
  ICON_PLIST_ENTRY="    <key>CFBundleIconFile</key>
    <string>AppIcon</string>"
elif [ -f "$ASSETS_DIR/AppIcon.png" ]; then
  ICONSET_DIR="$(mktemp -d "$STAGE/icons.XXXXXXXX")/AppIcon.iconset"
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
    <key>CFBundleSupportedPlatforms</key>
    <array><string>MacOSX</string></array>
    <key>DTPlatformName</key>
    <string>macosx</string>
    <key>DTSDKName</key>
    <string>macosx${SDK_VERSION}</string>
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
    <key>NSAppleEventsUsageDescription</key>
    <string>NotchFlow uses Automation to inspect terminal windows, tab order, and jump to a specific tab when you click it.</string>
</dict>
</plist>
EOF

# Sign nested code first. Only the GUI needs to automate terminal windows.
sign_args=(--force --sign "$SIGN_IDENTITY" --options runtime)
if [[ "$SIGN_IDENTITY" != "-" ]]; then
  sign_args+=(--timestamp)
fi
codesign "${sign_args[@]}" --identifier com.notchflow.app.cli "$MACOS_DIR/notchflow"
codesign "${sign_args[@]}" --entitlements "$ROOT_DIR/scripts/NotchFlow.entitlements" "$APP_BUNDLE"
codesign --verify --strict "$MACOS_DIR/notchflow"
codesign --verify --deep --strict "$APP_BUNDLE"
cp "$MACOS_DIR/notchflow" "$STAGE/notchflow"
publish_pair NotchFlow.app notchflow

echo "Built bundle: $DIST_DIR/NotchFlow.app"
echo "Built CLI:    $DIST_DIR/notchflow"
