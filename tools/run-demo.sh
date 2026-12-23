#!/bin/bash
# Run the app on invented texts and a server in memory (OditBridge/Demo.swift).
# It has its own bundle id and an ad-hoc signature, so it shares nothing with
# an installed OditBridge: not its Messages access, Keychain or preferences.
#
#   tools/run-demo.sh [state] [light|dark]    states are listed in Demo.swift

set -euo pipefail

cd "$(dirname "$0")/.."
[ -d OditBridge.xcodeproj ] && [ OditBridge.xcodeproj -nt project.yml ] || xcodegen generate --quiet

LOG=build/demo.log
mkdir -p build
if ! xcodebuild -project OditBridge.xcodeproj -scheme OditBridge -configuration Debug \
  -derivedDataPath build/demo -destination "platform=macOS,arch=$(uname -m)" \
  PRODUCT_BUNDLE_IDENTIFIER=com.robi.OditBridge.demo \
  CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= build > "$LOG" 2>&1; then
  grep -E "error:|BUILD FAILED" "$LOG" | sort -u
  echo "[fail] The whole log is in $LOG"
  exit 1
fi

# -g keeps whatever is in front in front.
open -g -n build/demo/Build/Products/Debug/OditBridge.app --args -demo "${1:-new}" ${2:+-look "$2"} "${@:3}"
