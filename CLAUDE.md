# Bin Man

A macOS app that moves people's files to the Trash, so a mistake here costs someone their data.

## Check a change

- `swift build` with no warnings, because CI fails on any.
- `swift test`. CI also runs it with `--sanitize=thread --scratch-path .build/tsan`, which is worth doing yourself for concurrency changes.
- For anything visible, run a `BinMan --render-*` flag (listed in README.md) or `scripts/ui-smoke.sh`, and look at the PNGs. The smoke run needs a logged-in, unlocked Mac.

## Working safely

- Run the app only with `--data-dir` and `--home`, or through `scripts/ui-smoke.sh`. The development build shares its records with the installed app, so collecting in a plain copy moves the user's real files.
- `--chat-probe` runs real Claude turns and costs usage. Use `--fake-chat` unless the change needs a real one.
- Use sample or fixture data in tests, renders and pull requests. The repo is public, and real paths show what's on someone's Mac.
- Don't add dependencies, network requests or analytics. PRIVACY.md promises users exactly what the app does.
- Release only when asked, using the `release` skill. `scripts/release.sh` publishes to users and pushes to `main`.

## Which part of docs/ARCHITECTURE.md to read

It's long, so find the section by its heading.

- Before changing anything that finds, proposes, moves or deletes files: "Non-negotiable safety rules" and "Everything that can delete or move a file", then the section for that bin or feature.
- Head office, the MCP tools or how `claude` is started: "Claude ("head office")".
- Anything he says: "The voice". Lines live in `Voice.swift`, and tests check their length.
- Any Swift change: "Conventions".
- Bin Run, the game: docs/GAME.md.

When a change makes one of those sections wrong, update it in the same pull request.
