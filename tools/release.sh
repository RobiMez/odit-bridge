#!/bin/bash
# Notarize OditBridge (tools/notarize.sh), pack it into a DMG and publish that
# as a GitHub release on RobiMez/odit-bridge.
#
# One-time setup this script expects:
#   1. What tools/notarize.sh needs: Brica Studio's Developer ID certificate in
#      the login keychain, and Xcode signed in to that team.
#   2. A notarytool login for Brica Studio, for the DMG:
#        xcrun notarytool store-credentials brica-notary \
#          --apple-id <apple-id-email> --team-id NQMUAFCUN5
#      Override the profile name with NOTARY_PROFILE=... env var.
#   3. gh CLI logged in to an account that can write RobiMez/odit-bridge
#      (RobiMez itself). Override with GH_USER=... env var.
#
# The app is notarized separately from the DMG so BOTH carry stapled tickets
# — the app alone matters once it's dragged out of the mounted image.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

IDENTITY="Developer ID Application: Brica Studio LLC (NQMUAFCUN5)"
NOTARY_PROFILE="${NOTARY_PROFILE:-brica-notary}"
GH_USER="${GH_USER:-RobiMez}"
REPO="${REPO:-RobiMez/odit-bridge}"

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

tools/notarize.sh
DIST="$ROOT/dist/$VERSION"
APP="$DIST/OditBridge.app"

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
