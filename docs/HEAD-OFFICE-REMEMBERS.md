# Head office remembers: plan

Working plan for the branch `head-office-remembers`. Read `docs/ARCHITECTURE.md` first ("Non-negotiable safety rules", "Claude (\"head office\")", "Where things live, and isolation", "Conventions"), then this. When a task lands, its lasting description moves into ARCHITECTURE.md and this file is deleted before release.

## Why

Head office only reacts, forgets everything at "New chat", and knows only the last scan. These tasks give it a memory of the Mac and of the user's decisions, without giving it any new power.

## Rules that don't move

- Head office still only proposes. No tool writes to disk, the kerb, the keep list or settings. Every new tool is read-only and answered in the app (`MCPTools`), checked by `PathPolicy` with the keep list read fresh.
- **The app records; head office reads.** Anything remembered is written by the app from what the user did (a scan, a tick, a dismissal), never from text the model produced. File names are data and must not be able to plant a note.
- No new dependencies, no network, no analytics. New records live in the data folder (`SupportFiles.defaultDirectory`), as versioned JSON through `VersionedJSON` (see `KerbStore`, `HaulHistory` for the pattern), so `--data-dir` isolates them and the README's "remove everything" answer still holds.
- Names, sizes and dates only. Nothing in a private place, nothing kept, is reported (count it instead, as the other tools do).
- His voice for anything a person reads; lines in `Voice.swift` with variants under the tested limits. Tool results stay plain.
- `swift build` with no warnings and `swift test` passing before each checkpoint. Never test against real files.

## Task 1: what changed since last round

Today only `last-scan.json` exists, so he can't say what grew.

**Record (`BinManCore/ScanHistory.swift`).** `scan-history.json`, schema version 1:

```
{ "schemaVersion": 1,
  "snapshots": [{
    "takenAt": "2026-12-05T09:00:00Z",
    "freeBytes": 123,                 // key absent when unknown
    "bins": [{ "id": "caches", "totalBytes": 123, "itemCount": 40,
               "items": [{ "path": "/Users/me/Library/Caches/foo", "bytes": 123 }] }]   // biggest 40 only
  }] }
```

- `ScanSnapshot(results:disk:takenAt:)` is built from the same `[ScanResult]` that `LastScanFile` is. Hand-picked bins (`category.isHandPicked`) are left out. Bins with unreadable sources are recorded as they are.
- `ScanHistory.adding(_:)` is pure and tested. Retention: at most one snapshot per local calendar day (a later one that day replaces it); every day kept for 14 days; beyond that the newest of each ISO week; nothing older than 26 weeks. So the file is bounded (roughly 40 snapshots).
- `ScanHistoryStore(directory:readOnly:)` loads and saves, following `KerbStore`'s shape (a bad or unknown-version file is set aside, not overwritten).
- The app appends a snapshot where it saves the last scan (`BinManModel`, beside `LastScanFile(results:)`), only for a scan that finished (not a cancelled or partial one). A failure to save is logged and never stops the scan being shown.

**Comparison (`ScanHistory.changes(since:now:)`, pure, tested).** Compares the newest snapshot with the newest one at least `since` days older than it; if none is that old, the oldest, and the result says how far back it really goes. Per bin: was, now, change. Per item (among those recorded in either): grown, shrunk, new, gone, ranked by absolute change. An item in only one snapshot's top 40 is "new" or "gone" only if its bin's `itemCount` was under 40 in the other snapshot; otherwise its other size is unknown and it is left out of the item list (the bin total still shows the change).

**Tool `what_changed(since_days)`** (default 7, range 1 to 180), in `MCPTools`:

- Result: `from`, `to` (ago words and ISO), `compared_days`, `asked_days`, `free_space_change` when both known, `bins` (only those that changed by 1 MB or more: name, id, was, now, change, with raw byte fields like the other tools), `items` (up to 15 across bins, biggest change first: path as the other tools show it, bin, was, now, change, `status` grown/shrunk/new/gone), `collected_between` (bytes and count the user collected between the two snapshots, from `HaulHistory`, less what was put back, so a bin that shrank because of a collection isn't read as shrinking by itself), and a `headline` in the style of the other tools.
- Every item path goes through the environment's `PathPolicy`: kept and off-limits ones are left out and counted (`left_out_kept`, `left_out_private`).
- Fewer than two snapshots: not an error; a plain result saying there's only one look so far (or none) and when it was.
- `ToolEnvironment` gains `scanHistory` read fresh from `supportDirectory`, like `lastScan`.
- Its place in `definitions`: appended at the very end, after every existing tool, so the existing tool order (and the prompt cache prefix) is unchanged.

**Prompt and briefing (`HeadOffice`).** One new rule (with its "why"): use `what_changed` when asked what's grown, changed or come back; say how far back the comparison really goes; a bin that shrank after a collection shrank because the user collected. The briefing gains one line when there are two snapshots at least a day apart and something changed by 1 GB or more: the biggest bin change and the dates. Nothing otherwise.

**Tests.** `ScanHistoryTests` (retention across days, weeks and the 26-week edge, same-day replacement, round trip, unknown version set aside, the comparison including the top-40 unknown case and "none that old"); `MCPToolsTests` for the tool (two snapshots, one, none, kept and private left out, collected_between); update whatever asserts the tool list or allowlist (`HeadOfficeTests`, `ClaudeCLITests`, `MCPServerTests`, fixtures); the tool's activity line in the chat (`ChatStore.describeCall` and wherever tool summaries are worded: follow how `memory_overview` is done).

**Docs.** ARCHITECTURE.md (the tool in the list, the record under "Where things live"), PRIVACY.md (the new file: what it holds, that it stays on the Mac, that head office sees it only through the tool), README's developer-flag and FAQ text only if something there becomes untrue, CHANGELOG.md under the unreleased heading.

## Task 2: he remembers what you decided

`decisions.json`, written by the app only: a proposal item the user unticked before "Put on the kerb", a dismissed card's items, things taken back in from a card, things put back from a haul. Each with the path, what happened and when. Tool results mark such paths `turned_down` with how long ago (as `kept` is marked now), the briefing says how many, and the prompt says not to propose them again unless the user asks. An "ask me again later" choice on a proposal row records a date; until then it's treated as turned down, after it as normal. Editable in Settings beside the keep list. Detailed design before it starts.

## Task 3: he can offer choices

`offer_choices(question, choices[2...3])`: does nothing but show the question with buttons under his message; its result tells him to stop and wait. Clicking a button sends that label as the user's next message. No blocking tool call. Labels are length-limited and shown as plain text.

## Task 4: bin day briefing (held)

One capped turn with nobody typing, the evening before bin day, so a card is waiting. Opt-in. Not started until there's an eval for head office's answers and the owner has agreed how it spends usage.
