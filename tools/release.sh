#!/bin/bash
# Build a Developer ID-signed, notarized OditBridge.dmg and publish it as a
# GitHub release on RobiMez/odit-bridge.
#
# One-time setup this script expects:
#   1. A "Developer ID Application" certificate (with its private key) in the
#      login keychain. Auto-detected; override with IDENTITY=... env var.
#   2. Notarization credentials stored as a notarytool keychain profile:
#        xcrun notarytool store-credentials odit-notary \
#          --apple-id <apple-id-email> --team-id <TEAMID> --password <app-specific-password>
#      Override the profile name with NOTARY_PROFILE=... env var.
#   3. gh CLI logged in to an account that can write RobiMez/odit-bridge
#      (RobiMez itself). Override with GH_USER=... env var.
#
# Flow: Release build -> notarize the .app (zip) -> staple app -> build DMG
# -> sign DMG -> notarize DMG -> staple DMG -> gh release create.
# The app is notarized separately from the DMG so BOTH carry stapled tickets
# — the app alone matters once it's dragged out of the mounted image.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

NOTARY_PROFILE="${NOTARY_PROFILE:-odit-notary}"
GH_USER="${GH_USER:-RobiMez}"
REPO="${REPO:-RobiMez/odit-bridge}"

# --- Signing identity -------------------------------------------------------
if [ -z "${IDENTITY:-}" ]; then
  IDENTITY="$(security find-identity -v -p codesigning \
    | grep -o '"Developer ID Application: [^"]*"' | head -1 | tr -d '"')"
fi
if [ -z "$IDENTITY" ]; then
  echo "[fail] No 'Developer ID Application' identity in the keychain."
  echo "       Install the Novarch LLC Developer ID cert first (see README)."
  exit 1
fi
TEAM_ID="$(echo "$IDENTITY" | sed -n 's/.*(\([A-Z0-9]*\))$/\1/p')"
echo "[sign] $IDENTITY (team $TEAM_ID)"

# --- Version ----------------------------------------------------------------
VERSION="$(sed -n 's/.*MARKETING_VERSION: "\(.*\)"/\1/p' project.yml)"
if [ -z "$VERSION" ]; then
  echo "[fail] Could not read MARKETING_VERSION from project.yml"
  exit 1
fi
TAG="v$VERSION"
echo "[version] $VERSION (tag $TAG)"

if [ -n "$(git status --porcelain)" ]; then
  echo "[fail] Working tree is dirty — commit or stash before releasing."
  exit 1
fi

DIST="$ROOT/dist"
rm -rf "$DIST"
mkdir -p "$DIST"

# --- Build ------------------------------------------------------------------
echo "[build] Release"
xcodegen generate > /dev/null
xcodebuild \
  -project OditBridge.xcodeproj \
  -scheme OditBridge \
  -configuration Release \
  -derivedDataPath "$DIST/derived" \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="$IDENTITY" \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  OTHER_CODE_SIGN_FLAGS="--timestamp" \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
  > /tmp/odit-release-build.log 2>&1 || {
    tail -40 /tmp/odit-release-build.log
    echo "[fail] build failed; full log at /tmp/odit-release-build.log"
    exit 1
  }

APP="$DIST/derived/Build/Products/Release/OditBridge.app"
codesign --verify --strict --deep "$APP"
echo "[ok] built and signed: $APP"

# --- Notarize the app -------------------------------------------------------
echo "[notarize] app"
ditto -c -k --keepParent "$APP" "$DIST/OditBridge.zip"
xcrun notarytool submit "$DIST/OditBridge.zip" \
  --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$APP"

# --- DMG --------------------------------------------------------------------
echo "[dmg] packaging"
STAGE="$DIST/dmg-stage"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/OditBridge.app"
ln -s /Applications "$STAGE/Applications"
DMG="$DIST/OditBridge-$VERSION.dmg"
hdiutil create -volname "OditBridge" -srcfolder "$STAGE" -ov -format UDZO "$DMG" > /dev/null
codesign --sign "$IDENTITY" --timestamp "$DMG"

echo "[notarize] dmg"
xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$DMG"

echo "[verify] gatekeeper"
spctl --assess --type open --context context:primary-signature -v "$DMG"

# --- GitHub release ---------------------------------------------------------
echo "[release] $TAG -> $REPO"
GH_TOKEN="$(gh auth token --user "$GH_USER")" gh release create "$TAG" "$DMG" \
  --repo "$REPO" \
  --title "OditBridge $TAG" \
  --generate-notes

echo "[done] $DMG shipped to https://github.com/$REPO/releases/tag/$TAG"
