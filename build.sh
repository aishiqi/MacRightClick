#!/bin/zsh
# Build, Developer ID-sign, notarize, and package a drag-to-Applications DMG.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="MacRightClick"
SCHEME="MacRightClick"
PROJECT="$ROOT/MacRightClick.xcodeproj"
TEAM_ID="36LWH3ZXTR"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

MARKETING_VERSION="$(awk -F'"' '/MARKETING_VERSION/ {print $2; exit}' "$ROOT/project.yml")"
BUILD_NUMBER="$(awk -F': ' '/CURRENT_PROJECT_VERSION/ {gsub(/ /,"",$2); print $2; exit}' "$ROOT/project.yml")"

DIST="$ROOT/dist"
WORK="$(mktemp -d /tmp/macrightclick-build.XXXXXX)"
ARCHIVE="$WORK/$APP_NAME.xcarchive"
EXPORT_DIR="$WORK/export"
EXPORT_OPTIONS="$WORK/ExportOptions.plist"
APP="$EXPORT_DIR/$APP_NAME.app"
DMG="$DIST/$APP_NAME-$MARKETING_VERSION.dmg"
# Volume name must not match the .app name. hdiutil mounts at
# /Volumes/<name> and then fails to write <name>.app into that path.
VOLUME_NAME="Install $APP_NAME"
cleanup() {
  if [[ -d "/Volumes/$VOLUME_NAME" ]]; then
    hdiutil detach "/Volumes/$VOLUME_NAME" -force -quiet 2>/dev/null || true
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT

log() { print -r -- "▸ $*"; }
die() { print -r -- "error: $*" >&2; exit 1; }

require() {
  [[ -x "$1" ]] || die "missing $1"
}

require "$DEVELOPER_DIR/usr/bin/xcodebuild"
require /usr/bin/hdiutil
require /usr/bin/codesign

mkdir -p "$DIST" "$WORK"
if [[ -d "/Volumes/$VOLUME_NAME" ]]; then
  hdiutil detach "/Volumes/$VOLUME_NAME" -force -quiet 2>/dev/null || true
  sleep 1
fi
rm -f "$DMG"

write_export_options() {
  local destination="$1"
  cat > "$EXPORT_OPTIONS" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>developer-id</string>
	<key>destination</key>
	<string>$destination</string>
	<key>teamID</key>
	<string>$TEAM_ID</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>signingCertificate</key>
	<string>Developer ID Application</string>
</dict>
</plist>
EOF
}

notarytool_auth=()
notarytool_auth_ready() {
  notarytool_auth=()
  if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    notarytool_auth=(--keychain-profile "$NOTARY_PROFILE")
    return 0
  fi
  if [[ -n "${NOTARY_KEY:-}" && -n "${NOTARY_KEY_ID:-}" && -n "${NOTARY_ISSUER:-}" ]]; then
    notarytool_auth=(--key "$NOTARY_KEY" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER")
    return 0
  fi
  if [[ -n "${NOTARY_APPLE_ID:-}" && -n "${NOTARY_PASSWORD:-}" ]]; then
    notarytool_auth=(--apple-id "$NOTARY_APPLE_ID" --password "$NOTARY_PASSWORD" --team-id "$TEAM_ID")
    return 0
  fi
  return 1
}

# Submits only. Callers staple, because a ticket cannot be stapled to a zip.
notarize_with_notarytool() {
  local file="$1"
  log "Submitting $(basename "$file") to Apple notarization"
  xcrun notarytool submit "$file" --wait --timeout 15m "${notarytool_auth[@]}"
}

wait_and_staple_app() {
  local tries=36
  local i
  log "Waiting for Apple to notarize $APP_NAME.app"
  for i in {1..$tries}; do
    if xcrun stapler staple "$APP" >/dev/null 2>&1; then
      xcrun stapler validate "$APP" >/dev/null
      log "Stapled notarization ticket onto $APP_NAME.app"
      return 0
    fi
    sleep 5
  done
  die "timed out waiting to staple $APP_NAME.app (about 3 minutes). Check Xcode Organizer → Archives."
}

log "Archiving $APP_NAME $MARKETING_VERSION ($BUILD_NUMBER)"
xcodebuild archive \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration Release \
  -archivePath "$ARCHIVE" \
  -destination "generic/platform=macOS" \
  -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  CODE_SIGN_STYLE=Automatic \
  | tail -20

[[ -d "$ARCHIVE" ]] || die "archive was not created"

log "Exporting Developer ID signed app"
write_export_options export
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportPath "$EXPORT_DIR" \
  -exportOptionsPlist "$EXPORT_OPTIONS" \
  -allowProvisioningUpdates \
  | tail -15

[[ -d "$APP" ]] || die "exported app missing at $APP"
codesign --verify --deep --strict "$APP"

if notarytool_auth_ready; then
  ditto -c -k --keepParent "$APP" "$WORK/$APP_NAME.zip"
  notarize_with_notarytool "$WORK/$APP_NAME.zip"
  xcrun stapler staple "$APP"
else
  log "Uploading archive for notarization via Xcode account"
  write_export_options upload
  xcodebuild -exportArchive \
    -archivePath "$ARCHIVE" \
    -exportPath "$WORK/upload" \
    -exportOptionsPlist "$EXPORT_OPTIONS" \
    -allowProvisioningUpdates \
    | tail -15
  wait_and_staple_app
fi

log "Building drag-to-Applications disk image"
STAGE="$WORK/dmgroot"
rm -rf "$STAGE"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG"
hdiutil create \
  -volname "$VOLUME_NAME" \
  -srcfolder "$STAGE" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$DMG"

DEVELOPER_ID="$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/{print $2; exit}')"
if [[ -n "$DEVELOPER_ID" ]]; then
  log "Signing disk image with $DEVELOPER_ID"
  codesign --force --sign "$DEVELOPER_ID" --timestamp "$DMG"
else
  log "No local Developer ID identity; leaving the disk image unsigned (the app inside is signed)"
fi

if notarytool_auth_ready; then
  notarize_with_notarytool "$DMG"
  xcrun stapler staple "$DMG"
else
  log "Stapled app is inside the DMG. To notarize the DMG itself, set NOTARY_PROFILE or NOTARY_KEY/NOTARY_KEY_ID/NOTARY_ISSUER and re-run."
fi

log "Verifying $APP_NAME.app"
codesign --verify --deep --strict --verbose=2 "$APP"
xcrun stapler validate "$APP"
spctl -a -vv -t install "$APP" || true

log "Done: $DMG"
ls -lh "$DMG"
