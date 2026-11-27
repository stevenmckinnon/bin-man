#!/usr/bin/env bash
# Signs "Bin Man.app" inside out, every piece with the hardened runtime:
#   Sparkle's XPC services, Autoupdate, Updater.app, Sparkle.framework, libBinManUpdates.dylib,
#   then the app with scripts/BinMan.entitlements.
#
#   scripts/sign-app.sh <app> <identity | -> [--timestamp]
#
# <identity> is a codesigning identity's name or SHA-1, or - for ad hoc. --timestamp asks Apple for
# a secure timestamp (needed for notarization; release.sh passes it with the Developer ID).
set -euo pipefail
cd "$(dirname "$0")/.."

APP="${1:?usage: scripts/sign-app.sh <app> <identity|-> [--timestamp]}"
ID="${2:?usage: scripts/sign-app.sh <app> <identity|-> [--timestamp]}"
TS="--timestamp=none"
[[ "${3:-}" == "--timestamp" ]] && TS="--timestamp"
[[ -d "$APP/Contents/MacOS" ]] || { echo "sign-app: not an app: $APP" >&2; exit 64; }

sign() {
  local out
  out="$(codesign --force --options runtime "$TS" --sign "$ID" "$@" 2>&1)" || { echo "$out" >&2; return 1; }
}

FW="$APP/Contents/Frameworks"
if [[ -d "$FW/Sparkle.framework" ]]; then
  SPARKLE="$FW/Sparkle.framework/Versions/B"
  # The Downloader keeps its own entitlements (network client); the rest have none.
  for xpc in "$SPARKLE"/XPCServices/*.xpc; do
    [[ -e "$xpc" ]] && sign --preserve-metadata=entitlements "$xpc"
  done
  sign "$SPARKLE/Autoupdate"
  sign "$SPARKLE/Updater.app"
  sign "$FW/Sparkle.framework"
fi
[[ -f "$FW/libBinManUpdates.dylib" ]] && sign "$FW/libBinManUpdates.dylib"
sign --entitlements scripts/BinMan.entitlements "$APP"
codesign --verify --deep --strict "$APP"
