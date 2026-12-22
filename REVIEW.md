# Review instructions

Failure in this repo means Bin Man moves or deletes a file the user didn't approve, or tells them something is safe when it isn't. That's always Important, however unlikely the path to it looks.

- A claim about behaviour needs a file and a line as evidence.
- If a bug is part of a pattern, say so, so every case gets fixed.
- When `PathPolicy`, `Collector`, `Lorry`, the kerb, `Uninstall/`, `MovedOut/` or `Projects/` changes, check it against "Everything that can delete or move a file" in docs/ARCHITECTURE.md. Look for a new route to the Trash, a check that no longer runs right before the move, symlinks, and paths outside home. A changed rule needs a test that tries something it should refuse.
- When `Sources/BinManCore/Claude/` changes, check that head office can still only propose, and still can't read file contents.
- These are Important too: a new network request or dependency, or a file name, path or error text logged without `privacy: .private`.
- When `scripts/release.sh`, the updater or the appcast changes, check what happens if it stops halfway. Installed copies update from what it publishes.
- Skip build output, lockfiles, and anything CI already checks (warnings, tests, the unsigned release run).
- Style and naming are a Nit. Report five of those at most.
