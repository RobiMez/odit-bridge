#!/bin/bash
# Notarize OditBridge (tools/notarize.sh), zip it and publish that as a GitHub
# release on RobiMez/odit-bridge.
#
#   tools/release.sh notes.md
#
# Needs what tools/notarize.sh needs, and gh signed in to an account that can
# write the repo (RobiMez itself, or GH_USER=...).
#
# A zip and not a DMG: the app inside carries Apple's ticket either way, and a
# DMG would have to be notarized as well, with a login of its own.

set -euo pipefail

cd "$(dirname "$0")/.."

NOTES="${1:?the release notes file}"
GH_USER="${GH_USER:-RobiMez}"
REPO=RobiMez/odit-bridge
VERSION="$(sed -n 's/.*MARKETING_VERSION: "\(.*\)"/\1/p' project.yml)"
TAG="v${VERSION:?not in project.yml}"
APP="dist/$VERSION/OditBridge.app"
ZIP="dist/$VERSION/OditBridge-$VERSION.zip"

[ -z "$(git status --porcelain)" ] || { echo "[fail] Commit first"; exit 1; }
git fetch -q origin
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/master)" ] || { echo "[fail] Push to master first: the tag goes there"; exit 1; }

# An app already notarized from this commit ships as it is.
if [ "$(cat "dist/$VERSION/commit" 2>/dev/null)" != "$(git rev-parse HEAD)" ]; then
  tools/notarize.sh
fi
xcrun stapler validate -q "$APP"
spctl --assess --type execute "$APP"

rm -f "$ZIP"
# ditto keeps the signature whole; zip doesn't.
ditto -c -k --keepParent "$APP" "$ZIP"

GH_TOKEN="$(gh auth token --user "$GH_USER")" gh release create "$TAG" "$ZIP" \
  --repo "$REPO" --title "OditBridge $VERSION" --notes-file "$NOTES"
echo "[done] https://github.com/$REPO/releases/tag/$TAG"
