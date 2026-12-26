#!/usr/bin/env bash
# Developer ID distribution via the Apple account already signed in to Xcode.
# Usage: ./scripts/release.sh submit
#        ./scripts/release.sh export dist/.../NotchFlow.xcarchive
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
TEAM_ID="4LCUBLV68G"
source "$ROOT_DIR/scripts/release-staging.sh"

submit() {
  [[ "$(uname -m)" == arm64 ]] || { echo "Build on Apple Silicon." >&2; exit 1; }
  NOTCHFLOW_SIGN_IDENTITY=- "$ROOT_DIR/scripts/bundle-app.sh"
  local work archive
  work="$(mktemp -d "$DIST_DIR/notary.XXXXXXXX")"
  archive="$work/NotchFlow.xcarchive"

  # SwiftPM produces executables, so wrap our app in the standard archive
  # layout for Xcode's automatic Developer ID signing and notarization.
  python3 - "$DIST_DIR/NotchFlow.app" "$archive" "$TEAM_ID" <<'PY'
import datetime
import pathlib
import plistlib
import subprocess
import sys

app, archive = map(pathlib.Path, sys.argv[1:3])
team = sys.argv[3]
destination = archive / "Products/Applications/NotchFlow.app"
destination.parent.mkdir(parents=True)
subprocess.run(["ditto", app, destination], check=True)
info = plistlib.loads((destination / "Contents/Info.plist").read_bytes())
properties = {key: info[key] for key in ("CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion")}
properties.update(ApplicationPath="Applications/NotchFlow.app", Architectures=["arm64"],
                  Team=team, SigningIdentity="-")
metadata = dict(ArchiveVersion=2, CreationDate=datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None),
                Name="NotchFlow", SchemeName="NotchFlowApp", ApplicationProperties=properties)
(archive / "Info.plist").write_bytes(plistlib.dumps(metadata))
options = dict(method="developer-id", destination="upload", teamID=team, signingStyle="automatic",
               uploadSymbols=False, manageAppVersionAndBuildNumber=False)
(archive.parent / "upload.plist").write_bytes(plistlib.dumps(options))
PY
  xcodebuild -exportArchive -archivePath "$archive" -allowProvisioningUpdates \
    -exportOptionsPlist "$work/upload.plist" -exportPath "$work/submission"
  echo "Once Apple completes notarization, run:"
  printf './scripts/release.sh export %q\n' "$archive"
}

verify_release() {
  local app="$1"
  local cli="$app/Contents/MacOS/notchflow"
  local requirement="anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"$TEAM_ID\""
  codesign --verify --strict --deep -R="$requirement and identifier \"com.notchflow.app\"" "$app"
  codesign --verify --strict -R="$requirement and identifier \"com.notchflow.app.cli\"" "$cli"
  xcrun stapler validate "$app"
  spctl --assess --type execute --verbose=2 "$app"
  syspolicy_check distribution "$app"
}

export_zip() {
  local archive="$1" app version name
  [[ -d "$archive/Submissions" ]] || { echo "Expected a submitted .xcarchive." >&2; exit 1; }
  begin_staging "$DIST_DIR"
  trap finish_staging EXIT
  xcodebuild -exportNotarizedApp -archivePath "$archive" -exportPath "$STAGE/export"
  app="$STAGE/export/NotchFlow.app"
  version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
  if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || "$version" != "${NOTCHFLOW_VERSION:-$version}" ]]; then
    echo "Invalid or mismatched release version: $version" >&2
    exit 1
  fi
  name="NotchFlow-$version-arm64.zip"
  # Only the exported app goes into the ZIP. Keep archives, accounts and
  # distribution logs local. Verify the actual extracted payload before publishing.
  ditto -c -k --keepParent --norsrc --noextattr --noacl "$app" "$STAGE/$name"
  ditto -x -k "$STAGE/$name" "$STAGE/check"
  verify_release "$STAGE/check/NotchFlow.app"
  (cd "$STAGE" && shasum -a 256 "$name" > "$name.sha256")
  publish_pair "$name" "$name.sha256"
  cat "$DIST_DIR/$name.sha256"
}

case "${1:-}" in
  submit) submit ;;
  export) export_zip "${2:?Specify the submitted .xcarchive}" ;;
  *) echo "Usage: $0 submit | export <archive.xcarchive>" >&2; exit 2 ;;
esac
