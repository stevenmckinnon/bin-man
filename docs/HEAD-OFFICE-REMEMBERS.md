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

Task 1 is done (commit "Head office: what changed since last round"). This is the next one.

Today a "no" lives only in the chat transcript, which is gone at "New chat", so he proposes the same thing again. The keep list is the only memory and it's a hard, permanent rule. This adds a soft one: what the user turned down, remembered for a while.

**It is memory, not policy.** `PathPolicy`, the kerb, the collector and the scanner don't know about it and must not change. A turned-down path can still be listed, put out by hand, and proposed if the user asks. Nothing here can make anything more likely to be binned.

**Record (`BinManCore/Decisions.swift`).** `decisions.json`, schema version 1, through `VersionedJSON`, with a store shaped like `KeepListStore` (including `readOnly`):

```
{ "schemaVersion": 1,
  "entries": [{ "path": "/Users/me/Archive/2019", "what": "unticked", "at": "2026-12-05T09:00:00Z",
                "until": "2027-03-05T09:00:00Z" }] }      // "until" only for "later"
```

- `what`: `unticked` (left unticked when the rest of a card was put on the kerb), `dismissed` (the card's "Not now"), `takenIn` (taken back in from a card), `putBack` (put back from a haul), `later` ("Ask me again later" on a row).
- Paths stored and compared the way `KeepList` does (`KeepList.normalize`, case-insensitive). One entry a path; a newer one replaces it. **Only the path, the kind and dates are stored: never a proposal's title, summary or reason, which are the model's words.**
- An entry lapses 180 days after `at` (a no isn't for ever; that's what the keep list is for); a `later` entry lapses at `until` (90 days after it's made). Lapsed entries are dropped on load and on every change. At most 500 entries, oldest dropped first.
- `Decisions.standing(ofResolved:now:)` answers for a path: the live entry for that exact path, or for a folder that contains it (a no to a folder covers what's in it). Not the other way round: a no to something inside a folder says nothing about the folder.
- Pure value type with `record`, `forget(path)`, `forgetAll`, all tested; the store saves.

**Where the app records** (the app's own code paths, from what the user did; find the store a home beside the keep list in `KerbModel`):

- `ChatStore.putOnKerb`: accepted items that were not ticked and not kept, when at least one item did go out → `unticked`. Items that go out have any entry forgotten (putting it out is a yes).
- `ChatStore.dismiss` → every accepted, not-kept item → `dismissed`. `ChatStore.restore` ("Show again") forgets the `dismissed` entries for that card's items.
- `ChatStore.takeBackIn` → the paths that were out → `takenIn`.
- Putting back a haul: only items whose kerb origin was a proposal → `putBack`. (Putting back a bin's own items is not a verdict on head office's suggestions and would flood the list.)
- A new row action on a proposal card, next to "Keep this, stop suggesting it": **"Not now, ask me again later"**. Records `later`, unticks the row and notes it on the card the way a kept row is noted (a line in his voice saying roughly when he'll ask again). It does not touch the keep list.
- Adding something to the keep list forgets its entry (kept supersedes it).
- A failure to save is logged and never blocks the action.

**What head office sees.**

- `ToolEnvironment.decisions`, read fresh and read-only on each call.
- `list_folder`, `largest_items`, `measure`, `find_dev_leftovers`, `find_app_leftovers` and `what_changed` mark a path that has a live entry with `turned_down` (ago words, e.g. "3 weeks ago") and, for `later`, `ask_again_after` (ISO date). Marked the same way and in the same places `kept` is, without changing any existing field.
- `propose_cleanup` does **not** refuse such an item (the user may have asked for it). The item's row in the result gets `turned_down_before` with the ago words, so he can say so.
- The briefing gets one line when there are any: how many suggestions the user has turned down that are still remembered (the number only, never paths).
- One new prompt rule with its "why": things marked `turned_down` were suggested before and the user said no or not yet; don't propose them again unless the user asks about them or brings them up; if asked, say they were turned down before and when.
- Update the tool descriptions that list the markers.

**Settings.** In the Keep list page (or directly beside it, following that page's pattern), a second list: what he's been told no about, each row with the path, what happened and when in plain words, and "Suggest again" (forgets it), plus "Forget all". Empty state in his voice. Extend the settings render (`--render-settings`) so the page can be looked at, with sample entries, light and dark.

**Tests.** `DecisionsTests` (replacement, lapse at 180 days and at `until`, the cap, folder covers contents but not the reverse, case-insensitive match, round trip, unknown version set aside, read-only doesn't move a bad file); `MCPToolsTests` (each tool marks; `propose_cleanup` still accepts and marks; lapsed entries don't mark); `HeadOfficeTests` (the briefing line, the rule present); a test that no model-written text can reach the file (the record type has no free-text field: assert on the encoded keys). The `ChatStore` recording paths live in the app target, which has no unit tests: keep the logic that decides *what to record* in Core as a pure function (e.g. given a card's accepted, ticked, kept and went-out paths, which entries to record or forget) and test that; `ChatStore` only calls it. Add a step to the UI smoke driver only if it's straightforward; otherwise say it wasn't done.

**Docs.** ARCHITECTURE.md (a short section after "The keep list", the markers in the tool list, the record under "Where things live"), PRIVACY.md (the file; what head office sees of it), README (the FAQ "Can I stop it suggesting the same folder?" now has two answers), CHANGELOG.md under "Unreleased".

## Task 3: he can offer choices

Tasks 1 and 2 are done and committed. This is the next one.

When he isn't sure ("is `~/Archive/2019` yours or a backup?") he can only ask in prose and hope. This lets him ask with buttons, so the turn can carry on from a click.

**Tool `offer_choices(question, choices)`**, appended after `what_changed` in `definitions`. `question`: one sentence, at most 140 characters. `choices`: 2 or 3 strings, each at most 40 characters, distinct. It changes nothing anywhere; it's built exactly as `propose_cleanup` is: the tool validates and returns a result, the stream parser turns that *result* (never the request) into a `ChatEvent.choices`, and the chat shows it.

- Validation in the tool: trims whitespace, collapses newlines to spaces, refuses (an error result he can act on) a wrong count, an empty or over-long label, duplicates, or a question that's empty or too long. No markdown is rendered in a label or the question: plain text only.
- The result says the buttons are showing, that nothing has been answered yet, and to end the reply now and wait for the user's answer. One offer a turn: a second call in the same turn replaces the first on screen (the result says so).
- The chat shows the question's choices as a row of buttons under his message (plain UI chrome in the chat's own style, not the street's pixel buttons). Clicking one sends the label as the user's next message, exactly as if typed (`ChatStore.send`), and the buttons go. They also go, unanswered, when the user types something else, starts a new chat, or retries; and they are not clickable while a run is in progress. Keyboard: reachable by Tab, activated by Space or Return; VoiceOver reads the question and each choice as a button.
- **A label is the model's text sent back as the user's words**, so it carries no more authority than the user typing it would in this app: head office still can't act, and a proposal still needs "Put on the kerb". Say so in the doc comment. A label never reaches `Decisions`, the keep list, settings or the street's reply system (`Dialogue`).
- Prompt rule with its "why": when a judgement depends on something only the user knows, ask with `offer_choices` instead of guessing or proposing a maybe; one question at a time; after calling it, stop and wait; don't use it for things a tool could find out, or to ask permission for something a proposal card already asks.
- Activity line for the tool in his voice (as `what_changed` got one).
- `--fake-chat`'s scripted turn or the chat samples used by `--render-chat` gain a message with choices so the look can be checked; make the render and look at it, light and dark.

**Tests.** `MCPToolsTests` (accepts 2 and 3, refuses 1 and 4, lengths, duplicates, newline and whitespace handling; the tool list assertions); `ClaudeStreamTests` (a result becomes `.choices`; an error result doesn't; built from the result, not the input); a Core-level test for whatever pure logic decides when choices are showing or cleared, if you put it in Core (`ChatLogic`); `HeadOfficeTests` (the rule).

**Docs.** ARCHITECTURE.md (tool list; a paragraph in "Chat experience"), PRIVACY.md only if something there becomes untrue, CHANGELOG.md under "Unreleased".

## Task 4: bin day briefing (held)

One capped turn with nobody typing, the evening before bin day, so a card is waiting. Opt-in. Not started until there's an eval for head office's answers and the owner has agreed how it spends usage.
