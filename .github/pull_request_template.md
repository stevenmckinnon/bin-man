## What changed and why

<!-- One or two lines. Link the issue, e.g. Fixes #123 -->

## Screenshots

<!-- For anything visible: a --render-* PNG or a smoke-run snapshot, light and dark. Sample or fixture data only: no real file names or paths. -->

## Checklist

- [ ] `swift build` has no warnings and `swift test` passes
- [ ] `scripts/ui-smoke.sh` passes (for app changes), and nothing was tested against my real files
- [ ] Anything that can move or delete a file still goes through `PathPolicy` and the Trash, with a test
- [ ] No new dependencies, network requests or analytics
