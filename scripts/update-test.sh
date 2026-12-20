#!/usr/bin/env bash
# Proves an update works end to end on this Mac, without publishing anything:
#
#   scripts/update-test.sh [path/to/Bin-Man-<version>.dmg]     (default: the latest release dry run)
#   SHOT=window.png scripts/update-test.sh                       also saves Sparkle's window
#
# 1. Serves a test appcast and the DMG from a server on 127.0.0.1.
# 2. Builds an "old" Bin Man (0.9.9) whose Info.plist points at that server
#    (build-app.sh --update-test-feed), under the bundle id …binman.updatetest so Sparkle's own
#    preferences and caches never touch the real app's, signed with the Developer ID.
# 3. Copies it into a temporary folder (never /Applications) and runs it isolated
#    (--data-dir, --home in a throwaway folder) with --update-test: Sparkle checks, downloads,
#    verifies the EdDSA signature and installs, without any window. It doesn't relaunch: the new
#    version would open the real records, so this script runs the installed copy itself, only as
#    head office's relay pointed at a socket nobody listens on (it opens no records, refuses, and
#    says its version), and checks it's the new version.
# 4. First, the same with a tampered DMG, which must be refused and leave the old app in place.
# 5. A scheduled check (--update-test-scheduled): Sparkle shows no window by itself and leaves
#    the update to the app (the dot and the pill), the pill opens Sparkle's window, and "Remind Me
#    Later" ends the session and clears the notice. Nothing is installed.
#
# Needs the release dry run's notarized DMG, the Developer ID, and Keychain access to the Sparkle
# key (account binman) for sign_update. Cleans up everything it made, and checks the real data
# folder and preferences are byte-for-byte unchanged.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(ls -d build/release/*/ 2>/dev/null | sed 's#build/release/##; s#/##' | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)"
DMG="${1:-build/release/$VERSION/Bin-Man-$VERSION.dmg}"
[[ -f "$DMG" ]] || { echo "update-test: no DMG at $DMG (run scripts/release.sh <version> --dry-run first)" >&2; exit 64; }
DMG="$(cd "$(dirname "$DMG")" && pwd)/$(basename "$DMG")"
ID="${BINMAN_DEVELOPER_ID:-Developer ID Application: S McKinnon (X6J2X5D8W6)}"
SPARKLE_BIN=".build/artifacts/sparkle/Sparkle/bin"
TEST_ID="uk.co.stevenmckinnon.binman.updatetest"
OLD="0.9.9"

REAL="$HOME/Library/Application Support/BinMan"
sums() {
  (cd "$REAL" 2>/dev/null && shasum -a 256 ./*.json 2>/dev/null) || true
  shasum -a 256 "$HOME/Library/Preferences/uk.co.stevenmckinnon.binman.plist" 2>/dev/null || true
}
BEFORE="$(sums)"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/binman-update-test.XXXXXX")"
E2E="$(mktemp -d "$HOME/binman-e2e-XXXXXX")"   # --home must be inside the real home
mkdir -p "$E2E/home" "$WORK/www" "$WORK/Applications"
SERVER=""
cleanup() {
  if [[ -n "$SERVER" ]]; then kill "$SERVER" 2>/dev/null || true; wait "$SERVER" 2>/dev/null || true; fi
  pkill -f "$WORK/Applications/Bin Man.app/Contents/MacOS/BinMan" 2>/dev/null || true
  rm -rf "$WORK" "$E2E"
  defaults delete "$TEST_ID" >/dev/null 2>&1 || true
  rm -rf "$HOME/Library/Preferences/$TEST_ID.plist" "$HOME/Library/Caches/$TEST_ID" \
    "$HOME/Library/HTTPStorages/$TEST_ID" "$HOME/Library/HTTPStorages/$TEST_ID.binarycookies" \
    "$HOME/Library/Saved Application State/$TEST_ID.savedState"
}
trap cleanup EXIT
fail() { echo "update-test: FAILED: $*" >&2; exit 1; }
say() { echo "update-test: $*"; }

# The server, on a free port.
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
python3 -m http.server "$PORT" --bind 127.0.0.1 --directory "$WORK/www" > "$WORK/server.log" 2>&1 &
SERVER=$!
FEED="http://127.0.0.1:$PORT/appcast.xml"

NEW="$(/usr/bin/hdiutil imageinfo "$DMG" >/dev/null 2>&1 && echo ok)"
[[ "$NEW" == ok ]] || fail "$DMG isn't a disk image"
cp "$DMG" "$WORK/www/good.dmg"
cp "$DMG" "$WORK/www/tampered.dmg"
# One byte changed, two thirds of the way in: still a disk image's size, no longer what was signed.
python3 - "$WORK/www/tampered.dmg" <<'PY'
import sys
p = sys.argv[1]
data = bytearray(open(p, "rb").read())
i = len(data) * 2 // 3
data[i] ^= 0xFF
open(p, "wb").write(bytes(data))
PY
SIG="$("$SPARKLE_BIN/sign_update" --account binman -p "$DMG")"
SIZE="$(stat -f %z "$DMG")"
NEWVER="$(basename "$DMG" .dmg | sed 's/^Bin-Man-//')"
appcast() { # <file name>
  cat > "$WORK/www/appcast.xml" <<XML
<?xml version="1.0" standalone="yes"?>
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">
    <channel>
        <title>Bin Man (update test)</title>
        <item>
            <title>$NEWVER</title>
            <sparkle:version>$NEWVER</sparkle:version>
            <sparkle:shortVersionString>$NEWVER</sparkle:shortVersionString>
            <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
            <description sparkle:format="markdown"><![CDATA[$(cat "release-notes/$NEWVER.md" 2>/dev/null || echo "Test")]]></description>
            <enclosure url="http://127.0.0.1:$PORT/$1" length="$SIZE" type="application/octet-stream" sparkle:edSignature="$SIG"/>
        </item>
    </channel>
</rss>
XML
}

say "building the old app ($OLD, $TEST_ID) with the feed $FEED"
BINMAN_VERSION="$OLD" BINMAN_BUILD_NUMBER="$OLD" scripts/build-app.sh --update-test-feed "$FEED" --no-sign > "$WORK/build.log" 2>&1 \
  || { tail -20 "$WORK/build.log"; fail "build"; }
scripts/sign-app.sh "build/Bin Man.app" "$ID"
ditto "build/Bin Man.app" "$WORK/old.app"
rm -rf "build/Bin Man.app"   # not left lying about where a dev build would be expected

run_old() { # <log> : installs a fresh old app and runs its silent update
  rm -rf "$WORK/Applications/Bin Man.app" "$E2E/data"
  ditto "$WORK/old.app" "$WORK/Applications/Bin Man.app"
  local bin="$WORK/Applications/Bin Man.app/Contents/MacOS/BinMan"
  "$bin" --data-dir "$E2E/data" --home "$E2E/home" --no-welcome --update-test -ApplePersistenceIgnoreState YES > "$1" 2>&1 &
  local pid=$!
  for _ in $(seq 1 90); do
    kill -0 "$pid" 2>/dev/null || break
    grep -qE "aborted:|no update:|download failed" "$1" && break
    sleep 1
  done
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  sleep 3   # the installer finishes after the app has gone
}
installed_version() {
  /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$WORK/Applications/Bin Man.app/Contents/Info.plist"
}

say "1) a tampered DMG must be refused"
appcast tampered.dmg
run_old "$WORK/tampered.log"
grep "BinMan update:" "$WORK/tampered.log" | sed 's/^/    /'
grep -q "aborted:" "$WORK/tampered.log" || fail "Sparkle didn't refuse the tampered DMG"
[[ "$(installed_version)" == "$OLD" ]] || fail "the tampered update was installed"
say "   refused; the installed app is still $OLD"

say "2) the real DMG: found, downloaded, verified, installed"
appcast good.dmg
run_old "$WORK/good.log"
grep "BinMan update:" "$WORK/good.log" | sed 's/^/    /'
for want in "found a valid update: $NEWVER" "extracted $NEWVER" "ready to install $NEWVER" "installed; not relaunching"; do
  grep -qF "$want" "$WORK/good.log" || fail "missing from the log: $want"
done
for _ in $(seq 1 20); do [[ "$(installed_version)" == "$NEWVER" ]] && break; sleep 1; done
[[ "$(installed_version)" == "$NEWVER" ]] || fail "the app in $WORK/Applications is still $(installed_version)"
NEWAPP="$WORK/Applications/Bin Man.app"
say "   installed: $(installed_version), bundle id $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$NEWAPP/Contents/Info.plist")"
codesign --verify --deep --strict "$NEWAPP" || fail "the installed app's signature doesn't verify"
spctl -a -vv "$NEWAPP" 2>&1 | sed 's/^/    /'
xcrun stapler validate "$NEWAPP" | tail -1 | sed 's/^/    /'

say "3) the installed $NEWVER runs, and says it's $NEWVER"
# Not a full launch: the installed copy has the real bundle id, and a windowed run (even isolated)
# lets AppKit write its status-item and window bookkeeping into the real app's preferences. So it
# runs as head office's relay, pointed at a socket no Bin Man is listening on: that touches no
# records or preferences, and it refuses, saying which version it is. A released copy takes no
# developer flags either.
rc=0
echo '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}' \
  | "$NEWAPP/Contents/MacOS/BinMan" --mcp "$WORK/BinMan-1-aaaaaaaa/s" AAAAAAAAAAAAAAAAAAAAAA > "$WORK/new.log" 2>&1 || rc=$?
[[ $rc == 69 ]] || { cat "$WORK/new.log"; fail "the new version didn't run as the relay (exit $rc)"; }
grep -qF "BinMan $NEWVER" "$WORK/new.log" || { cat "$WORK/new.log"; fail "the new version didn't say it's $NEWVER"; }
grep -q '"serverInfo"' "$WORK/new.log" && { cat "$WORK/new.log"; fail "the new version answered as a tool server"; }
rc=0; "$NEWAPP/Contents/MacOS/BinMan" --login-item-status > "$WORK/flag.log" 2>&1 || rc=$?
[[ $rc == 64 ]] || fail "the new version accepts developer flags"
say "   the installed binary ran ($(lipo -archs "$NEWAPP/Contents/MacOS/BinMan"))"

say "4) a scheduled check: no window by itself, the pill opens it, Remind Me Later clears the notice"
rm -rf "$WORK/Applications/Bin Man.app" "$E2E/data"
ditto "$WORK/old.app" "$WORK/Applications/Bin Man.app"
"$WORK/Applications/Bin Man.app/Contents/MacOS/BinMan" --data-dir "$E2E/data" --home "$E2E/home" --no-welcome \
  --update-test-scheduled -ApplePersistenceIgnoreState YES > "$WORK/scheduled.log" 2>&1 &
pid=$!
for _ in $(seq 1 90); do
  kill -0 "$pid" 2>/dev/null || break
  grep -qE "update session finished|opened by itself|no update window after clicking|no Remind Me Later|aborted:|no update:" "$WORK/scheduled.log" && break
  sleep 1
done
sleep 1
kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true
grep "BinMan update:" "$WORK/scheduled.log" | sed 's/^/    /'
for want in "update found: $NEWVER" "waiting $NEWVER, saved $NEWVER" "no update window after 4 s" "update window shown:" \
            "pressed Remind Me Later" "update session finished; waiting none, saved none"; do
  grep -qF "$want" "$WORK/scheduled.log" || fail "missing from the log: $want"
done
say "   quiet until asked, shown when asked, cleared when put off"

if [[ -n "${SHOT:-}" ]]; then
  say "5) Sparkle's own window, as a person would see it (screenshot: $SHOT)"
  rm -rf "$WORK/Applications/Bin Man.app" "$E2E/data"
  ditto "$WORK/old.app" "$WORK/Applications/Bin Man.app"
  "$WORK/Applications/Bin Man.app/Contents/MacOS/BinMan" --data-dir "$E2E/data" --home "$E2E/home" --no-welcome \
    --update-test-window -ApplePersistenceIgnoreState YES > "$WORK/window.log" 2>&1 &
  pid=$!
  window=""
  for _ in $(seq 1 30); do
    sleep 1
    window="$(swift -e 'import CoreGraphics; let pid = Int(CommandLine.arguments[1])!; let l = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]; for w in l where (w["kCGWindowOwnerPID"] as? Int) == pid && ((w["kCGWindowName"] as? String) ?? "").contains("Update") { print(w["kCGWindowNumber"]!); break }' "$pid" 2>/dev/null || true)"
    [[ -n "$window" ]] && break
  done
  if [[ -n "$window" ]]; then
    sleep 3   # the release notes load
    screencapture -x -o -l "$window" "$SHOT" && say "   saved $SHOT"
  else
    say "   no update window appeared"
  fi
  kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true
fi

AFTER="$(sums)"
[[ "$BEFORE" == "$AFTER" ]] || fail "THE REAL DATA FOLDER OR PREFERENCES CHANGED"
say "real data folder and preferences untouched"
say "PASSED"
