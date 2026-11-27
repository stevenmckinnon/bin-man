#!/usr/bin/env bash
# Builds the styled installer disk image:
#
#   scripts/make-dmg.sh <path to Bin Man.app> <output.dmg>
#
# A window with the street in the background, the app on the left and an Applications link on
# the right, volume name "Bin Man", the app's icon as the volume icon. Needs dmgbuild
# (pip3 install --user dmgbuild). The layout is packaging/dmg/settings.py; the background is drawn
# by `BinMan --render-dmg-background` (see Sources/BinMan/Dev/DMGBackground.swift).
# Signing and notarizing the image is release.sh's job.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="${1:-}"; OUT="${2:-}"
[[ -d "$APP" && -n "$OUT" ]] || { echo "usage: scripts/make-dmg.sh <Bin Man.app> <output.dmg>" >&2; exit 64; }
python3 -c "import dmgbuild" 2>/dev/null || { echo "dmgbuild is missing. Install it with: pip3 install --user dmgbuild" >&2; exit 1; }
[[ -f packaging/dmg/background.png ]] || { echo "packaging/dmg/background.png is missing (see packaging/dmg/settings.py)" >&2; exit 1; }

rm -f "$OUT"
python3 -m dmgbuild -s packaging/dmg/settings.py -D app="$APP" -D root="$PWD" "Bin Man" "$OUT"
hdiutil verify "$OUT" >/dev/null
