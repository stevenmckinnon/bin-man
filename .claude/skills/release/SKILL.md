---
name: release
description: Release a version of Bin Man, or finish a release that stopped partway (the Homebrew tap, the website). Use only when the user asks for a release.
argument-hint: "<version>"
---

# Release Bin Man

`scripts/release.sh <version>` does the work, and its header lists every step, option and exit status. Read that header first. This skill covers what the script can't check.

A real run publishes to everyone with the app installed, so start one only when the user has asked for that version.

## 1. Before

- `release-notes/<version>.md` is written and merged. Users read it in the update window and in What's New, so write it in his voice, like the previous ones.
- Each bold title in those notes says what changed, in plain words that make sense without the line under it: "New greetings for Boxing Day and the 27th.", not "Two more hellos." The jokes go in the text after it.
- You're on `main`, clean and in step with origin, and CI passed on that commit.
- **The Mac's screen is unlocked, and stays that way.** While it's locked, the keychain hides the notary profile and the script reports "No Keychain password item found". The credentials are still there, so ask for the screen to be unlocked before anyone re-enters them.

## 2. Dry run, then one real chat turn

```sh
caffeinate -i scripts/release.sh <version> --dry-run
```

This signs and notarizes for real and publishes nothing. Then the user needs to quit the installed Bin Man, open the app from `build/release/<version>/Bin-Man-<version>.dmg`, and ask head office something that needs a tool, such as "What's biggest in my home folder?". The answer must show a tool call with a real result. No automated check covers this under the Developer ID signature.

Ask the user to do this and wait for the answer before going on.

## 3. Release

```sh
caffeinate -i scripts/release.sh <version>
```

It takes longer than a foreground command is allowed, so run it in the background. If it stops, fix the cause and run the same command again: it picks up where it left off.

## 4. If it exits 3

The app is out, but the live check, the Homebrew tap or the website isn't finished. The summary says which. Finish it with:

```sh
scripts/release.sh <version> --post-only
```

- **"deployed, but https://thebinman.app/ doesn't show <version> yet":** the site was built from a cached copy of the update feed. Wait until `curl -s https://raw.githubusercontent.com/stevenmckinnon/bin-man/main/appcast.xml` shows the new version, then run `--post-only`.
- **The website step can't pick a Cloudflare account** (usually in a fresh clone): export `CLOUDFLARE_ACCOUNT_ID`. The main checkout has it in `site/node_modules/.cache/wrangler/wrangler-account.json`.

## 5. After

Report the GitHub release link and whether the feed, the Homebrew tap and the website each show the new version. Name anything that doesn't.
