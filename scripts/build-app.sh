#!/usr/bin/env bash
# Builds the app into ./build: "build/Bin Man Dev.app" for a plain run (the development build),
# "build/Bin Man.app" for --release and --update-test-feed.
#
#   scripts/build-app.sh [--open] [--no-sign] [--release] [--universal] [--update-test-feed URL]
#
# Version: the VERSION file (or BINMAN_VERSION) as CFBundleShortVersionString. Build number: the
# commit count, or BINMAN_BUILD_NUMBER.
#
# A plain run is the development build, "Bin Man Dev" under the bundle id
# uk.co.stevenmckinnon.binman.dev: native architecture, no update feed (so Sparkle never loads and
# it never offers to replace itself), signed for this Mac with an Apple Development identity if
# there is one, otherwise ad hoc, always with the hardened runtime. Its own bundle id keeps its
# macOS permissions apart from the released app's: macOS ties a permission to the bundle id and
# the signature, so a local build under the released id (signed differently) made macOS ask
# again for Desktop, Documents, Downloads and so on every time you switched between the two. It
# has its own preferences (copied from the released app's on its first launch), login item and
# notification settings, but shares the released app's records in Application Support, so only
# one of the two runs at a time. Its file is "Bin Man Dev.app" and its icon carries hazard stripes
# and a DEV sign (`--render-icon … --dev`), so Launchpad and Spotlight never show two identical
# Bin Mans. --release and --update-test-feed keep their own ids, names, file name and icon.
#
# A plain run also removes a "build/Bin Man.app" left by a development build from before the
# rename, but only when that bundle's CFBundleIdentifier is exactly the development id: a release
# or update-test build there (another script's) is never touched.
#
#   --release            what scripts/release.sh builds: universal (arm64 + x86_64), with the update
#                        feed and public key in Info.plist (when Resources/sparkle-public-key.txt
#                        exists), and no developer flags (--mcp, head office's relay, isn't one). Signing is
#                        release.sh's job, so combine with --no-sign.
#   --universal          arm64 + x86_64 without the rest of --release.
#   --update-test-feed URL
#                        only for scripts/update-test.sh: feed and key as a release, plus URL (a
#                        server on this Mac) as the feed, under the bundle id
#                        uk.co.stevenmckinnon.binman.updatetest. Such a build only checks for
#                        updates while isolated, and release.sh refuses it.
#   --no-sign            leave it unsigned (release.sh and update-test.sh sign it themselves).
#
# It never signs with a Developer ID (scripts/sign-app.sh does, for release.sh).
set -euo pipefail
cd "$(dirname "$0")/.."

OPEN=0
SIGN=1
RELEASE=0
UNIVERSAL=0
TEST_FEED=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --open) OPEN=1 ;;
    --no-sign) SIGN=0 ;;
    --release) RELEASE=1; UNIVERSAL=1 ;;
    --universal) UNIVERSAL=1 ;;
    --update-test-feed) TEST_FEED="${2:?--update-test-feed needs a URL}"; shift ;;
    *) echo "unknown option: $1" >&2; exit 64 ;;
  esac
  shift
done
if [[ $RELEASE == 1 && -n "$TEST_FEED" ]]; then
  echo "--release and --update-test-feed don't mix" >&2; exit 64
fi
case "$TEST_FEED" in
  ""|http://127.0.0.1:*|http://localhost:*) ;;
  *) echo "--update-test-feed must be a server on this Mac (http://127.0.0.1:PORT/…)" >&2; exit 64 ;;
esac

VERSION="${BINMAN_VERSION:-$(tr -d '[:space:]' < VERSION)}"
BUILD="${BINMAN_BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
YEAR="$(date +%Y)"
BUNDLE_ID="uk.co.stevenmckinnon.binman"
APP_NAME="Bin Man"
DEV=0
if [[ -n "$TEST_FEED" ]]; then
  BUNDLE_ID="$BUNDLE_ID.updatetest"
elif [[ $RELEASE == 0 ]]; then
  # The development build (Sources/BinManCore/BundleIdentity.swift).
  BUNDLE_ID="$BUNDLE_ID.dev"
  APP_NAME="Bin Man Dev"
  DEV=1
fi
FEED_URL="https://raw.githubusercontent.com/stevenmckinnon/bin-man/main/appcast.xml"
PUBLIC_KEY_FILE="Resources/sparkle-public-key.txt"

ARCHS=()
[[ $UNIVERSAL == 1 ]] && ARCHS=(--arch arm64 --arch x86_64)
# A released copy takes no developer flags (Sources/BinManCore/ReleaseFlags.swift).
[[ $RELEASE == 1 ]] && ARCHS+=(-Xswiftc -DBINMAN_RELEASED)
# Builds the app and BinManUpdates (Sparkle's wrapper), which the app loads only when updates apply.
swift build -c release ${ARCHS[@]+"${ARCHS[@]}"} 2>&1 | grep -v "x86_64 architecture is deprecated" || true
BINDIR="$(swift build -c release ${ARCHS[@]+"${ARCHS[@]}"} --show-bin-path)"
BIN="$BINDIR/BinMan"
[[ -x "$BIN" && -f "$BINDIR/libBinManUpdates.dylib" && -d "$BINDIR/Sparkle.framework" ]] \
  || { echo "build failed: missing BinMan, libBinManUpdates.dylib or Sparkle.framework in $BINDIR" >&2; exit 1; }

# What draws the icon: this build, or for a release (which won't) a development one.
DRAW="$BIN"
if [[ $RELEASE == 1 ]]; then
  swift build >/dev/null
  DRAW="$(swift build --show-bin-path)/BinMan"
fi

APP="build/$APP_NAME.app"   # "Bin Man Dev.app" for the development build, "Bin Man.app" otherwise
if [[ $DEV == 1 ]]; then
  # A development build from before it had its own file name. Only ever the development id: a
  # release or update-test build at that path belongs to release.sh or update-test.sh.
  OLD="build/Bin Man.app"
  if [[ -d "$OLD" ]]; then
    old_id="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$OLD/Contents/Info.plist" 2>/dev/null || true)"
    if [[ "$old_id" == "$BUNDLE_ID" ]]; then
      rm -rf "$OLD"
      echo "Removed an earlier development build at $OLD (it's $APP now)"
    else
      echo "note: left $OLD alone (${old_id:-no readable bundle id}, not a development build)" >&2
    fi
  fi
fi
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN" "$APP/Contents/MacOS/BinMan"
# Sparkle and its wrapper. The wrapper finds Sparkle through its own @loader_path rpath (both sit in
# Frameworks); the app finds the wrapper by path, so the binary itself never links Sparkle.
cp -R "$BINDIR/Sparkle.framework" "$APP/Contents/Frameworks/"
cp "$BINDIR/libBinManUpdates.dylib" "$APP/Contents/Frameworks/"
otool -l "$APP/Contents/Frameworks/libBinManUpdates.dylib" | grep "path @loader_path " >/dev/null \
  || install_name_tool -add_rpath @loader_path "$APP/Contents/Frameworks/libBinManUpdates.dylib"
# Drop rpaths that point into the build machine (they'd name its folders and mean nothing elsewhere).
for image in "$APP/Contents/MacOS/BinMan" "$APP/Contents/Frameworks/libBinManUpdates.dylib"; do
  otool -l "$image" | awk '/LC_RPATH/{getline; getline; print $2}' | while read -r rpath; do
    case "$rpath" in /Users/*|/private/*|/tmp/*|*/.build/*) install_name_tool -delete_rpath "$rpath" "$image" ;; esac
  done
done
# The guide and privacy notes, for Help › Bin Man Help.
cp README.md PRIVACY.md "$APP/Contents/Resources/"
# What's New: this version's release notes, when there are some (a release always has them).
if [ -f "release-notes/$VERSION.md" ]; then
  cp "release-notes/$VERSION.md" "$APP/Contents/Resources/WhatsNew.md"
fi

# Render the crab into an .icns. The development build's has hazard stripes and a DEV sign (--dev).
ICONSET="build/AppIcon.iconset"
rm -rf "$ICONSET"; mkdir -p "$ICONSET"
ICON_FLAGS=()
[[ $DEV == 1 ]] && ICON_FLAGS=(--dev)
"$DRAW" --render-icon build/icon-1024.png ${ICON_FLAGS[@]+"${ICON_FLAGS[@]}"}
# The 16 and 32 pt slots get a tighter drawing, so he still reads at Finder-list size.
"$DRAW" --render-icon build/icon-small.png --small ${ICON_FLAGS[@]+"${ICON_FLAGS[@]}"}
for size in 16 32 128 256 512; do
  src=build/icon-1024.png
  [[ $size -le 32 ]] && src=build/icon-small.png
  sips -z $size $size "$src" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z $((size*2)) $((size*2)) "$src" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET" build/icon-1024.png build/icon-small.png

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>${APP_NAME}</string>
  <key>CFBundleDisplayName</key><string>${APP_NAME}</string>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
  <key>CFBundleExecutable</key><string>BinMan</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD}</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHumanReadableCopyright</key><string>© ${YEAR} ${BINMAN_COPYRIGHT_HOLDER:-Steve McKinnon}</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSSupportsAutomaticTermination</key><false/>
  <key>NSSupportsSuddenTermination</key><false/>
  <!-- Shown by macOS the first time each folder is looked in. In his voice, and exactly true. -->
  <key>NSDownloadsFolderUsageDescription</key>
  <string>Bin Man looks in Downloads for old installers and forgotten files, and adds up what's in it when you ask what's eating your disk. He only reads names, sizes and dates, and nothing moves until you say so.</string>
  <key>NSDocumentsFolderUsageDescription</key>
  <string>Bin Man looks in Documents for very big files you haven't touched in a long while, and adds up what's in it when you ask what's eating your disk. He only reads names, sizes and dates, and nothing moves until you say so.</string>
  <key>NSDesktopFolderUsageDescription</key>
  <string>Bin Man looks on the Desktop for very big files you haven't touched in a long while and for things you drag onto him, and adds up what's on it when you ask what's eating your disk. He only reads names, sizes and dates, and nothing moves until you say so.</string>
  <key>NSRemovableVolumesUsageDescription</key>
  <string>Something you dragged onto Bin Man is on an external drive. He only reads its name and size, and nothing moves until you say so.</string>
  <key>NSNetworkVolumesUsageDescription</key>
  <string>Something you dragged onto Bin Man is on a network drive. He only reads its name and size, and nothing moves until you say so.</string>
</dict>
</plist>
PLIST
# Updates: the feed and the public half of the Sparkle signing key, for release builds (and the
# update test) only, and only when the key file exists, so a checkout without it still builds.
# Checks once a day by default (Settings › General turns that off); no system profile is sent.
PLIST="$APP/Contents/Info.plist"
if [[ ($RELEASE == 1 || -n "$TEST_FEED") && -s "$PUBLIC_KEY_FILE" ]]; then
  plutil -insert SUFeedURL -string "$FEED_URL" "$PLIST"
  plutil -insert SUPublicEDKey -string "$(tr -d '[:space:]' < "$PUBLIC_KEY_FILE")" "$PLIST"
  plutil -insert SUEnableAutomaticChecks -bool YES "$PLIST"
  plutil -insert SUScheduledCheckInterval -integer 86400 "$PLIST"
  plutil -insert SUEnableSystemProfiling -bool NO "$PLIST"
  plutil -insert SUVerifyUpdateBeforeExtraction -bool YES "$PLIST"
  [[ -n "$TEST_FEED" ]] && plutil -insert BinManUpdateTestFeed -string "$TEST_FEED" "$PLIST"
elif [[ $RELEASE == 1 ]]; then
  echo "warning: no $PUBLIC_KEY_FILE, so this build can't update itself" >&2
fi
plutil -lint "$PLIST" >/dev/null

if [[ $SIGN == 0 ]]; then
  echo "Built $APP: $APP_NAME, $BUNDLE_ID (version $VERSION, build $BUILD), unsigned"
  [[ $OPEN == 1 ]] && open "$APP"
  exit 0
fi

# Sign for local use. A stable identity means macOS remembers folder permissions between builds;
# an ad-hoc signature changes every build, so it asks again each time. (Either way they're the
# development build's own, never the released app's: see the bundle id above.)
IDENTITY="${BINMAN_SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
  IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
    | grep '"Apple Development' | head -1 | sed -E 's/^ *[0-9]+\) ([0-9A-F]{40}) .*/\1/' || true)"
fi
if [[ -n "$IDENTITY" ]] && security find-identity -v -p codesigning 2>/dev/null | grep -F "$IDENTITY" | grep -q "Developer ID"; then
  echo "Refusing to sign with a Developer ID identity here (use scripts/release.sh); using ad hoc instead." >&2
  IDENTITY=""
fi
if [[ -n "$IDENTITY" ]]; then
  NAME="$(security find-identity -v -p codesigning 2>/dev/null | grep -F "$IDENTITY" | head -1 | sed -E 's/^[^"]*"(.*)"$/\1/')"
  scripts/sign-app.sh "$APP" "$IDENTITY"
  echo "Signed with: ${NAME:-$IDENTITY} (hardened runtime)"
else
  scripts/sign-app.sh "$APP" -
  echo "Signed ad hoc, hardened runtime (no Apple Development identity found; set BINMAN_SIGN_IDENTITY to choose one)"
fi
echo "Built $APP: $APP_NAME, $BUNDLE_ID (version $VERSION, build $BUILD)"
[[ $OPEN == 1 ]] && open "$APP"
exit 0
