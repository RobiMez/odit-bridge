#!/bin/bash
# Build the Release app, sign it as Brica Studio LLC, have Apple notarize it
# and leave it in dist/<version>/. Nothing is published or installed.
#
# Needs Brica Studio's "Developer ID Application" certificate in the login
# keychain and Xcode signed in to that team: the upload to Apple goes through
# Xcode's account.

set -euo pipefail

cd "$(dirname "$0")/.."

TEAM=NQMUAFCUN5
IDENTITY="Developer ID Application: Brica Studio LLC ($TEAM)"
VERSION="$(sed -n 's/.*MARKETING_VERSION: "\(.*\)"/\1/p' project.yml)"
DIST="$PWD/dist/${VERSION:?not in project.yml}"
LOG="$DIST/build.log"
ARCHIVE="$DIST/OditBridge.xcarchive"

security find-identity -v -p codesigning | grep -qF "$IDENTITY" || {
  echo "[fail] '$IDENTITY' isn't in the keychain"
  exit 1
}
rm -rf "$DIST"
mkdir -p "$DIST"

echo "[build] Release"
xcodegen generate --quiet
xcodebuild archive -project OditBridge.xcodeproj -scheme OditBridge -configuration Release \
  -destination "generic/platform=macOS" -derivedDataPath build/release -archivePath "$ARCHIVE" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$IDENTITY" DEVELOPMENT_TEAM="$TEAM" \
  OTHER_CODE_SIGN_FLAGS="--timestamp" > "$LOG" 2>&1 || {
  grep -E "error:|FAILED" "$LOG" | sort -u
  echo "[fail] The whole log is in $LOG"
  exit 1
}

echo "[notarize] sending to Apple"
cat > "$DIST/export.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key><string>developer-id</string>
	<key>destination</key><string>upload</string>
	<key>teamID</key><string>$TEAM</string>
	<key>signingStyle</key><string>manual</string>
	<key>signingCertificate</key><string>$IDENTITY</string>
</dict>
</plist>
PLIST
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$DIST/export.plist" \
  -exportPath "$DIST/upload" >> "$LOG" 2>&1 || {
  grep -E "error:|FAILED" "$LOG" | sort -u
  echo "[fail] Apple didn't take it. The whole log is in $LOG"
  exit 1
}

# Apple usually answers within a few minutes. The app comes back stapled.
for _ in $(seq 40); do
  if xcodebuild -exportNotarizedApp -archivePath "$ARCHIVE" -exportPath "$DIST" >> "$LOG" 2>&1; then break; fi
  sleep 15
done
APP="$DIST/OditBridge.app"
[ -d "$APP" ] || { echo "[fail] No notarized app after 10 minutes. The whole log is in $LOG"; exit 1; }

xcrun stapler validate -q "$APP"
codesign --verify --strict --deep "$APP"
spctl --assess --type execute -v "$APP"
[ -n "$(git status --porcelain)" ] || git rev-parse HEAD > "$DIST/commit"
echo "[done] $APP"
