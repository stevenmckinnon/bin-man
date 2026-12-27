# Bin Man

A Mac app with a hermit crab in a hi-vis vest who works a pixel street of wheelie bins. He finds things on your Mac that can safely go (app caches, old logs, Xcode's builder's rubble, package caches, what AI coding tools leave, old projects' build folders, what removed apps left behind, forgotten downloads, big old files and AI models, old backups and device update files), you tick what you agree with, and on bin day the lorry takes it to the Trash. Everything can be put back until you empty the Trash. If you have Claude Code, he can radio "head office" (Claude) to look around and suggest more, without ever seeing inside your files.

The Moved out bin lists what removed apps left only when nothing installed could own it. An app on a disk that isn't plugged in can look like it's gone, so have a look before you tick.

![The street, the Xcode bin open, and head office's proposal](docs/screenshots/main-dark.png)

## Install

Requires macOS 14 (Sonoma) or later, on Apple silicon or Intel.

1. Download **[Bin-Man.dmg](https://github.com/stevenmckinnon/bin-man/releases/latest/download/Bin-Man.dmg)** (the latest release), or get it from the website: **[thebinman.app](https://thebinman.app)**.
2. Open it and drag Bin Man onto Applications.
3. Open Bin Man from Applications. The first time, he introduces himself and explains what macOS is about to ask.

Every release is signed with a Developer ID and notarized by Apple. All releases, with their notes and checksums, are on the [releases page](https://github.com/stevenmckinnon/bin-man/releases).

To build it yourself instead, see [Build from source](#build-from-source).

## Updates

From 0.10.0 on, Bin Man keeps itself up to date with [Sparkle](https://sparkle-project.org). Once a day it fetches a small list of releases (`appcast.xml` in this repository) from GitHub; when there's a newer version it shows you what's changed and asks before installing anything. Each update is signed, and Bin Man checks that signature, and Apple's notarization, before it replaces itself. A collection in progress always finishes first.

- **Check now:** Bin Man › Check for Updates…, or "Updates" in the menu bar glance.
- **Turn automatic checks off:** Settings › General › Updates. Nothing about you or your files is sent; the check is a plain download of the list.

## Using it

1. **The street.** Each bin is a group of places junk collects. Green is safe to bin, amber means have a look first, the dark one with the red lid is the Trash. Click a bin (or its label underneath) to see what's in it.
2. **Tick things to put them on the kerb.** Nothing has moved yet. "Select all" at the top of the list does a whole bin, and each section has its own (with the list clicked: ⌘A and ⇧⌘A, arrow keys and Space, and Shift-click for a run of rows); "Review" in the bottom bar shows everything that's out and lets you take things back in. "Keep this, stop suggesting it" (hover a row, or right-click) adds it to your keep list.
3. **Collect.** "Collect now" asks first, then moves everything on the kerb to the Trash. Or set a **bin day** in Settings: he reminds you the evening before and asks on the day (or collects by himself, if you tell him to).
4. **Changed your mind?** "Put it back" in the bottom bar, or "Hauls", moves a collection back out of the Trash to where each thing was. It never overwrites anything that's appeared there since.
5. **Emptying the Trash** is its own, separately confirmed action on the Trash bin. It's the only thing Bin Man deletes for good.

Drag files or folders onto the street or the menu bar icon to put them out too. The menu bar shows free space (with the kerb's share marked), the kerb, the next bin day and the last haul, which it can put back for a day.

**Old projects.** The Old projects bin finds `node_modules`, `.build`, `target`, `Pods`, `.venv` and similar folders in projects you haven't worked on for a while (90 days by default), each only when the file that rebuilds it is right beside it. It looks in `~/Developer`, `~/Projects`, `~/Code` and the other usual places that exist, plus any folder you add. "Keep this project" stops it suggesting anything inside one.

**AI tools.** The AI tools bin lists Claude Code builds it has stopped using (never the one `claude` starts, the newest, or one a session is still running on) and the caches VS Code, Cursor, Windsurf, Antigravity and Claude keep in Application Support. It leaves their settings, sign-ins, extensions and chats alone.

**What's eating my disk?** Click the free-space gauge (or ⌘D) for the weigh-in: he weighs your home folder and shows the biggest lumps first, and you can look inside them. It says where the space went, not what to bin. At the foot of the list he splits up the rest of the disk too: macOS itself, its startup files, swap, and what he couldn't tell you. Storage settings calls some of that System Data.

**Uninstalling an app.** Drop an app on him (or File › Uninstall an App…). He shows what belongs to it in your Library, ticks only what matches its bundle id, leaves shared and private things alone, and puts the app and its things on the kerb as one group, which can be put back as one. He won't touch Apple's apps, apps that need an administrator to move (most App Store apps), or anything you've kept, and an open app has to quit first.

![Collecting: the question, and the lorry on its round](docs/screenshots/collect.png)

## Head office (optional)

If you've installed [Claude Code](https://claude.com/claude-code) and signed in (`claude` in Terminal, once), the chat pane on the right (⌘/) talks to Claude through it, on your own account. Ask "What's eating my disk?" or "Find old project leftovers". He can look at names, sizes and dates in your home folder, and when he's sure something can go he writes a **proposal card**: you untick anything you disagree with and press "Put on the kerb". Head office can't delete, move or change anything, or change your settings or keep list.

![A proposal card](docs/screenshots/chat-light.png)

## Permissions, and why

- **Downloads, Documents, Desktop:** macOS asks the first time he looks. Downloads for old installers, Documents and Desktop for very big files you haven't touched in a year. Say no and those bins stay empty; everything else works.
- **Full Disk Access (optional):** lets him see the Trash and iPhone backups, and remove an app's containers when you uninstall it (macOS guards `~/Library/Containers` and `~/Library/Group Containers` from any app without it). System Settings → Privacy & Security → Full Disk Access.
- **Notifications (optional):** for bin day.
- **Open at login (optional):** so bin day still happens after a restart.

Bin Man is not sandboxed: it needs to look across your home folder and to start your `claude` command. It runs with the hardened runtime and asks for no other entitlements. Where macOS allows it (tested on macOS 27.2; Settings › Head office says whether it does on your Mac), head office's `claude` gets none of the permissions above: Bin Man starts it on its own, so macOS treats it as Claude Code, not as Bin Man, and Bin Man answers its questions itself. On macOS 27.2, from a build with Full Disk Access, a program started this way was kept out of a place only Full Disk Access reaches, while one started as Bin Man got in. Only where macOS turns this down, or can't confirm it took, is `claude` started the old way, with Bin Man's access.

## Privacy

Bin Man reads names, sizes and dates, never what's inside your files, and its only network connection of its own is the daily update check (a plain download of the release list from GitHub; you can turn it off). The chat sends a short summary of your scan, what you type, and the results of the read-only tools Claude uses (names, paths, sizes, dates), through your Claude Code sign-in, and only when you use it. Keys, credentials, mail, messages, browser profiles, password managers, iCloud Drive and photo libraries are never looked into, and are left out of every total. The full list is in [PRIVACY.md](PRIVACY.md).

## FAQ

**Will it delete something important?** It only offers things from known junk locations, rates each bin, and nothing moves until you collect. Collection goes to the Trash, so it can be put back. The private places listed above are refused everywhere, including for things you drag onto him and for Claude's suggestions.

**Where did the space go after collecting?** To the Trash. It's freed when the Trash is emptied (by you, in Finder or on the Trash bin).

**Why is a bin empty?** Nothing there, or macOS hasn't let him look (see Permissions). The bin says which.

**Does it cost anything to use the chat?** It uses your Claude Code plan, like using Claude Code in Terminal. Each answer is capped (16 turns, $1 list price) so a runaway can't happen.

**Can I stop it suggesting the same folder?** Two ways. For good: "Keep this" on any row or card item; edit the list in Settings → Keep list. For a while: say no on a card (leave it unticked, "Not now", take it back in, or "Not now, ask me again later" on its row) and head office remembers and won't suggest it again for a few months unless you ask; Settings → Turned down shows those and lets you take any back.

**How do I remove everything it keeps?** Quit it, then delete `~/Library/Application Support/BinMan`, `~/Library/Preferences/uk.co.stevenmckinnon.binman.plist`, and Sparkle's cache, `~/Library/Caches/uk.co.stevenmckinnon.binman`.

**Found a bug, or something it shouldn't have suggested?** [Open an issue](https://github.com/stevenmckinnon/bin-man/issues/new/choose). If it's about safety (it offered, moved or deleted something it shouldn't), see [SECURITY.md](SECURITY.md).

## Build from source

You need macOS 14 or later and Xcode (or its command line tools) with Swift 6.

```sh
git clone https://github.com/stevenmckinnon/bin-man.git
cd bin-man
scripts/build-app.sh --open      # builds build/Bin Man Dev.app, signed for this Mac, and opens it
```

A build of your own is a development build called Bin Man Dev, with hazard stripes and a DEV sign on its icon: it never checks for updates (only released copies do), its About window says so, and macOS asks for its permissions separately from an installed Bin Man's.

## Development

```sh
swift build
swift test                       # BinManCore's tests; they only touch temporary folders
scripts/ui-smoke.sh              # drives the real app (needs a logged-in GUI session; see below)
scripts/build-app.sh --open      # the app bundle, signed for this Mac
```

`Sources/BinManCore` is the logic, with no UI and full tests: scanner, `PathPolicy`, kerb, keep list, collector, haul history, bin day maths, the Claude transport and MCP tools, the voice. `Sources/BinMan` is the SwiftUI app. `Sources/BinManUpdates` wraps Sparkle, the one third-party dependency. [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) explains how it fits together and the rules it lives by; [CONTRIBUTING.md](CONTRIBUTING.md) says how to send a change.

**Never test against your own files.** Use the isolation flags below; the tests use temporary folders.

Releases are made with `scripts/release.sh <version>` (maintainers only: it needs the Developer ID, the notary profile and the update signing key). It also updates the Homebrew tap and deploys the website; if either fails the release is still out, the script exits with status 3, and running it again (or with `--post-only`) finishes what's missing. `scripts/release.sh <version> --dry-run --no-sign` runs the whole pipeline without any of them, as CI does.

### Developer flags

| Flag | What it does |
| --- | --- |
| `--data-dir DIR` | Every record and preference in `DIR` instead of the real ones (kerb, keep list, history, last scan, settings, character state, head office's folder). Applied before anything opens a file; refuses the real folder. Notifications and login items are disabled. |
| `--home DIR` | With `--data-dir`: scan and police a stand-in home inside your real one. |
| `--ui-smoke DIR` | With both of the above: builds a fixture in the stand-in home and drives the real app from inside (synthetic clicks and keys, the accessibility tree), asserting after each step and saving snapshots to `DIR`. Use `scripts/ui-smoke.sh`. Phases: `main`, `relaunch`, `close-quits`, `perf` (`--ui-smoke-phase`). |
| `--fake-chat` | Head office replaced by a scripted turn: no Claude usage. |
| `--no-welcome` | Skip the first-run welcome this once, without remembering. |
| `--debug-binday` (`--debug-binday-in S`, `--debug-now-offset S`, `--debug-binday-auto`, `--debug-close-window S`) | Try bin day without waiting; in memory only, and it never collects. |
| `--debug-update-waiting VERSION`, `--debug-whats-new` | Pretend an update is waiting (the menu bar dot, the glance's pill and the parcel van), or that this launch followed an update (his line and What's New). |
| `--chat-probe "msg" ["follow-up"…]` (`--store`, `--cancel-after S`, `--raw FILE`) | Real head-office turns from the command line, printing every event. Costs real usage. |
| `--tcc-probe FILE` | Whether a program started the way head office's `claude` is gets this copy's Full Disk Access. Start it with `open "build/Bin Man Dev.app" --args --tcc-probe /absolute/report.txt` from a build that has Full Disk Access; it opens `~/Library/Safari` without listing or reading it, writes allowed or denied to `FILE`, and quits. |
| `--stream-check` | A scripted fast turn through the chat store and an offscreen pane; checks coalescing and pinning. |
| `--render-dmg-background PNG` (`--render-dmg-preview PNG`) | The installer window's background, 1x and @2x (and a preview with stand-in icons). |
| `--projects-probe [folders…] [--days N]`, `--uninstall-probe APP…`, `--aitools-probe` | Read-only looks at this Mac: the old projects he'd list, what an app's uninstall card would show (with the match evidence), or what the AI tools bin would list and which Claude Code builds it leaves and why. They print and change nothing. |
| `--render-uninstall`, `--render-projects` | The uninstall card in every state (light and dark) and the Old projects list. |
| `--render-street`, `--render-moods`, `--render-kerb`, `--render-chat`, `--render-settings`, `--render-menubar`, `--render-updates`, `--render-staging`, `--render-seasons`, `--render-life`, `--render-lorry`, `--render-onboarding`, `--render-find`, `--render-shelf`, `--render-about`, `--render-icon-sizes`, `--render-cg-street`, `--render-icon` (`--small`, `--dev`), `--render-sound DIR` | Offscreen PNGs (and WAVs) of the art and screens, with sample contents in memory. |
| `--almanac season/occasion/weather` | Pretend it's another day on the street. |
| `--mcp SOCKET TICKET` | Head office's relay, started by the Claude CLI for one chat turn, not by people: it passes messages between Claude and the running app, which answers them itself. Any other shape, a bare `--mcp` included, is refused. |
| `BINMAN_FRAME_STATS=1` | Prints the street's frame rate and draw time. |

`scripts/ui-smoke.sh` collects files it made into your real Trash and puts them back, as the shipped app would; anything a failed run leaves is removed by its exact recorded path. It checks your real data folder and preferences are byte-for-byte unchanged at the end.

## Licence

MIT. See [LICENSE](LICENSE).
