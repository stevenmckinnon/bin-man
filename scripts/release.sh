#!/usr/bin/env bash
# Releases Bin Man: one command from a clean main branch to a published, self-updating version, with
# the Homebrew tap and the website brought up to date.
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
#   --skip-tap, --skip-site                  leave the Homebrew tap, or the website, alone.
#   --post-only                              only the steps after the release (9 and 10) for a version
#                                            that's already out, and of those only what's missing. From
#                                            any branch. With --dry-run: shows what they'd do (the tap
#                                            diff, the deploy command); never pushes or deploys.
#
# Exit status: 0 all done; 1 stopped; 64 bad usage; 3 the release is out, but the tap or the website
# isn't done (the summary says which, why, and the command that finishes it). Rerunning a version that's
# already out only finishes what's missing, as --post-only does.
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
#   8. Check that the release has both files and the live appcast offers the version. If not, 9 and 10
#      don't run (exit 3).
#   9. The Homebrew tap: Casks/bin-man.rb in stevenmckinnon/homebrew-tap becomes
#      packaging/homebrew/bin-man.rb as it is on origin/main, without its header comment. The DMG is
#      downloaded from the release first; its checksum must be the cask's. One commit,
#      "bin-man <version>", from a throwaway clone, never forced. Nothing to do if the tap already has
#      this version and checksum; a newer version there stops the run untouched.
#  10. The website: `npm run deploy` in site/, if site/ is clean and is what origin/main has, then
#      https://thebinman.app must show the version. Nothing to do if it already does.
#
# Built apps don't pile up (each one is another "Bin Man" in Launchpad and Spotlight). The release
# build's own build/Bin Man.app is removed as soon as it's copied into build/release/<version>/.
# Once step 8 has seen the release live (or a rerun or --post-only, not --dry-run, finds it out), the
# .app in build/release/<version>/ goes too, and any release-id build/Bin Man.app. Every run that
# builds removes the .app from older versions' folders. The DMGs, notarization records, staged/ and
# logs stay, and a copy of the app's Info.plist is kept beside them (build/release/<version>/Info.plist)
# because the appcast step reads the build number and minimum macOS from it when a rerun reuses the
# DMG. update-test.sh needs only the DMG.
#
# One-time setup (all done for this Mac):
#   - "Developer ID Application" certificate in the login keychain (BINMAN_DEVELOPER_ID overrides).
#   - notarytool profile: xcrun notarytool store-credentials binman --apple-id … --team-id X6J2X5D8W6
#     (BINMAN_NOTARY_PROFILE overrides).
#   - Sparkle key: .build/artifacts/sparkle/Sparkle/bin/generate_keys --account binman. Back it up
#     with `generate_keys --account binman -x <file>` somewhere safe and offline: without it,
#     installed copies can never be updated again.
#   - dmgbuild: pip3 install --user dmgbuild. gh: brew install gh; gh auth login.
#   - The website: cd site && npm ci && npx wrangler login.
# For testing: BINMAN_TAP_REMOTE (a stand-in tap repository), BINMAN_RETRY_DELAY (seconds).
set -euo pipefail
cd "$(dirname "$0")/.."

REPO="stevenmckinnon/bin-man"
BRANCH="main"
BUNDLE_ID="uk.co.stevenmckinnon.binman"
FEED_URL="https://raw.githubusercontent.com/$REPO/main/appcast.xml"
SPARKLE_ACCOUNT="binman"
TAP_REPO="stevenmckinnon/homebrew-tap"
TAP_FILE="Casks/bin-man.rb"
TAP_REMOTE="${BINMAN_TAP_REMOTE:-https://github.com/$TAP_REPO.git}"
TAP_RAW_URL="https://raw.githubusercontent.com/$TAP_REPO/HEAD/$TAP_FILE"
TAP_AUTHOR="Steve McKinnon"     # the identity this repository's commits carry
TAP_EMAIL="32041213+stevenmckinnon@users.noreply.github.com"
CASK="packaging/homebrew/bin-man.rb"
SITE_URL="https://thebinman.app/"
RETRY_DELAY="${BINMAN_RETRY_DELAY:-10}"
ID="${BINMAN_DEVELOPER_ID:-Developer ID Application: S McKinnon (X6J2X5D8W6)}"
PROFILE="${BINMAN_NOTARY_PROFILE:-binman}"

VERSION=""
DRY=0
NOSIGN=0
REBUILD=0
SKIP_TAP=0
SKIP_SITE=0
POST_ONLY=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY=1 ;;
    --no-sign) NOSIGN=1 ;;
    --rebuild) REBUILD=1 ;;
    --skip-tap) SKIP_TAP=1 ;;
    --skip-site) SKIP_SITE=1 ;;
    --post-only) POST_ONLY=1 ;;
    -*) echo "unknown option: $arg" >&2; exit 64 ;;
    *) [[ -z "$VERSION" ]] && VERSION="$arg" || { echo "one version only" >&2; exit 64; } ;;
  esac
done
[[ -n "$VERSION" ]] || { echo "usage: scripts/release.sh <version> [--dry-run [--no-sign]] [--rebuild] [--post-only] [--skip-tap] [--skip-site]" >&2; exit 64; }
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "release: the version should look like 1.2.3 (got '$VERSION')" >&2; exit 64; }
if [[ $NOSIGN == 1 && $DRY == 0 ]]; then echo "release: --no-sign only goes with --dry-run" >&2; exit 64; fi
if [[ $POST_ONLY == 1 && ( $NOSIGN == 1 || $REBUILD == 1 ) ]]; then
  echo "release: --post-only builds nothing, so it doesn't go with --no-sign or --rebuild" >&2; exit 64
fi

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
DMG_URL="https://github.com/$REPO/releases/download/$TAG/Bin-Man-$VERSION.dmg"

# ---------------------------------------------------------------------------------------------
# After the release: the Homebrew tap and the website. These run when the release is already out, so
# nothing in here stops the script half-way: each function says what it did in TAP_STATE or SITE_STATE
# and returns 0 (done, or nothing to do), 1 (not done) or 2 (not done, and don't go on). They're called
# where `set -e` doesn't apply, so every step is checked.
TAP_STATE=""
SITE_STATE=""
SITE_BY_HAND=0
SEEN_OUT=1
POST_TMP=""
post_tmp() { # a throwaway directory, removed however the script ends
  [[ -z "$POST_TMP" ]] || return 0
  POST_TMP="$(mktemp -d)" || return 1
  trap 'rm -rf "$POST_TMP"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
}

# Removes the built .app bundles in a release folder (build/release/<version>/), keeping everything
# else, and first a copy of the app's Info.plist there if there isn't one: a rerun that reuses the
# DMG reads its build number and minimum macOS from it. An app whose Info.plist can't be copied stays.
remove_built_apps() { # <release folder>
  local dir="$1" app
  for app in "$dir"/*.app; do
    [[ -d "$app" ]] || continue
    if [[ ! -f "$dir/Info.plist" ]] && ! cp "$app/Contents/Info.plist" "$dir/Info.plist" 2>/dev/null; then
      note "kept $app (couldn't keep a copy of its Info.plist)"; continue
    fi
    rm -rf "$app" && note "removed $app"
  done
}
# build/Bin Man.app, if it's a release build (the released bundle id); never a development or
# update-test build.
remove_stray_release_build() {
  local stray="build/Bin Man.app"
  [[ -d "$stray" ]] || return 0
  [[ "$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$stray/Contents/Info.plist" 2>/dev/null)" == "$BUNDLE_ID" ]] || return 0
  rm -rf "$stray" && note "removed $stray"
}
# The apps in the folders of versions older than this one. The newest version's own (a dry run's,
# which the real run reuses) is never touched here.
remove_older_built_apps() {
  local dir v
  for dir in build/release/*/; do
    [[ -d "$dir" ]] || continue
    v="$(basename "$dir")"
    is_version "$v" && newer "$VERSION" "$v" || continue
    remove_built_apps "${dir%/}"
  done
}
# After the release is live: this version's app, and a stray release build, are no longer needed.
remove_released_apps() {
  remove_built_apps "$WORK"
  remove_stray_release_build
}

fetch() { curl -fsSL --connect-timeout 15 --max-time 60 -H "Cache-Control: no-cache" "$1?$(date +%s)"; }
newer() { # <a> <b>: is version a newer than b?
  python3 -c 'import sys; k = lambda v: tuple(int(p) for p in v.split(".")); sys.exit(0 if k(sys.argv[1]) > k(sys.argv[2]) else 1)' "$1" "$2" 2>/dev/null
}
is_version() { [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; }
# The newest version in the live feed. Fails if the feed can't be read.
feed_newest() {
  local xml
  xml="$(fetch "$FEED_URL")" || return 1
  python3 -c '
import re, sys
v = re.findall(r"<sparkle:shortVersionString>([0-9.]+)</sparkle:shortVersionString>", sys.stdin.read())
print(max(v, key=lambda x: tuple(int(p) for p in x.split("."))))' <<< "$xml" 2>/dev/null
}
cask_value() { awk -F'"' -v key="$1" '$1 == "  " key " " { print $2; exit }' "$2"; } # <version|sha256> <file>
tap_cask() { sed -n '/^cask /,$p' "$1"; }   # the cask as the tap has it: no header comment
# git for the tap: the usual credentials, then gh's; it never waits for a password.
tap_git() { GIT_TERMINAL_PROMPT=0 git -c credential.helper='!gh auth git-credential' "$@"; }

# Clones the tap and compares it with a cask: TAP_CMP is "same", "newer" or "update".
tap_compare() { # <cask file> <version> <sha256>
  local live="$POST_TMP/tap/$TAP_FILE"
  rm -rf "$POST_TMP/tap"
  if ! tap_git clone --quiet --depth 1 "$TAP_REMOTE" "$POST_TMP/tap" 2>"$POST_TMP/tap.log"; then
    sed 's/^/    /' "$POST_TMP/tap.log" >&2
    TAP_STATE="couldn't clone $TAP_REMOTE"; return 1
  fi
  TAP_VERSION=""; TAP_SHA=""
  if [[ -f "$live" ]]; then
    TAP_VERSION="$(cask_value version "$live")"; TAP_SHA="$(cask_value sha256 "$live")"
    is_version "$TAP_VERSION" || { TAP_STATE="can't read the version in the tap's $TAP_FILE"; return 1; }
  fi
  mkdir -p "$(dirname "$live")"
  if [[ "$TAP_VERSION" == "$2" && "$TAP_SHA" == "$3" ]]; then
    TAP_CMP=same
  elif [[ -n "$TAP_VERSION" ]] && newer "$TAP_VERSION" "$2"; then
    TAP_CMP=newer
  else
    TAP_CMP=update
    tap_cask "$1" > "$POST_TMP/bin-man.rb"
  fi
}
tap_diff() {
  local live="$POST_TMP/tap/$TAP_FILE"
  [[ -f "$live" ]] || live=/dev/null
  diff -u "$live" "$POST_TMP/bin-man.rb" --label "tap/$TAP_FILE" --label "new/$TAP_FILE" | sed 's/^/    /' || true
}

publish_tap() {
  local cask="$POST_TMP/cask.rb" version want got branch commit raw
  if ! git show "origin/$BRANCH:$CASK" > "$cask" 2>/dev/null; then
    TAP_STATE="no $CASK on origin/$BRANCH"; return 1
  fi
  version="$(cask_value version "$cask")"; want="$(cask_value sha256 "$cask")"
  if [[ "$version" != "$VERSION" ]]; then
    TAP_STATE="$CASK on origin/$BRANCH is for '$version', not $VERSION"; return 1
  fi
  # What people will actually download.
  if ! curl -fsSL --connect-timeout 15 --max-time 600 -o "$POST_TMP/released.dmg" "$DMG_URL"; then
    TAP_STATE="couldn't download $DMG_URL"; return 1
  fi
  got="$(shasum -a 256 "$POST_TMP/released.dmg" | awk '{print $1}')"
  note "released DMG: SHA-256 $got"
  if [[ ! "$got" =~ ^[0-9a-f]{64}$ || "$got" != "$want" ]]; then
    TAP_STATE="CHECKSUM MISMATCH: the released DMG is $got but the cask says $want. Find out why before anything else"
    return 2
  fi
  tap_compare "$cask" "$VERSION" "$want" || return 1
  case "$TAP_CMP" in
    same) TAP_STATE="already has $VERSION with this checksum; nothing to do"; return 0 ;;
    newer) TAP_STATE="has $TAP_VERSION, which is newer than $VERSION; left alone"; return 2 ;;
  esac
  tap_diff
  if [[ "$(cask_value version "$POST_TMP/bin-man.rb")" != "$VERSION" || "$(cask_value sha256 "$POST_TMP/bin-man.rb")" != "$got" ]]; then
    TAP_STATE="the generated cask doesn't have $VERSION and the DMG's checksum"; return 1
  fi
  branch="$(git -C "$POST_TMP/tap" symbolic-ref --short HEAD)" || { TAP_STATE="the tap has no branch checked out"; return 1; }
  if [[ $DRY == 1 ]]; then
    note "would run: git commit -m \"bin-man $VERSION\" -- $TAP_FILE && git push origin HEAD:refs/heads/$branch   # in a clone of $TAP_REMOTE"
    TAP_STATE="would be updated from ${TAP_VERSION:-nothing} to $VERSION"
    return 0
  fi
  cp "$POST_TMP/bin-man.rb" "$POST_TMP/tap/$TAP_FILE" \
    && git -C "$POST_TMP/tap" add -- "$TAP_FILE" \
    && git -C "$POST_TMP/tap" -c user.name="$TAP_AUTHOR" -c user.email="$TAP_EMAIL" commit --quiet -m "bin-man $VERSION" -- "$TAP_FILE" \
    || { TAP_STATE="the commit in the tap's clone failed (nothing was pushed)"; return 1; }
  commit="$(git -C "$POST_TMP/tap" rev-parse HEAD)"
  if ! tap_git -C "$POST_TMP/tap" push --quiet origin "HEAD:refs/heads/$branch" 2>"$POST_TMP/tap.log"; then
    sed 's/^/    /' "$POST_TMP/tap.log" >&2
    TAP_STATE="the push to $TAP_REMOTE was refused (see above); the tap is unchanged"; return 1
  fi
  note "pushed $(printf '%.7s' "$commit") to $TAP_REPO"
  raw="$POST_TMP/raw.rb"
  for _ in 1 2 3 4 5 6; do
    if fetch "$TAP_RAW_URL" > "$raw" 2>/dev/null \
      && [[ "$(cask_value version "$raw")" == "$VERSION" && "$(cask_value sha256 "$raw")" == "$got" ]]; then
      TAP_STATE="published $VERSION"; return 0
    fi
    sleep "$RETRY_DELAY"
  done
  TAP_STATE="pushed, but $TAP_RAW_URL doesn't show $VERSION and its checksum yet"; return 1
}

site_version() { # what the website says the version is, from its JSON-LD; empty if it can't be read
  local html
  html="$(fetch "$SITE_URL" 2>/dev/null)" || return 0
  sed -n 's/.*"softwareVersion":"\([0-9.]*\)".*/\1/p' <<< "$html" | tail -1
}

publish_site() {
  local shown dirty_site rc
  local started="$WORK/site.deploying"   # left behind by a deploy that failed part-way
  shown="$(site_version)"
  if [[ "$shown" == "$VERSION" && ! -f "$started" ]]; then
    SITE_STATE="$SITE_URL already shows $VERSION; nothing to do"; return 0
  fi
  if is_version "$shown" && newer "$shown" "$VERSION"; then
    SITE_STATE="$SITE_URL shows $shown, which is newer than $VERSION; left alone"; return 1
  fi
  note "$SITE_URL shows ${shown:-no version, or cannot be reached}"
  dirty_site="$(git status --porcelain --untracked-files=normal -- site)" || { SITE_STATE="git status failed"; return 1; }
  if [[ -n "$dirty_site" ]]; then
    echo "$dirty_site" | sed 's/^/    /'
    SITE_STATE="site/ has uncommitted changes; not deployed"; return 1
  fi
  if ! git diff --quiet "origin/$BRANCH" HEAD -- site 2>/dev/null; then
    SITE_STATE="site/ here isn't what origin/$BRANCH has (check out or push $BRANCH); not deployed"; return 1
  fi
  if [[ $DRY == 1 ]]; then
    note "would run: cd site && $([[ -d site/node_modules ]] || echo "npm ci && ")npm run deploy"
    SITE_STATE="would be deployed, then checked for $VERSION"
    return 0
  fi
  command -v npm >/dev/null 2>&1 || { SITE_STATE="npm isn't installed; not deployed"; return 1; }
  mkdir -p "$WORK" || { SITE_STATE="couldn't make $WORK"; return 1; }
  if [[ ! -d site/node_modules ]]; then
    note "npm ci"
    (cd site && npm ci < /dev/null) > "$WORK/site.log" 2>&1 \
      || { tail -20 "$WORK/site.log" >&2; rm -rf site/node_modules; SITE_STATE="npm ci failed (log: $WORK/site.log); not deployed"; return 1; }
  fi
  note "npm run deploy (log: $WORK/site.log)"
  : > "$started"
  SITE_BY_HAND=1
  # No terminal, so a signed-out wrangler fails rather than waiting in a browser.
  rc=0
  (cd site && env -u SITE_URL -u OFFLINE -u APPCAST_FILE npm run deploy < /dev/null) > "$WORK/site.log" 2>&1 || rc=$?
  if [[ $rc != 0 ]]; then
    tail -20 "$WORK/site.log" >&2
    SITE_STATE="npm run deploy failed (status $rc, log: $WORK/site.log). Signed out? cd site && npx wrangler login"
    return 1
  fi
  rm -f "$started"
  for _ in 1 2 3 4 5 6; do
    if [[ "$(site_version)" == "$VERSION" ]]; then SITE_STATE="deployed; $SITE_URL shows $VERSION"; return 0; fi
    sleep "$RETRY_DELAY"
  done
  SITE_STATE="deployed, but $SITE_URL doesn't show $VERSION yet"; return 1
}

# Says what's done and what isn't, and ends the script.
post_summary() { # <tap status> <site status>, each 0 or not
  local finish="scripts/release.sh $VERSION --post-only"
  echo
  if [[ $DRY == 1 ]]; then echo "Dry run: nothing was pushed, deployed or changed."; else
    [[ $SEEN_OUT == 0 ]] || echo "Released Bin Man $VERSION: https://github.com/$REPO/releases/tag/$TAG"; fi
  if [[ $1 == 0 ]]; then note "ok        Homebrew tap: $TAP_STATE"; else note "NOT DONE  Homebrew tap: $TAP_STATE"; fi
  if [[ $2 == 0 ]]; then note "ok        Website: $SITE_STATE"; else note "NOT DONE  Website: $SITE_STATE"; fi
  if [[ $1 == 0 && $2 == 0 ]]; then exit 0; fi
  [[ $SKIP_TAP == 0 ]] || finish="$finish --skip-tap"
  [[ $SKIP_SITE == 0 ]] || finish="$finish --skip-site"
  echo
  if [[ $SEEN_OUT == 1 ]]; then
    echo "The release is out; only the step(s) marked NOT DONE are missing. To finish:"
  else
    echo "Couldn't tell whether $VERSION is out; nothing was changed. To try again:"
  fi
  echo "    $finish"
  if [[ $2 != 0 && $SITE_BY_HAND == 1 ]]; then echo "or, the website alone:"; echo "    cd site && npm run deploy"; fi
  exit 3
}

post_release() {
  local tap=0 site=0
  post_tmp || { TAP_STATE="no temporary directory"; SITE_STATE="$TAP_STATE"; post_summary 1 1; }
  step "Homebrew tap ($TAP_REPO)"
  if [[ $SKIP_TAP == 1 ]]; then TAP_STATE="skipped (--skip-tap)"; else publish_tap || tap=$?; fi
  if [[ $tap == 0 ]]; then note "$TAP_STATE"; else echo "release: WARNING: the tap: $TAP_STATE" >&2; fi
  if [[ $tap == 2 ]]; then
    site=1; SITE_STATE="not tried, because of the tap"
    [[ $SKIP_SITE == 0 ]] || { site=0; SITE_STATE="skipped (--skip-site)"; }
    post_summary $tap $site
  fi
  step "Website ($SITE_URL)"
  if [[ $SKIP_SITE == 1 ]]; then SITE_STATE="skipped (--skip-site)"; else publish_site || site=$?; fi
  if [[ $site == 0 ]]; then note "$SITE_STATE"; else echo "release: WARNING: the website: $SITE_STATE" >&2; fi
  post_summary $tap $site
}

# The whole run for a version that's already out: check that it is, then the steps above.
post_only() {
  local newest
  step "Bin Man $VERSION, after the release$([[ $DRY == 1 ]] && echo " (dry run)")"
  for t in git curl shasum python3; do command -v "$t" >/dev/null 2>&1 || fail "missing tool: $t"; done
  if ! newest="$(feed_newest)"; then
    TAP_STATE="couldn't read the live appcast ($FEED_URL)"; SITE_STATE="$TAP_STATE"; SEEN_OUT=0; post_summary 1 1
  fi
  if newer "$newest" "$VERSION"; then fail "$newest is out, which is newer than $VERSION: run this for $newest instead; nothing was changed"; fi
  [[ "$newest" == "$VERSION" ]] || fail "$VERSION isn't out (the live appcast's newest is $newest); nothing was changed"
  note "the live appcast offers $VERSION"
  [[ $DRY == 1 ]] || remove_released_apps
  if [[ $DRY == 0 ]] && ! git fetch --quiet origin "+refs/heads/$BRANCH:refs/remotes/origin/$BRANCH"; then
    TAP_STATE="couldn't fetch origin/$BRANCH"; SITE_STATE="$TAP_STATE"; post_summary 1 1
  fi
  post_release
}

if [[ $POST_ONLY == 1 ]]; then post_only; fi
# Already out (its appcast entry is here and live, and its DMG is there to download)? Then all a rerun
# can do is finish what's missing; building and uploading another DMG would break the signed feed.
if [[ $DRY == 0 ]] && grep -qF "<sparkle:shortVersionString>$VERSION<" appcast.xml 2>/dev/null \
  && [[ "$(feed_newest || true)" == "$VERSION" ]] && curl -fsSLI --max-time 60 "$DMG_URL" >/dev/null 2>&1; then
  echo "Bin Man $VERSION is already out; finishing what's missing."
  post_only
fi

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
if [[ $DRY == 0 && $RESUMING == 1 && $REBUILD == 1 ]]; then
  fail "the release commit is already made, so --rebuild would publish a DMG its appcast entry isn't signed for"
fi
[[ $REBUILD == 1 ]] && rm -rf "$WORK" && mkdir -p "$WORK"
remove_older_built_apps

step "Running the tests"
if swift test > "$WORK/tests.log" 2>&1; then
  grep -E "Test run with" "$WORK/tests.log" | tail -1 | sed 's/^/    /'
else
  tail -40 "$WORK/tests.log" >&2
  grep -E "✘|error:" "$WORK/tests.log" | head -40 >&2 || true   # which: the end of the log rarely says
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
  if [[ $DRY == 0 && $RESUMING == 1 ]]; then
    # After the release commit the tree has moved on; what counts is the DMG that commit describes.
    [[ "$(cat "$WORK/dmg.done")" == "$(cask_value sha256 "$CASK")" ]] || return 1
  else
    [[ "$(cat "$WORK/source")" == "$FINGERPRINT" ]] || return 1
  fi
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
elif [[ $DRY == 0 && $RESUMING == 1 ]]; then
  fail "the release commit is made, but its DMG ($(cask_value sha256 "$CASK")) isn't in $WORK; another build wouldn't match its appcast entry"
else
  rm -rf "$APP" "$DMG" "$WORK/dmg.done" "$WORK/Info.plist"
  step "Building the release app"
  # The build number is the version itself: Sparkle compares it, and it has to keep rising
  # whatever happens to the git history (a commit count would restart after a squash).
  BINMAN_VERSION="$VERSION" BINMAN_BUILD_NUMBER="$VERSION" scripts/build-app.sh --release --no-sign
  ditto "build/Bin Man.app" "$APP"
  remove_stray_release_build   # build-app.sh's copy: nothing uses it now, and it's one more Bin Man in Launchpad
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
  # It takes no developer flags, whatever else it's given.
  for flags in "--data-dir $WORK/never" "--mcp --data-dir $WORK/never" "--login-item-status" "--render-icon $WORK/never.png"; do
    rc=0; out="$("$APP/Contents/MacOS/BinMan" $flags 2>&1 < /dev/null)" || rc=$?
    [[ $rc == 64 && "$out" == *"isn't available in a released copy"* ]] || fail "the release build accepts developer flags ($flags)"
  done
  # Nor as the program's own name, which whoever starts it chooses.
  for flag in --login-item-status --data-dir --mcp; do
    rc=0; out="$( (exec -a "$flag" "$APP/Contents/MacOS/BinMan" "$WORK/never") 2>&1 < /dev/null)" || rc=$?
    [[ $rc == 64 && "$out" == *"isn't available in a released copy"* ]] || fail "the release build accepts $flag as its own name"
  done
  [[ ! -e "$WORK/never" && ! -e "$WORK/never.png" ]] || fail "a refused flag left something behind"
  # --mcp only as head office's relay, which answers nothing itself: a bare --mcp (which used to
  # start a tool server) is refused, and a relay pointed at anything but a running Bin Man's own
  # socket says so, with this build's version, and stops having written nothing to stdout.
  rc=0; out="$("$APP/Contents/MacOS/BinMan" --mcp 2>&1 < /dev/null)" || rc=$?
  [[ $rc == 64 && "$out" == *"only for head office"* ]] || fail "the release build takes a bare --mcp ($rc: $out)"
  rc=0
  out="$(echo '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}' \
    | "$APP/Contents/MacOS/BinMan" --mcp "$PWD/$WORK/BinMan-1-aaaaaaaa/s" AAAAAAAAAAAAAAAAAAAAAA 2> "$WORK/relay.log")" || rc=$?
  [[ $rc == 69 && -z "$out" ]] || fail "the release build's relay didn't refuse a socket that isn't the app's ($rc: $out)"
  grep -qF "BinMan $VERSION ($VERSION): head office's relay didn't start" "$WORK/relay.log" \
    || fail "the release build's relay didn't say why, or its version: $(cat "$WORK/relay.log")"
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
  cp "$APP/Contents/Info.plist" "$WORK/Info.plist"   # for a rerun that reuses the DMG after the app is gone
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
# From the app, or once it's been removed (after the release, or an older version's), the copy kept beside the DMG.
APP_PLIST="$APP/Contents/Info.plist"
[[ -f "$APP_PLIST" ]] || APP_PLIST="$WORK/Info.plist"
[[ -f "$APP_PLIST" ]] || fail "neither $APP nor $WORK/Info.plist is there to read the build number from (--rebuild builds it again)"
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
  step "Homebrew tap, after the release ($TAP_REPO)"
  if [[ $SKIP_TAP == 1 ]]; then
    note "skipped (--skip-tap)"
  elif ! post_tmp || ! tap_compare "$STAGED/$CASK" "$VERSION" "$SHA"; then
    note "(can't show the change) ${TAP_STATE:-no temporary directory}"
  elif [[ "$TAP_CMP" == newer ]]; then
    note "(a real run would leave it alone) the tap has $TAP_VERSION, which is newer than $VERSION"
  elif [[ "$TAP_CMP" == same ]]; then
    note "already has $VERSION with this checksum"
  else
    tap_diff
  fi
  step "Dry run finished. Nothing in the tree, git or GitHub was changed."
  note "Artifacts: $WORK/ (app, DMG, Bin-Man.dmg copy, staged/, github-release.md, Info.plist); the app is removed once the release is live"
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
EOF
  if [[ $SKIP_TAP == 0 ]]; then
    note "curl -fsSLO $DMG_URL   # its SHA-256 must be the cask's"
    note "git clone $TAP_REMOTE; the cask above in $TAP_FILE; git commit -m \"bin-man $VERSION\"; git push"
  fi
  if [[ $SKIP_SITE == 0 ]]; then
    note "cd site && $([[ -d site/node_modules ]] || echo "npm ci && ")npm run deploy   # then $SITE_URL must show $VERSION"
  fi
  echo "(It reuses this run's notarized DMG if the tree is otherwise unchanged; pass --rebuild to start over.)"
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
missing=""
for name in "Bin-Man-$VERSION.dmg" "Bin-Man.dmg"; do
  if gh release view "$TAG" --repo "$REPO" --json assets --jq '.assets[].name' | grep -x "$name" >/dev/null; then
    note "release asset: $name"
  else
    echo "release: WARNING: $name isn't on the release" >&2
    missing="$name isn't on the release"
  fi
done
live=0
for _ in 1 2 3 4 5 6; do
  if [[ "$(feed_newest || true)" == "$VERSION" ]]; then
    note "the live appcast offers $VERSION"; live=1; break
  fi
  sleep "$RETRY_DELAY"
done
[[ $live == 1 ]] || missing="the live appcast doesn't offer $VERSION yet"
if [[ -n "$missing" ]]; then
  TAP_STATE="$missing"; SITE_STATE="$missing"
  post_summary 1 1
fi
# It's out, and nothing after this needs the app (the tap and the update test use the DMG; a rerun
# reuses the DMG and reads $WORK/Info.plist).
step "Removing the built app (keeping the DMG)"
remove_released_apps
post_release
