# Changelog

All notable changes to Bin Man. Versions follow `VERSION`. Release builds use the version as the build number too (Sparkle compares it); development builds use the commit count. What people see in the update window is in `release-notes/`.

## 0.11.0 (2026-11-28)

A quieter week on the street, and a few things to show for it.

- **A new secret.** Twenty years of dodging bins has made him quick on his feet. On a quiet day, see if he fancies a bit of fun. There are two new trophies on the shelf, if you can work out how to earn them.
- **Lighter after dark.** The street draws its evenings and street lamps more efficiently, so Bin Man uses less of your Mac once the sun goes down.

As always, nothing moves until you say, and you can put any collection back while it's still in the Trash.

## 0.12.0 (unreleased)

- Fixed: the secret on the street could freeze. After a pause (including switching to another app, which pauses it) or Again, the picture often stopped moving while the game went on underneath; only leaving and starting again got it going. Carrying on and Again now always pick up where they should.
- New: memory, honestly. A second gauge in the toolbar shows memory pressure (normal, tight, critical: the signal macOS and Activity Monitor use) as a word and a colour, never a percentage. Click it for the Memory panel: what pressure means, where the memory is (app memory, wired, compressed, cached files, free, swap), and your open apps biggest first, each app with all its helper processes counted in one total. Quit asks an app to close normally, so it can ask about saving; Force Quit is only offered, behind a plain-words confirmation, for an app that was asked and didn't go. There's no "free up RAM" button and never will be: macOS uses spare memory as cache on purpose. When pressure is normal he has nothing to say about it.
- New: when memory turns tight with the window open he says one line about it ("Show me" / "Not now"), once per episode. A notification for critical pressure is available, off by default. Settings › Memory has all three switches. The menu bar glance shows the pressure, and when it's tight, the one app most worth a look with a Quit button.
- New: head office can look at memory (`memory_overview`, read-only) and explains it honestly: pressure, not percent; cache isn't waste; the fix is quitting something, which only you can do, from the Memory panel. No tool can quit anything.
- For developers: `--memory-probe` prints the real census on this Mac (read-only); `--render-memory out.png` draws the panel in each state, light and dark; `--memory-fixture` runs the app on a pretend Mac. Any isolated run (`--data-dir`) quits nothing for real, and the smoke run drives the panel with a fake terminator.
## 0.11.0 (2026-11-28)

- New: the street has a secret. He's been dodging bins for twenty years; on a quiet day, ask him what he does for fun. Two new trophies for the shelf go with it.
- Faster drawing after dark: the street's evening dimming is blended into its colours instead of laid over them, and lamp glows are drawn once and reused, so a frame after dark costs far less to draw (Bin Run's frames went from about 1.9 ms to 0.3 ms).
- For developers: `docs/GAME.md` specifies the game exactly (constants, the tick, the course generator, hit boxes, test vectors) for a port; `--render-game`, `--print-game-sprites` and `--bench-game`; the smoke run plays it with real key events (`--phase game` runs just that).

## 0.10.0 (2026-11-27)

The first public release, and the first that updates itself.

- New: updates, through Sparkle 2. Bin Man ▸ Check for Updates…, the menu bar's "Updates…", and Settings ▸ General ▸ Updates (check automatically, last checked, Check Now). It checks the feed once a day by default and shows the release notes before anything is installed; every update is EdDSA-signed and verified. He mentions a new version on the street. Updates are completely inert in development: `swift run`, `--data-dir`, the smoke run, renders, `--mcp` and `--chat-probe` never load Sparkle (it lives in its own library, loaded only by the released app).
- New: quitting to install an update waits for a collection, put-back or emptying of the Trash to finish, and stops a head-office run (and its `claude` and `BinMan --mcp`) first.
- New: a proper installer: a DMG whose window is the street at dusk, with him pointing from the app to Applications ("Drag me to Applications. I'll take it from there."), drawn in code (`--render-dmg-background`). Signed, notarized and stapled.
- New: `scripts/release.sh <version>`: tests, a universal release build signed inside out, notarization and stapling of the app and the DMG, the Sparkle signature and appcast entry, changelog and Homebrew cask, commit, tag, GitHub release (with `Bin-Man-<version>.dmg` and `Bin-Man.dmg`), push. `--dry-run` stops before any git or GitHub write. CI runs it unsigned.
- New: `scripts/update-test.sh` proves an update end to end on this Mac, from a local feed, isolated.
- Public repository: MIT licence, contributing and security notes, issue templates, a README for people who aren't developers.
- Privacy: PRIVACY.md now describes the daily update check (a plain request to GitHub; nothing about you or your files).

## 0.9.0 (not published; first release candidate)

### The app
- The street: eight bins of known junk spots, filled as they're measured; click a bin and he scuttles over and lifts the lid. Weather, seasons, passers-by, a lorry that does a proper round.
- The kerb: ticking puts things out; nothing moves until collection. Review, take back in, keep list ("never suggest this again"), haul history and put-back while things are still in the Trash.
- Bin day: a weekly collection that asks first (or collects automatically if you say so), with a reminder the evening before. Menu bar glance and drop target.
- Head office: chat with Claude through your own Claude Code sign-in, with read-only, metadata-only tools and proposal cards you tick and put on the kerb.
- Character: sound, a first-run welcome, rummage finds, a trophy shelf, and a few hundred lines in his voice.

### Reply choices and more lines
- New: when he speaks he sometimes offers up to three things to say back, as pixel buttons beside his bubble. Click one or press 1, 2 or 3 (Esc puts them away). After a scan, at a big bin, with things on the kerb, on bin day, after a collection or a put-back, when poked, and now and then when it's quiet. Collecting from a reply still asks first. "Stop asking for now" quiets him for the session; Settings › General › Offer replies turns them off.
- New: small talk. Poke him and ask if he's got a minute: the round (with your real totals), the seagulls, DerivedData, the vest, twenty years on the job, head office, tidy tips about what your scan found, and the best thing he found this week.
- New: lots more to say (about 1.8 times the lines): opinions on each bin, ancient files, enormous files, tidy streaks, long absences, the small hours, Monday mornings, payday hauls, the weather, and his anniversary on your round.
- Fixed: an empty bin's "Nothing to bin" sat at the top of the detail column with the header pushed down; it's now centred below the header at any width. Empty sizes say "Empty", not "Zero KB". A bin picked before it's measured says he's having a look instead of "Pick a bin".

### Production pass
- Fixed: dragging a symbolic link onto Bin Man put the folder it pointed at on the kerb (and collection would have binned it). Links are now refused, and collection refuses anything whose path has come to resolve somewhere else since it went out. A proposal whose path changed after head office checked it is refused too.
- Fixed: put-back now only moves things out of a Trash, whatever the history file says.
- Fixed: putting thousands of items on the kerb at once was quadratic (10,000 items took 21 s; now 0.5 s).
- Fixed: a bin with tens of thousands of rows could crash SwiftUI's list; bins and sections now list their biggest 500 rows and say how much more there is ("Put all out" still covers everything).
- Fixed: the kerb bar fell apart at narrow widths (count wrapped onto four lines, buttons truncated to "H…"); it now drops the schedule and then button words, never Collect now.
- Fixed: reopening a closed window left the app thinking it was still closed (street paused, no sounds).
- Fixed: "Jump to latest" in the chat could leave the transcript where it was.
- Fixed: a stopped answer offered no way to ask again; Tab typed a tab into the composer instead of moving on; Shift-Return could be read as Return when the key's own modifiers weren't the current event's; composer focus on first appearance didn't take.
- Fixed: two unreadable stores set aside in the same second overwrote each other's backup.
- Fixed: tests left a hundred empty preference files in `~/Library/Preferences`.
- Accessibility: the street is one labelled element that reads what he's saying (and can be poked); row actions (Keep, Show in Finder) are available to VoiceOver; proposal card states no longer swallow their buttons; decorative icons are hidden.
- New: About Bin Man and Help in the menus; File › Scan Again (⌘R) and View › Show or Hide the Bin Man Chat (⌘/).
- New: one Bin Man per data folder.
- New: developer flags `--data-dir`/`--home` (complete isolation) and `--ui-smoke` (drives the real app from inside, with snapshots).
- Packaging: version from `VERSION`, complete Info.plist with folder usage descriptions, hardened runtime, `scripts/release.sh` for Developer ID signing, notarization and a DMG.
- Logs never record file names or error text that may contain paths in readable form.
