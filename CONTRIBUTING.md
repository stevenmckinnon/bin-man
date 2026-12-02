# Contributing to Bin Man

Thanks for helping. Bin Man is a native macOS app (SwiftUI, Swift Package, macOS 14+) under the MIT licence. Please open an [issue](https://github.com/stevenmckinnon/bin-man/issues) before a large change so we can agree on it first.

## The rules that matter most

Bin Man deletes things from people's Macs. Before anything else:

- **Never test against your own files.** Run the app with `--data-dir` and `--home` (see the README's developer flags) or use `scripts/ui-smoke.sh`; tests use temporary folders. Don't click "Collect" in a copy pointed at your real home.
- Deleting means moving to the Trash. Every path goes through `PathPolicy`. Head office (Claude) only ever proposes. Read "Non-negotiable safety rules" and "Everything that can delete or move a file" in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) before touching the scanner, the kerb, the collector or the MCP tools.
- No new dependencies (Sparkle, for updates, is the only one), no analytics, no new network requests.
- His voice: lines live in `Voice.swift`, with several variants, under the length limits the tests check. UI chrome stays plain.

## Build and test

```sh
swift build                      # no warnings, please
swift test                       # must pass before every commit
scripts/ui-smoke.sh              # drives the real app against a throwaway home (needs a GUI session)
scripts/build-app.sh --open      # a development build in build/Bin Man Dev.app
```

The development build is called Bin Man Dev and has its own bundle id (`uk.co.stevenmckinnon.binman.dev`), so macOS keeps its permissions, preferences and login item apart from an installed Bin Man and switching between the two doesn't make macOS ask for Desktop, Documents and Downloads again. It shares the installed app's records in `~/Library/Application Support/BinMan`, so only one runs at a time. Only `scripts/release.sh` builds under the released id. Signed ad hoc (no Apple Development identity), each new build is asked again; an Apple Development identity keeps its permissions from build to build.

For UI work, look at the result: the `--render-*` flags write PNGs offscreen (with sample data), and the smoke run saves a snapshot of every step. Pixel art is drawn in code on whole cells; extend a render when you add art.

## Layout

- `Sources/BinManCore/`: the logic, no UI, fully tested: scanner, `PathPolicy`, kerb, keep list, collector, history, bin day, the Claude transport and MCP tools, the voice, `UpdatePolicy`.
- `Sources/BinMan/`: the SwiftUI app. `Dev/` holds the smoke driver and the DMG background renderer.
- `Sources/BinManUpdates/`: the Sparkle wrapper, loaded at run time by released copies only.
- `Tests/BinManCoreTests/`: Swift Testing suites; `Fixtures/` are trimmed real Claude CLI streams.
- `scripts/`: `build-app.sh` (development build), `ui-smoke.sh`, `release.sh` and friends (releases), `update-test.sh` (the end-to-end update check).
- `release-notes/`: one `X.Y.Z.md` per release, shown in the update window and on the GitHub release.

## Pull requests

Keep them focused, describe what changed and why, and include a render or snapshot for anything visible (sample or fixture data only: no real file names or paths from your Mac). CI builds, tests and runs the release pipeline unsigned on every pull request.

## Releases

Maintainers only: `scripts/release.sh <version>` with `release-notes/<version>.md` written first. Before the real run, open the app from the `--dry-run`'s notarized DMG and have one real chat turn that uses a tool: nothing automated checks that head office's relay and the app accept each other under the Developer ID signature (see "Releasing" in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)). It publishes the release, then the Homebrew tap and the website (which needs `npx wrangler login` in `site/`, once). Exit status 3 means the release is out but one of those two isn't done: `scripts/release.sh <version> --post-only` finishes it. See the top of that script.
