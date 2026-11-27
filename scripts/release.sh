#!/usr/bin/env bash
# Releases Bin Man: one command from a clean main branch to a published, self-updating version.
#
#   scripts/release.sh <version>             the real thing (see the steps below)
#   scripts/release.sh <version> --dry-run   everything up to, but not including, any git or GitHub
#                                            write: the real Developer ID signature, notarization and
#                                            stapling of the app and the DMG, the Sparkle signature,
#                                            and the appcast, changelog and cask changes, staged in
#                                            build/release/<version>/ and shown as a diff. The tree
#                                            is left exactly as it was.
#   --no-sign                                with --dry-run: no Developer ID, no notarization, and a
#                                            throwaway Sparkle key (CI, or a Mac without the keys).
#                                            A dry run on a Mac without the Developer ID does this.
#   --rebuild                                ignore artifacts a previous run of this version left.
#
# Steps, in order. Nothing in the working tree changes until everything that can fail at Apple has
# passed, so a failed notarization leaves no half-bumped tree, and a rerun picks up where it stopped
# (finished artifacts in build/release/<version>/ are reused; each git and GitHub step checks
# whether it has already been done).
#   1. Checks: tools, version newer than the last in appcast.xml, release-notes/<version>.md,
#      a clean tree on main in step with origin, no tag yet, the identity, the notary profile, the
#      Sparkle key (Keychain account "binman") matching Resources/sparkle-public-key.txt, gh signed in.
#   2. swift test.
#   3. Release build (universal, with the update feed), signed inside out with the Developer ID and
#      the hardened runtime (scripts/sign-app.sh), notarized and stapled.
#   4. The DMG (scripts/make-dmg.sh), signed, notarized and stapled. spctl and stapler validate both.
#   5. The DMG signed for Sparkle (sign_update, the only tool that touches the private key) and its
#      appcast entry, with the release notes embedded as Markdown.
#   6. VERSION, appcast.xml, CHANGELOG.md and packaging/homebrew/bin-man.rb updated; one commit,
#      "Release <version>"; tag v<version>.
#   7. Push the tag; create the GitHub release with Bin-Man-<version>.dmg (what the appcast points
#      at) and a copy named Bin-Man.dmg (the site's .../releases/latest/download/Bin-Man.dmg); then
#      push main, which puts the new appcast live (it's read from main), only once the DMG exists.
#
# One-time setup (all done for this Mac):
#   - "Developer ID Application" certificate in the login keychain (BINMAN_DEVELOPER_ID overrides).
#   - notarytool profile: xcrun notarytool store-credentials binman --apple-id … --team-id X6J2X5D8W6
#     (BINMAN_NOTARY_PROFILE overrides).
#   - Sparkle key: .build/artifacts/sparkle/Sparkle/bin/generate_keys --account binman. Back it up
#     with `generate_keys --account binman -x <file>` somewhere safe and offline: without it,
#     installed copies can never be updated again.
#   - dmgbuild: pip3 install --user dmgbuild. gh: brew install gh; gh auth login.
set -euo pipefail
cd "$(dirname "$0")/.."

REPO="stevenmckinnon/bin-man"
BRANCH="main"
BUNDLE_ID="uk.co.stevenmckinnon.binman"
FEED_URL="https://raw.githubusercontent.com/$REPO/main/appcast.xml"
SPARKLE_ACCOUNT="binman"
ID="${BINMAN_DEVELOPER_ID:-Developer ID Application: S McKinnon (X6J2X5D8W6)}"
PROFILE="${BINMAN_NOTARY_PROFILE:-binman}"

VERSION=""
DRY=0
NOSIGN=0
REBUILD=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY=1 ;;
    --no-sign) NOSIGN=1 ;;
    --rebuild) REBUILD=1 ;;
    -*) echo "unknown option: $arg" >&2; exit 64 ;;
    *) [[ -z "$VERSION" ]] && VERSION="$arg" || { echo "one version only" >&2; exit 64; } ;;
  esac
done
[[ -n "$VERSION" ]] || { echo "usage: scripts/release.sh <version> [--dry-run [--no-sign]] [--rebuild]" >&2; exit 64; }
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "release: the version should look like 1.2.3 (got '$VERSION')" >&2; exit 64; }
if [[ $NOSIGN == 1 && $DRY == 0 ]]; then echo "release: --no-sign only goes with --dry-run" >&2; exit 64; fi

step() { echo; echo "==> $*"; }
note() { echo "    $*"; }
fail() { echo "release: $*" >&2; exit 1; }
problems=0
problem() { echo "release: $*" >&2; problems=$((problems + 1)); }

WORK="build/release/$VERSION"
APP="$WORK/Bin Man.app"
DMG="$WORK/Bin-Man-$VERSION.dmg"
STAGED="$WORK/staged"            # the tree changes, before they're applied
NOTES="release-notes/$VERSION.md"
TAG="v$VERSION"
SPARKLE_BIN=".build/artifacts/sparkle/Sparkle/bin"
DATE="$(date -u +%Y-%m-%d)"

# ---------------------------------------------------------------------------------------------
step "Checking (Bin Man $VERSION$([[ $DRY == 1 ]] && echo ", dry run")$([[ $NOSIGN == 1 ]] && echo ", unsigned"))"

for t in swift git codesign xcrun hdiutil plutil shasum security spctl ditto python3; do
  command -v "$t" >/dev/null 2>&1 || problem "missing tool: $t"
done
python3 -c "import dmgbuild" 2>/dev/null || problem "dmgbuild is missing: pip3 install --user dmgbuild"
if [[ $DRY == 0 ]]; then
  command -v gh >/dev/null 2>&1 || problem "missing tool: gh (brew install gh)"
fi

# The identity: a dry run without it goes unsigned rather than failing.
if [[ $NOSIGN == 0 ]] && ! security find-identity -v -p codesigning 2>/dev/null | grep -F "$ID" >/dev/null; then
  if [[ $DRY == 1 ]]; then
    note "no '$ID' in the keychain: this dry run goes unsigned (--no-sign)"
    NOSIGN=1
  else
    problem "signing identity not found in the keychain: $ID"
  fi
fi
if [[ $NOSIGN == 0 ]]; then
  xcrun --find notarytool >/dev/null 2>&1 || problem "notarytool not found (Xcode 13 or later)"
  xcrun --find stapler >/dev/null 2>&1 || problem "stapler not found"
  # Reads the profile from the keychain and asks Apple for recent history: proves the credentials.
  xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1 \
    || problem "notary profile '$PROFILE' doesn't work (xcrun notarytool store-credentials $PROFILE …)"
fi

[[ -s "$NOTES" ]] || problem "write the release notes first: $NOTES (Markdown; shown in the update window and on the GitHub release)"
[[ -s Resources/sparkle-public-key.txt ]] || problem "Resources/sparkle-public-key.txt is missing: this build couldn't update itself"
[[ -f appcast.xml ]] || problem "appcast.xml is missing"

# Newer than everything already in the feed (and not already in it).
if [[ -f appcast.xml ]]; then
  newest="$(python3 - "$VERSION" <<'PY'
import re, sys
xml = open("appcast.xml").read()
versions = re.findall(r"<sparkle:shortVersionString>([^<]+)</sparkle:shortVersionString>", xml)
key = lambda v: tuple(int(p) for p in v.split("."))
want = sys.argv[1]
older = all(key(v) < key(want) for v in versions)
print("ok" if older else max(versions, key=key))
PY
)"
  if [[ "$newest" != "ok" ]]; then
    # Rerunning a release whose appcast commit is already made is fine (resume); anything else isn't.
    if [[ "$(git log -1 --format=%s 2>/dev/null)" == "Release $VERSION" ]]; then
      note "appcast.xml already has $VERSION (resuming after the release commit)"
    else
      problem "appcast.xml already has $newest, which isn't older than $VERSION"
    fi
  fi
fi

# The tree and the branch. A dry run only warns.
SPARKLE_BLOCKED=0
RESUMING=0
[[ "$(git log -1 --format=%s 2>/dev/null)" == "Release $VERSION" ]] && RESUMING=1
dirty="$(git status --porcelain --untracked-files=normal 2>/dev/null | grep -v '^?? build/' || true)"
branch="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "?")"
tree_problem() { if [[ $DRY == 1 ]]; then note "(a real run would stop here) $*"; else problem "$*"; fi; }
[[ -z "$dirty" ]] || tree_problem "the working tree has uncommitted changes:
$dirty"
[[ "$branch" == "$BRANCH" ]] || tree_problem "on branch '$branch', not '$BRANCH'"
if [[ $DRY == 0 ]]; then
  if git remote get-url origin >/dev/null 2>&1; then
    git fetch --quiet origin "$BRANCH" --tags || problem "couldn't fetch origin"
    if git rev-parse --verify --quiet "origin/$BRANCH" >/dev/null; then
      [[ -z "$(git rev-list "HEAD..origin/$BRANCH")" ]] || problem "origin/$BRANCH has commits this branch doesn't; pull first"
    fi
  else
    problem "no 'origin' remote (git remote add origin git@github.com:$REPO.git)"
  fi
  if git rev-parse --verify --quiet "refs/tags/$TAG" >/dev/null && [[ $RESUMING == 0 ]]; then
    problem "tag $TAG already exists"
  fi
  gh auth status >/dev/null 2>&1 || problem "gh isn't signed in (gh auth login)"
  gh repo view "$REPO" >/dev/null 2>&1 || problem "gh can't see $REPO (create it first)"
fi

if [[ $problems -gt 0 ]]; then fail "$problems problem(s); nothing was changed"; fi

# Sparkle's tools come with the package; the key is checked after the build has fetched them.
mkdir -p "$WORK"
[[ $REBUILD == 1 ]] && rm -rf "$WORK" && mkdir -p "$WORK"

step "Running the tests"
if swift test > "$WORK/tests.log" 2>&1; then
  grep -E "Test run with" "$WORK/tests.log" | tail -1 | sed 's/^/    /'
else
  tail -40 "$WORK/tests.log" >&2
  fail "tests failed (log: $WORK/tests.log); nothing was changed"
fi

[[ -x "$SPARKLE_BIN/sign_update" && -x "$SPARKLE_BIN/generate_appcast" && -x "$SPARKLE_BIN/generate_keys" ]] \
  || fail "Sparkle's tools aren't in $SPARKLE_BIN (swift package resolve)"
if [[ $NOSIGN == 0 ]]; then
  # Reads the public half from the Keychain; the private key never leaves it.
  KEYCHAIN_KEY="$("$SPARKLE_BIN/generate_keys" --account "$SPARKLE_ACCOUNT" -p 2>/dev/null || true)"
  [[ "$KEYCHAIN_KEY" == "$(tr -d '[:space:]' < Resources/sparkle-public-key.txt)" ]] \
    || fail "the Sparkle key in the Keychain (account '$SPARKLE_ACCOUNT') doesn't match Resources/sparkle-public-key.txt"
  note "Sparkle key (account '$SPARKLE_ACCOUNT') matches Resources/sparkle-public-key.txt"
  # Signing needs sign_update to read the private key. The first time, macOS asks (a SecurityAgent
  # window: "sign_update wants to use your confidential information stored in 'Private key for
  # signing Sparkle updates'"): type the login password and click Always Allow. Probed now, with a
  # time limit, so a waiting dialog can't hang the run after a notarization round trip.
  probe="$(mktemp)"; echo "probe" > "$probe"
  "$SPARKLE_BIN/sign_update" --account "$SPARKLE_ACCOUNT" -p "$probe" > "$probe.sig" 2>/dev/null &
  probe_pid=$!
  for _ in $(seq 1 90); do kill -0 "$probe_pid" 2>/dev/null || break; sleep 1; done
  if kill -0 "$probe_pid" 2>/dev/null; then
    kill "$probe_pid" 2>/dev/null || true
    SPARKLE_BLOCKED=1
    msg="macOS is waiting for permission for sign_update to use the Keychain item 'Private key for signing Sparkle updates' (account '$SPARKLE_ACCOUNT'). Run the release again at the Mac, and when the dialog appears type the login password and click Always Allow."
    if [[ $DRY == 1 ]]; then note "(a real run would stop here) $msg"; else rm -f "$probe" "$probe.sig"; fail "$msg"; fi
  elif ! wait "$probe_pid" || [[ ! -s "$probe.sig" ]]; then
    rm -f "$probe" "$probe.sig"; fail "sign_update couldn't sign with the '$SPARKLE_ACCOUNT' key (was access denied?)"
  else
    note "sign_update can use the key"
  fi
  rm -f "$probe" "$probe.sig"
fi

# What the release is built from: the working tree's content (tracked and untracked, not ignored,
# without site/),
# as a git tree id, so a rerun can tell whether an earlier run's DMG is still the right one. A
# throwaway index; the real one and the stash are never touched.
fingerprint() {
  local index; index="$(mktemp)"
  GIT_INDEX_FILE="$index" git read-tree HEAD
  GIT_INDEX_FILE="$index" git add -A . ':!site'   # the website isn't part of the app
  echo "$VERSION $(GIT_INDEX_FILE="$index" git write-tree)"
  rm -f "$index"
}
FINGERPRINT="$(fingerprint)"

# Whether a finished DMG from an earlier run of this version can be reused.
dmg_is_done() {
  [[ -f "$DMG" && -f "$WORK/dmg.done" && -f "$WORK/source" ]] || return 1
  [[ "$(shasum -a 256 "$DMG" | awk '{print $1}')" == "$(cat "$WORK/dmg.done")" ]] || return 1
  [[ "$(cat "$WORK/source")" == "$FINGERPRINT" ]] || return 1
  if [[ $NOSIGN == 0 ]]; then
    grep -q "^signed$" "$WORK/mode" 2>/dev/null || return 1
    xcrun stapler validate "$DMG" >/dev/null 2>&1 || return 1
  fi
  return 0
}

notarize() { # <file> <label>
  local out id status
  out="$(xcrun notarytool submit "$1" --keychain-profile "$PROFILE" --wait --output-format json 2>&1)" || true
  id="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1]).get("id",""))' "$out" 2>/dev/null || true)"
  status="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1]).get("status",""))' "$out" 2>/dev/null || true)"
  note "$2: notarization ${status:-failed} (submission ${id:-none})"
  if [[ "$status" != "Accepted" ]]; then
    echo "$out" >&2
    [[ -n "$id" ]] && xcrun notarytool log "$id" --keychain-profile "$PROFILE" >&2 || true
    fail "$2 wasn't accepted by the notary service; nothing in the tree has changed"
  fi
  echo "$id" > "$WORK/$2.notarization"
}

if dmg_is_done; then
  step "Reusing the finished DMG from an earlier run ($DMG)"
else
  rm -rf "$APP" "$DMG" "$WORK/dmg.done"
  step "Building the release app"
  # The build number is the version itself: Sparkle compares it, and it has to keep rising
  # whatever happens to the git history (a commit count would restart after a squash).
  BINMAN_VERSION="$VERSION" BINMAN_BUILD_NUMBER="$VERSION" scripts/build-app.sh --release --no-sign
  ditto "build/Bin Man.app" "$APP"
  PLIST="$APP/Contents/Info.plist"
  pb() { /usr/libexec/PlistBuddy -c "Print :$1" "$PLIST" 2>/dev/null; }
  [[ "$(pb CFBundleShortVersionString)" == "$VERSION" ]] || fail "Info.plist version isn't $VERSION"
  [[ "$(pb CFBundleIdentifier)" == "$BUNDLE_ID" ]] || fail "unexpected bundle id: $(pb CFBundleIdentifier)"
  [[ "$(pb SUFeedURL)" == "$FEED_URL" ]] || fail "unexpected feed: $(pb SUFeedURL)"
  [[ "$(pb SUPublicEDKey)" == "$(tr -d '[:space:]' < Resources/sparkle-public-key.txt)" ]] || fail "SUPublicEDKey doesn't match the key file"
  ! pb BinManUpdateTestFeed >/dev/null || fail "this is an update-test build (BinManUpdateTestFeed); never release it"
  for image in "$APP/Contents/MacOS/BinMan" "$APP/Contents/Frameworks/libBinManUpdates.dylib"; do
    archs="$(lipo -archs "$image")"
    [[ "$archs" == *arm64* && "$archs" == *x86_64* ]] || fail "$(basename "$image") isn't universal ($archs)"
  done
  [[ "$(otool -L "$APP/Contents/MacOS/BinMan")" != *Sparkle* ]] || fail "the app binary links Sparkle (it must only load it at run time)"
  if strings -a "$APP/Contents/MacOS/BinMan" "$APP/Contents/Frameworks/libBinManUpdates.dylib" | grep -F -e "$HOME/" -e "$PWD" >/dev/null; then
    fail "the binaries contain paths from this Mac ($HOME)"
  fi

  if [[ $NOSIGN == 1 ]]; then
    step "Signing ad hoc (unsigned dry run)"
    scripts/sign-app.sh "$APP" -
    echo unsigned > "$WORK/mode"
  else
    step "Signing with $ID"
    scripts/sign-app.sh "$APP" "$ID" --timestamp
    echo signed > "$WORK/mode"
  fi
  # Every piece of code carries the hardened runtime.
  while IFS= read -r -d '' code; do
    [[ "$(codesign -dv "$code" 2>&1)" == *"flags="*"runtime"* ]] || fail "no hardened runtime on $code"
  done < <(find "$APP" \( -name "*.xpc" -o -name "*.app" -o -name "*.framework" -o -name "*.dylib" -o -name Autoupdate -type f \
             -o -path "*/MacOS/*" -type f -perm -u+x \) -print0)
  codesign --verify --deep --strict --verbose=2 "$APP" 2>&1 | sed 's/^/    /'

  if [[ $NOSIGN == 0 ]]; then
    step "Notarizing the app"
    ditto -c -k --keepParent "$APP" "$WORK/Bin-Man-$VERSION-app.zip"
    notarize "$WORK/Bin-Man-$VERSION-app.zip" app
    rm -f "$WORK/Bin-Man-$VERSION-app.zip"
    xcrun stapler staple "$APP" | tail -1 | sed 's/^/    /'
    xcrun stapler validate "$APP" | tail -1 | sed 's/^/    /'
    spctl -a -vv "$APP" 2>&1 | sed 's/^/    /'
  fi

  step "Making the DMG"
  scripts/make-dmg.sh "$APP" "$DMG" 2>&1 | grep -v "deprecated" | sed 's/^/    /' || true
  [[ -f "$DMG" ]] || fail "make-dmg didn't produce $DMG"
  if [[ $NOSIGN == 0 ]]; then
    codesign --force --timestamp --sign "$ID" "$DMG"
    step "Notarizing the DMG"
    notarize "$DMG" dmg
    xcrun stapler staple "$DMG" | tail -1 | sed 's/^/    /'
    xcrun stapler validate "$DMG" | tail -1 | sed 's/^/    /'
    spctl -a -t open --context context:primary-signature -v "$DMG" 2>&1 | sed 's/^/    /'
  fi
  shasum -a 256 "$DMG" | awk '{print $1}' > "$WORK/dmg.done"
  echo "$FINGERPRINT" > "$WORK/source"
fi
SHA="$(cat "$WORK/dmg.done")"
SIZE="$(stat -f %z "$DMG")"
note "$DMG"
note "SHA-256 $SHA, $SIZE bytes"

# ---------------------------------------------------------------------------------------------
step "Signing the DMG for Sparkle and writing the appcast entry"
rm -rf "$STAGED"; mkdir -p "$STAGED/packaging/homebrew"
EDSIG=""
if [[ $NOSIGN == 1 ]]; then
  # A throwaway key, so the signing step still runs; the result is only ever staged.
  openssl rand -base64 32 > "$WORK/throwaway-ed25519.key"
  EDSIG="$("$SPARKLE_BIN/sign_update" -f "$WORK/throwaway-ed25519.key" -p "$DMG")"
  rm -f "$WORK/throwaway-ed25519.key"
  note "signed with a throwaway key (unsigned dry run: this entry would never verify)"
elif [[ $SPARKLE_BLOCKED == 1 ]]; then
  note "not signed for Sparkle: the Keychain is waiting for permission (see above); the staged entry has no signature"
else
  EDSIG="$("$SPARKLE_BIN/sign_update" --account "$SPARKLE_ACCOUNT" -p "$DMG")"
  "$SPARKLE_BIN/sign_update" --account "$SPARKLE_ACCOUNT" --verify "$DMG" "$EDSIG" >/dev/null \
    || fail "the EdDSA signature doesn't verify against the DMG"
  note "EdDSA-signed with the '$SPARKLE_ACCOUNT' key and verified"
fi
# The entry, newest first, with the release notes embedded as Markdown (Sparkle shows them in the
# update window). Written here rather than by generate_appcast, so only sign_update ever needs the key.
APP_PLIST="$WORK/Bin Man.app/Contents/Info.plist"
BUILDNUM="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP_PLIST")"
MINOS="$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" "$APP_PLIST")"
python3 - appcast.xml "$STAGED/appcast.xml" "$VERSION" "$BUILDNUM" "$MINOS" "$TAG" "$SIZE" "$EDSIG" "$NOTES" "$REPO" <<'PY'
import sys, email.utils, xml.etree.ElementTree as ET
src, out, version, build, minos, tag, size, sig, notes, repo = sys.argv[1:]
notes_text = open(notes).read().strip()
assert "]]>" not in notes_text, "release notes can't contain ]]>"
text = open(src).read()
url = f"https://github.com/{repo}/releases/download/{tag}/Bin-Man-{version}.dmg"
sig_attr = f' sparkle:edSignature="{sig}"' if sig else ""
item = f"""        <item>
            <title>{version}</title>
            <pubDate>{email.utils.formatdate(usegmt=True)}</pubDate>
            <link>https://github.com/{repo}/releases/tag/{tag}</link>
            <sparkle:version>{build}</sparkle:version>
            <sparkle:shortVersionString>{version}</sparkle:shortVersionString>
            <sparkle:minimumSystemVersion>{minos}</sparkle:minimumSystemVersion>
            <description sparkle:format="markdown"><![CDATA[{notes_text}
]]></description>
            <enclosure url="{url}" length="{size}" type="application/octet-stream"{sig_attr}/>
        </item>
"""
marker = "<title>Bin Man</title>\n"
assert marker in text, "appcast.xml has no <title>Bin Man</title> line"
text = text.replace(marker, marker + item, 1)
open(out, "w").write(text)
# It must still parse, with the new entry first.
ns = {"sparkle": "http://www.andymatuschak.org/xml-namespaces/sparkle"}
first = ET.parse(out).getroot().find("./channel/item")
assert first.findtext("sparkle:shortVersionString", namespaces=ns) == version
assert first.find("enclosure").get("url") == url
PY
note "appcast entry: $VERSION (build $BUILDNUM), $SIZE bytes"

# VERSION, CHANGELOG, the cask: staged copies.
echo "$VERSION" > "$STAGED/VERSION"
python3 - "$VERSION" "$DATE" "$NOTES" > "$STAGED/CHANGELOG.md" <<'PY'
import re, sys
version, date, notes = sys.argv[1:]
text = open("CHANGELOG.md").read()
heading = re.compile(r"^## " + re.escape(version) + r"\b.*$", re.M)
if heading.search(text):
    text = heading.sub(f"## {version} ({date})", text, count=1)
else:
    first = re.search(r"^## ", text, re.M)
    body = open(notes).read().strip()
    block = f"## {version} ({date})\n\n{body}\n\n"
    text = text[:first.start()] + block + text[first.start():] if first else text.rstrip() + "\n\n" + block
sys.stdout.write(text)
PY
sed -E -e "s/^  version \".*\"/  version \"$VERSION\"/" -e "s/^  sha256 .*/  sha256 \"$SHA\"/" \
  packaging/homebrew/bin-man.rb > "$STAGED/packaging/homebrew/bin-man.rb"

# The GitHub release's text: the notes, then how to install, and the checksum.
GH_NOTES="$WORK/github-release.md"
{
  cat "$NOTES"
  printf '\n### Install\n\nOpen `Bin-Man-%s.dmg` and drag Bin Man to Applications. Requires macOS 14 (Sonoma) or later, on Apple silicon or Intel. Signed with a Developer ID and notarized by Apple. Copies from 0.10.0 on update themselves (Bin Man › Check for Updates…).\n' "$VERSION"
  printf '\nSHA-256 (`Bin-Man-%s.dmg`, identical to `Bin-Man.dmg`): `%s`\n' "$VERSION" "$SHA"
} > "$GH_NOTES"
cp "$DMG" "$WORK/Bin-Man.dmg"   # the site's stable download name; byte-for-byte the same file

CHANGED=(VERSION appcast.xml CHANGELOG.md packaging/homebrew/bin-man.rb)
step "Changes for the release commit"
for f in "${CHANGED[@]}"; do
  if ! diff -q "$f" "$STAGED/$f" >/dev/null 2>&1; then
    diff -u "$f" "$STAGED/$f" --label "a/$f" --label "b/$f" | head -60 | sed 's/^/    /' || true
  fi
done

if [[ $DRY == 1 ]]; then
  step "Dry run finished. Nothing in the tree, git or GitHub was changed."
  note "Artifacts: $WORK/ (app, DMG, Bin-Man.dmg copy, staged/, github-release.md)"
  [[ $NOSIGN == 1 ]] && note "Unsigned: no Developer ID, no notarization, a throwaway Sparkle key. Not for publishing."
  cat <<EOF

A real run (scripts/release.sh $VERSION) would now do exactly this:
    cp $STAGED/{VERSION,appcast.xml,CHANGELOG.md} . && cp $STAGED/packaging/homebrew/bin-man.rb packaging/homebrew/
    git add ${CHANGED[*]}
    git commit -m "Release $VERSION"
    git tag -a $TAG -m "Bin Man $VERSION"
    git push origin $TAG
    gh release create $TAG "$DMG" "$WORK/Bin-Man.dmg" --repo $REPO --title "Bin Man $VERSION" --notes-file $GH_NOTES --verify-tag
    git push origin $BRANCH          # the appcast goes live only now, after the DMG is downloadable
    curl -fsSL $FEED_URL | grep -q "<sparkle:shortVersionString>$VERSION<"   # check the live feed
(It reuses this run's notarized DMG if the tree is otherwise unchanged; pass --rebuild to start over.)
EOF
  exit 0
fi

# ---------------------------------------------------------------------------------------------
# From here on: git and GitHub. Each step checks whether a previous run already did it.
if [[ $RESUMING == 0 ]]; then
  step "Committing the release"
  for f in "${CHANGED[@]}"; do cp "$STAGED/$f" "$f"; done
  git add "${CHANGED[@]}"
  if ! git commit -q -m "Release $VERSION"; then
    git checkout HEAD -- "${CHANGED[@]}"
    fail "the commit failed; the tree is back as it was"
  fi
  note "$(git log -1 --oneline)"
else
  note "release commit already made: $(git log -1 --oneline)"
fi
if ! git rev-parse --verify --quiet "refs/tags/$TAG" >/dev/null; then
  git tag -a "$TAG" -m "Bin Man $VERSION"
fi
[[ "$(git rev-parse "$TAG^{commit}")" == "$(git rev-parse HEAD)" ]] || fail "tag $TAG isn't on the release commit"

step "Publishing"
if [[ -z "$(git ls-remote --tags origin "refs/tags/$TAG")" ]]; then
  git push origin "$TAG"
fi
if ! gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
  gh release create "$TAG" "$DMG" "$WORK/Bin-Man.dmg" --repo "$REPO" --title "Bin Man $VERSION" \
    --notes-file "$GH_NOTES" --verify-tag
else
  # A run that stopped part-way through the upload: make sure both files are there.
  gh release upload "$TAG" "$DMG" "$WORK/Bin-Man.dmg" --repo "$REPO" --clobber
fi
git push origin "$BRANCH"

step "Checking what's live"
for name in "Bin-Man-$VERSION.dmg" "Bin-Man.dmg"; do
  gh release view "$TAG" --repo "$REPO" --json assets --jq '.assets[].name' | grep -x "$name" >/dev/null \
    && note "release asset: $name" || echo "release: WARNING: $name isn't on the release" >&2
done
for _ in 1 2 3 4 5 6; do
  if curl -fsSL "$FEED_URL?$(date +%s)" | grep "<sparkle:shortVersionString>$VERSION<" >/dev/null; then
    note "the live appcast offers $VERSION"; break
  fi
  sleep 10
done
echo
echo "Released Bin Man $VERSION: https://github.com/$REPO/releases/tag/$TAG"
