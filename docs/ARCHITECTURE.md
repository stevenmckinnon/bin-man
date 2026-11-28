# Bin Man: architecture and plan

Bin Man is a native macOS app (SwiftUI, Swift Package, macOS 14+) that finds things on your Mac that can safely be deleted. Its face is a pixel-art hermit crab in a hi-vis vest who works a pixel street of wheelie bins. Claude is "head office": the crab radios it for advice.

This document is the source of truth for how the app is put together and what we are building. If you are working on a task, read all of it first.

## What makes this product worth using

1. **Trust.** It deletes things from someone's Mac. It must never surprise them. Everything goes to the Trash, everything has a grace period, everything can be put back, and it is honest when it isn't sure.
2. **Character.** The crab, the street, the lorry and the voice are the product. Every screen, empty state, error and notification should sound and look like him.
3. **A detective, not a rule list.** Claude can look around the Mac (metadata only) and find things rule-based cleaners can't, then propose a cleanup the user approves.
4. **A habit.** Bin day: a weekly round, like real bin men, so the Mac stays clean without the user remembering.

## Non-negotiable safety rules

- Deleting means moving to the Trash (`FileManager.trashItem`). The only permanent deletion is emptying items that are already in `~/.Trash`, and that always needs an explicit confirmation.
- Claude never deletes anything and never reads file contents. It sees names, sizes and dates only. It can only *propose*; the user approves.
- Only act on paths inside the user's home directory. Never follow symlinks out of a scanned folder. Never touch a denylisted path (see `PathPolicy`).
- **When developing: never run a real cleanup against your own files.** Tests use temporary directories. Do not click "Bin it"/"Collect" in a copy of the app pointed at your real home, and do not call the binning code on real paths; use `--data-dir`/`--home` or `scripts/ui-smoke.sh`.
- Nothing destructive happens without the user having ticked or approved the specific items.

## The voice

A warm, dry, down-to-earth British bin man who's worked the `~/Library` round for twenty years. Short sentences. "Right then", "lovely", "proper rubbish", "safe as houses". Never a cartoon accent. His names for things: caches are *crumbs*, logs are *old diaries*, DerivedData is *builder's rubble*, Downloads is *the porch pile*, the Trash is *the skip*, Claude is *head office*. Always name the real thing too so nobody is confused. Plain verdict first, joke second, at most one pun. All his lines live in `Voice.swift`; add new ones there, with several variants so he doesn't repeat himself. UI chrome (buttons, menus, settings labels) stays plain and clear; the character lives in his speech, empty states and notifications.

## Module layout

```
Package.swift
VERSION                    the version, in one place (build-app.sh writes it into Info.plist)
Sources/
  BinManCore/              no SwiftUI, no AppKit UI. Pure logic, fully unit-tested.
    AppPaths.swift           where records, preferences and home are; --data-dir/--home isolation
    UpdatePolicy.swift       whether this run may check for updates (pure; tested)
    InstanceLock.swift       one Bin Man per data folder (flock)
    Models.swift, Catalog.swift   bins, sources, scan results; the eight bins and the dropped-on-me bin
    Scanner.swift, FileWalker.swift, BulkSizer.swift   streaming, cancellable, read-only measuring
    PathPolicy.swift         what may be listed / proposed / binned (home-only, denylist, keep list)
    KerbStore.swift, KeepList.swift, HaulHistory.swift, LastScan.swift, Storage.swift   the records
    Collector.swift          the only code that trashes or deletes
    Lorry.swift              collection (validate → move → write up) and PutBack
    BinDay.swift, Preferences.swift   schedule maths, settings and their storage
    Rummage.swift, Trophies.swift, Almanac.swift, LorryRoute.swift, Chiptune.swift, Lines.swift, Voice.swift
    Dialogue.swift           reply choices: what you can say back, small talk, validity (pure)
    BinRun.swift             Bin Run, the easter egg: the whole game as a value (simulation, course
                             generator, clock, his record); specified exactly in docs/GAME.md
    Chat/                    chat logic and the streaming-aware markdown parser
    Claude/                  ClaudeCLI, ClaudeSession, ClaudeStream, ChatEvent, HeadOffice (prompt),
                             MCPServer, MCPTools, ToolEnvironment, AppLeftovers, ChildProcess
  BinMan/                  the app: SwiftUI views and @Observable stores
    Launcher.swift           entry point: isolation first, then --mcp / --chat-probe / the app
    BinManApp.swift, AppModel, BinManModel, KerbModel, AppSettings, BinDayScheduler, Notifier, LoginItem,
    SingleInstance, ContentView, StreetView, ReplyViews, CrabView, PixelSurface, KerbViews, MenuBarView, FileDrop
    Chat/ Settings/ Character/ Sound/
    Game/                    Bin Run: BinRunController (clock, keys, hand-off), BinRunScene (drawing),
                             BinRunView (canvas, keys, cards), GameRender (--render-game and friends)
    Updater.swift            loads BinManUpdates (Sparkle) at run time in a released app only
    Dev/                     --ui-smoke: SmokeFixture, SmokeKit (events, accessibility walk, snapshots), UISmoke;
                             DMGBackground (--render-dmg-background)
    *Render.swift            offscreen renders for the --render-* flags
  BinManUpdates/           SparkleBridge: Sparkle 2 behind a small C interface (a dynamic library)
Tests/BinManCoreTests/
scripts/  build-app.sh, sign-app.sh, make-dmg.sh, release.sh, update-test.sh, ui-smoke.sh, BinMan.entitlements
packaging/dmg/             dmgbuild settings and the rendered background (1x, @2x)
packaging/homebrew/        bin-man.rb, the cask (not published yet)
release-notes/             X.Y.Z.md per release: the update window and the GitHub release
appcast.xml                Sparkle's feed, served from the main branch
Resources/                 sparkle-public-key.txt (the public half of the update signing key)
```

App state is a small set of `@MainActor @Observable` stores owned by one `AppModel` and injected with `.environment`: `ScanStore`, `KerbStore` wrapper, `ChatStore`, `Settings`. Keep views dumb. One third-party dependency, Sparkle (updates); add no others.

## The kerb and bin day (core loop)

- Ticking an item **puts it on the kerb**. The kerb is persisted (`~/Library/Application Support/BinMan/kerb.json`), survives relaunch, and is validated on load (items that no longer exist drop off).
- Nothing on the kerb has been moved or changed. Taking an item off the kerb is free.
- **Collection** moves everything on the kerb to the Trash, records each item in `HaulHistory` with its Trash location, and plays the lorry. It happens when the user presses "Collect now", or on **bin day**.
- **Bin day** is a weekday and time the user picks (default Thursday 09:00). The evening before, a notification: "Bin day tomorrow. Anything to put out?" On the day: if "collect automatically" is on, he collects and notifies with the total; otherwise he notifies and waits for the user. Default is *ask*, not automatic.
- **Put back**: the last collection can be undone from history while the items are still in the Trash.
- Items already in `~/.Trash` are never put on the kerb. Emptying the skip is its own explicit, confirmed action.
- On the street, kerb items show as bags at the kerb edge in front of their bin, so you can see what's going out.

## The keep list

Anything the user marks "keep" (an item, or a whole folder) is never listed in a scan, never proposed by Claude, and never put on the kerb. It is persisted next to the kerb (`keep.json`), editable in Settings, and enforced in one place (`PathPolicy` consults it). Every item row and every proposal row offers "Keep this, stop suggesting it". A cleaner that nags about the same folder twice gets uninstalled.

## Ideas borrowed from CleanMyMac (and ones deliberately not)

Borrowed: the keep list above; finding leftovers of apps that are no longer installed (a Claude tool, `find_app_leftovers`); large and old files (a bin); a menu-bar glance at free space, the kerb and bin day; one obvious primary action.
Not borrowed: malware scanning, "speed up your Mac", RAM freeing. They are a different product and the performance claims cost trust. Duplicate and similar-photo finding is out of scope for now.

## Claude ("head office")

Transport: the user's installed Claude Code CLI in print mode, so it uses their existing sign-in. No API key handling in the app.

- `ClaudeSession` launches `claude -p` with streaming JSON output and partial messages, parses the event stream, and yields `ChatEvent`s: `.started(sessionID)`, `.textDelta`, `.toolStarted(id, name, input)`, `.toolFinished(id, summary, isError)`, `.proposal(Proposal)`, `.finished(usage)`; failures end the stream with a typed `ChatFailure` (`notInstalled`, `notSignedIn`, `rateLimited`, `cancelled`, `cliTooOld`, `busy`, `cliError`). The first turn names the conversation with `--session-id`, follow-ups `--resume` it. Cancelling kills the CLI's whole process group (it's spawned in its own). The exact invocation and the NDJSON shapes, verified against Claude Code 2.1.332, are documented on `ClaudeCLI` and `ClaudeStreamParser`; real captured streams are test fixtures. **Re-verify against the installed CLI when upgrading it.**
- `BinMan --chat-probe "message" ["follow-up"…] [--cancel-after S] [--raw FILE]` runs real turns headless and prints every event; `--chat-probe --store "message"` runs one through `ChatStore` with an in-memory model. Both cost real usage: keep prompts short.
- Built-in tools are disabled. Claude gets only our own MCP server, started by the CLI from a generated `--mcp-config` that runs our own binary as `BinMan --mcp`, with `--strict-mcp-config` and an allowlist of just those tools.
- MCP tools (all read-only, metadata-only, all checked by `PathPolicy`):
  - `disk_overview()`: total/free space and the last scan's categories (the app writes the last scan to Application Support; the MCP process reads it).
  - `list_folder(path, limit)`: children with size, modified date, kind.
  - `measure(path)`: recursive size and item count.
  - `largest_items(path, depth, limit)`: biggest things under a folder.
  - `find_dev_leftovers(root, stale_days)`: `node_modules`, `.build`, `target`, `Pods`, `DerivedData`, `.venv`, `dist` and similar inside projects not modified for N days.
  - `find_app_leftovers()`: folders in `~/Library/Application Support`, `Caches`, `Preferences`, `Containers`, `Saved Application State` and similar whose owning app (matched by bundle id or name) is no longer installed in `/Applications` or `~/Applications`. Reports the match evidence so Claude can judge confidence.
  - `propose_cleanup(title, summary, items[{path, reason}], confidence)`: does nothing on disk. The app sees the tool call in the stream and shows a **proposal card**; the user ticks what they agree with and puts it on the kerb.
- `propose_cleanup` (our own code, in the `--mcp` child) validates every path with `PathPolicy` and measures it; the app builds the card only from that tool *result* (never from what Claude asked for), so the card shows the resolved path and our own size, and anything invalid appears as turned down with the reason. "Put on the kerb" checks each ticked path again (and refuses one that now resolves elsewhere). Tests in `ProductionPassTests` cover path tricks, links out of home, look-alike names and names that give orders.

## Chat experience

The bar is Claude Code, Codex, T3 Chat and Orca: fast, dense, calm, keyboard-first. Specifically:

- Streaming text that renders as it arrives, with a subtle caret; no layout jumps; the view stays pinned to the bottom unless the user scrolls up, then a "jump to latest" button appears.
- Real markdown: paragraphs, bold/italic/inline code, lists, fenced code blocks with a copy button, links. Our own small renderer, built to handle half-finished markdown mid-stream.
- Tool activity shown inline as compact, collapsible rows in his voice ("Had a look in ~/Developer · 412 items"), with a spinner while running, a tick when done, and details on expand.
- Proposal cards: title, his summary, a checklist of items with size and reason, total, and "Put on the kerb". Clear states: proposed, on the kerb, dismissed.
- Composer: multi-line, grows to a limit, Return sends, Shift-Return newline, Esc or a stop button cancels a run, disabled-state and placeholder in his voice. Suggested prompts as chips when the conversation is empty ("What's eating my disk?", "Find old project leftovers", "Is anything in Downloads worth keeping?").
- Per-message actions on hover: copy, retry. New chat. Errors as inline rows with a retry, in his voice, with the real reason available.
- Small pixel avatar of the crab on his messages; his mood on the street reflects chat state (thinking while a run is active).
- Light and dark mode both look deliberate. Typography: system font for prose, monospaced for paths, sizes and code.

How it's built (Task 5): tokens in `Chat/ChatTheme.swift`; the pane is our own split (`ChatSplit`, remembered width, ⌘/); prose is our markdown parser (`BinManCore/Chat/Markdown*.swift`, streaming-aware) drawn by TextKit in one selectable `MarkdownTextView` per stretch of text. Each `ChatStore.Message` is its own observable object and streamed text is coalesced to ~30 updates a second (`DeltaCoalescer`). Scroll pinning is `ScrollPin` driven by the transcript's `NSScrollView`. Dev flags: `--render-chat out.png` (sample transcripts, light and dark, several sheets), `--stream-check` (scripted fast turn through store and an offscreen pane; checks coalescing and pinning), `--fake-chat` (the app with a scripted head office, no usage).

## Character (Task 6)

- **Voice**: every line goes through `say([...])` (`Lines.swift`), which never repeats the last line for that remark. Context lines take a `Moment` (time of day, weekday, season and occasion, first visit, days away, bin day today or tomorrow). Running gags: twenty years on the round, DerivedData that grows back, the seagulls. `Lines.capturing` collects every variant so tests check every template with edge-case numbers against `Voice.bubbleLimit` (112) and `Voice.noteLimit` (170). Lines shown in views are picked once into `@State`, so a redraw doesn't change what he's saying.
- **The street**: he stands beside the bin he's working on, never in front of it (`StreetLayout.stand(forBin:)`): on its right with his left claw on it, or on its left when there's no room. Life (cat, gulls, milk float, cyclist), weather and decorations come from `Almanac` (season, occasion, weather seeded by the date). The lorry's round is `LorryRoute` (Core): it stops at each bin with bags and is always over within 3.6 s. It's only a picture; collection never waits for it, and a tap skips it.
- **Performance rule**: never animate with a SwiftUI `TimelineView` in the main window. Each tick makes AppKit and SwiftUI lay out and diff the whole window (it cost 25–35% CPU). Animated pixel art goes through `PixelCanvas` (a plain layer-backed `NSView` on its own timer, stopped while the window is occluded), drawing on the `PixelSurface` protocol, which also draws into SwiftUI `Canvas` for renders and icons. The street runs at 30 fps while something moves and 5 fps at idle. Measured idle cost: about 2.6% of one core visible, 0% hidden. `BINMAN_FRAME_STATS=1` prints frame rate and draw time.
- **Acting**: `BinManModel.act(_:for:)` plays a short mood (glancing, whistling, wincing, waving, sheepish, clipboard). Head office thinking is `.onRadio`; a rummage find is `.holdingUp`.
- **Sound**: `Chiptune` (Core) synthesizes every effect (square, triangle and noise voices, every effect -10 dBFS or quieter, the snore -20). `SoundBoard` plays them only when sounds are on and the window is on screen, and stops the engine after a few idle seconds. `--render-sound DIR` writes WAVs and prints duration and peak.
- **Trophies**: `TrophyShelf.awards(history:)` works everything out from `HaulHistory`, including its new `events` (skip emptied, finds); put-back items don't count. `CharacterState.trophiesSeen` is nil until the first launch with the shelf, so long-time users get theirs quietly.
- **Rummage finds**: `Rummage` picks installers for apps already installed, funny names, the oldest download and the biggest file, from Downloads, Big files and Backups only, never twice (`CharacterState.rummageSeen`), at most once a session.
- **First run**: `WelcomeView` over the street. The first scan waits until the welcome is done, so macOS's folder prompts come after he's explained them. `--no-welcome` skips it for one launch without saving anything.
- **Dev renders**: `--render-game` (Bin Run, see below), `--render-moods`, `--render-staging`, `--render-seasons`, `--render-life`, `--render-lorry`, `--render-onboarding`, `--render-find`, `--render-shelf`, `--render-about`, `--render-icon-sizes`, `--render-cg-street` (the live Core Graphics path), and `--almanac season/occasion/weather` to pretend it's another day.

## Reply choices (Task 8)

When he speaks, he sometimes offers up to three things to say back, game-style: pixel buttons beside his speech bubble.

- **Core (`Dialogue.swift`, pure, tested in `DialogueTests`).** A `Reply` has a short label (what *you* say, at most `Dialogue.labelLimit` = 22 characters), and an `action` (`ReplyAction`: select a bin, put out everything safe, put out one safe bin, open the kerb review, collect, put the last haul back, ask head office a `Question`, open a Settings page, open the shelf, rescan, show the biggest bin, snooze, dismiss), a `next` `Topic` (another line from him with its own replies), or both. `Dialogue.replies(for: DialogueEvent, in: Situation)` decides what to offer after his line about an event; `Dialogue.line(for: Topic, in:)` builds follow-ups. Everything offered passes `isValid` for the situation it was built from, and `stillValid` is checked again when a reply is clicked: a stale one is refused ("That's moved on since"). A wholesale "put it all out" is only ever offered for a *safe* bin. **Collect never collects**: it asks the window's usual confirmation.
- **When** (`Dialogue.shouldOffer`): never with "Offer replies" off (Settings › General, on by default), never once snoozed, never over a rummage find, an open proposal card (with the chat showing) or the welcome. Kerb-waiting, bin-day and the idle chat are once a session; scan replies not twice in two minutes. After two "not now"s, "not now" becomes "Stop asking for now".
- **Situations** (where `BinManModel` calls `offer`): a finished scan (lot / a little / nothing), first sight of a bin over 5 GB (with "Ask head office" for the personal bins when head office is there), a sizeable put-out with bin day two or more days off or unset, bin day with things out, after a manual collection, after a put-back, a poke, and once a session after 40 s idle ("Fancy a chat?").
- **Small talk**: eight short trees (`SmallTalk`): the round (real lifetime haul, last collection, biggest bin), seagulls, DerivedData, the vest and shell, twenty years, head office, tidy tips (about the fullest bin), what he found this week (biggest and oldest real items). A menu offers two topics not yet had this session (relevant ones first) and "Never mind". Every line has a way out; nothing points back up a tree; a topic is marked had on entry, so a session of chatting always ends ("I'm all talked out"). Lines live in `Voice.Talk`, with variants through `Lines`.
- **App.** `BinManModel` holds `replies` (showing) and `replyPlan` (labels offered with the current line). Replies appear once his line has typed (at once with Reduce Motion), go when one is picked, when he says something else, or after `Dialogue.expiry` (30 s). Picking one plays the snip, makes him react (a mood), then performs the action and/or says the follow-up. `AppModel` performs the actions that need head office or Settings; "Collect" bumps `collectRequested`, which opens `ContentView`'s confirmation. VoiceOver hears his line and the choices (an announcement), and the buttons are real buttons.
- **Layout.** `SpeechLayout` (in `StreetView.swift`) places the bubble and the reply column with the same maths for the pixel drawing and the SwiftUI buttons (`ReplyColumn`, `ReplyViews.swift`): bubble centred over him as far as it can be, the column on the side towards the middle of the street, top-aligned in the sky so nothing reaches the bins or him, the bubble narrowed so the column always fits (down to the 560 pt street of a 940 pt window with the chat open). The bubble keeps the column's room from the moment the line starts typing (no reflow when buttons appear) and holds still over where he's heading while replies are up. Buttons: cream paper, ink outline with nipped corners (`PixelPanel`), monospaced, an ink number badge; hover warms the paper, press darkens it and drops the label a pixel, keyboard focus adds a blue ring.
- **Keyboard.** `StreetKeys` is a plain `NSView` in the street (clicks pass through) that takes first responder when you click the street or when replies appear, **but never from a text field**: someone typing in the composer keeps the keyboard (Esc in an empty composer hands it back). With the street focused, 1/2/3 pick and Esc puts the replies away.
- **Cost.** The buttons are static SwiftUI views; the street keeps its own clock. Measured with replies showing: 0.5% of one core (the energy phase), in line with the idle numbers above.
- **Dev.** `--render-replies out.png` draws 1, 2 and 3 replies, short and long labels, at 560/900/940/1300 pt, day and night, light and dark.

## More lines (Task 8)

Roughly 1.8 times the lines (string literals in `Voice.swift`: 373 before, about 665 after, plus the small talk), weighted towards what people see most (scan results, greetings, pokes, putting out, taking in, collection, empty states). New situations: his opinion of each bin the first time you open it in a session (`binOpinion`), files untouched for five years or more (`ancientFile`), single files of 10 GB or more (`enormousFile`), the tidy streak, long absences (90 days and more), the small hours, Monday mornings, "payday" hauls of 10 GB or more, the street's weather in his greeting, and his anniversary on your round (`Moment.anniversary`, from `CharacterState.firstLaunch`). A bin picked before it's measured shows "having a look" (`measuringBin`) rather than "Pick a bin". Sizes shown on their own say "Empty", never "Zero KB" (`Int64.sizeLabel`; tool headlines use `ToolFormat.spoken`).

## Bin Run (Task 10)

The easter egg: the street becomes an endless runner. No menu item and no setting; it's found three ways: "Fancy a game?" in his small talk (once a session, never on the first chat: `Dialogue.offersGame`), his hint after a look round that found nothing (once a session; Space on the street starts it while he's saying it), and typing `run` with the street focused (`StreetKeyView` keeps the last few letters; letters on the street no longer beep). `docs/GAME.md` is the exact specification, written for a port: read it before changing any rule.

- **Core (`BinRun.swift`, pure, tested in `BinRunTests`).** `BinRun` is the whole game as a value: integer fixed point (1,200 units a cell, 120 ticks a second), `step(_ input:)` per tick, the seeded course generator (mulberry32, four rolls per obstacle), hit boxes smaller than the sprites, bins you can land on and run along, speed worked out from distance so every gap is sized for the speed he'll be doing there. Same seed and inputs, same game, bit for bit (`stateHash`, three recorded test vectors shared with GAME.md). `BinRunClock` is the fixed-timestep clock (pause, resume, at most 0.25 s caught up at once). `BinRunRecord` (his best, runs, and the two trophy dates) lives in `CharacterState.binRun`, not the haul history, so an older Bin Man never meets an event kind it can't decode. `TrophyShelf.awards(history:binRun:)` adds "Trainers" (a best of 2 GB) and "Sticking plaster" (the very first bin).
- **Fairness is proved, not hoped.** `IdealPlayer` (tests) searches inputs at 20 decisions a second; every pair of kinds at the tightest gap at speeds right along the curve, and 12 whole courses of 150 s, are clearable.
- **App.** `BinRunController` (owned by `BinManModel`, only `phase` observed) feeds the simulation from the frame clock, runs the ticks owed before registering a key so a press lands on the right tick, records inputs (the smoke run replays them through `BinRun` and checks the hash), plays the sounds (`hop`, `land`, `grab`, `bump`, `honk`, `best`) and finishes a run (record, line, trophy). `BinRunView` lays a `PixelCanvas` over the street at 60 fps while playing and none while paused or on the card; the street's own canvas stops underneath. `BinRunScene` draws it with the street's pieces (`StreetScene.drawBackdrop` scrolled, lamps, the lorry along the far side at each GB) and `PixelCrab`'s new poses (`run`, `jump`, `fall`, `duck`, `tumble`, shown in `--render-moods`). The cards are SwiftUI in the street's paper-and-ink style.
- **It never touches real work.** While it's up, the detail column, kerb bar, chat pane, street labels, drops and toolbar actions are disabled, the model's kerb entry points refuse, replies and rummage finds aren't offered, and he doesn't nod off. A scan carries on underneath. Real work arriving (a collection from anywhere, a menu-bar drop, a put-back, bin day, a notification, the welcome, a notification's route) suspends it: paused, out of the way, back (paused) the next time it's started. It won't start during a collection, put-back or emptying of the skip, the welcome, or while one of the window's questions is open (`confirmationOpen`, or any sheet), and says so. Leaving puts the street back exactly as it was (his line, replies, selection, kerb).
- **Pausing.** P or Esc; the window losing key status, being minimised or being covered pauses it too.
- **Reduce Motion.** It still plays; no shake, no flash, no rooftop parallax, no weather, still wings.
- **Cost.** Nothing at all when it's not up (no view, no timer). A frame costs about 0.3 ms to draw on the live Core Graphics path (`--bench-game`, release build, 900 × 236 pt at 2x), so about 2% of a core at 60 fps. Making that true meant two changes to the street's drawing, which help it at night too: the evening dimming is blended into the ground's colours rather than laid over them (a full-width translucent fill costs Core Graphics about 1.8 ms), and `CGSurface.glow` draws each glow once into an image and reuses it.
- **Dev.** `--render-game out.png` (a strip of frames from real game states: every pose, every obstacle, a bag, standing on a bin, the lorry at a milestone, dusk, night, dawn in the rain, a bump, both cards, the narrowest street; each frame also as its own PNG in `out.frames/`), `--print-game-sprites` (every sprite as a letter grid with its palette, for GAME.md), `--bench-game` (frame cost, whole and in parts). The smoke run's `binRun` step (also on its own as `--phase game`) starts it all three ways, jumps, ducks and pauses with real key events, lets a bot play a pinned course for 14 s, replays the bot's recorded keys through `BinRun` and compares the state hash, takes a hit, uses Again and Back to work, checks it refuses over a question, the welcome and a busy lorry, that nothing reaches the kerb, that a scan carries on, that a notification suspends it, and that the street is exactly as before. With the screen asleep or the window covered nothing draws (so nothing moves); the run then turns the game's loop itself (`BinRunController.pump`) and says so in the report.

## Where things live, and isolation (Task 7)

`AppPaths` decides, once, where the records (`kerb.json`, `keep.json`, `history.json`, `last-scan.json`, `instance.lock`, `HeadOffice/`), the preferences and the home folder are. `Launcher` applies `--data-dir <dir>` (and optionally `--home <dir inside the real home>`) before anything else runs; the first read of any path freezes the configuration, and isolating after that stops the process, so it can't be half-applied. When isolated, preferences are a plist inside the data folder (an absolute-path `UserDefaults` suite), `@AppStorage` is pointed at it with `.defaultAppStorage`, notifications and login items are disabled, and the `--mcp` child is started with the same flags. AppKit's own window-frame autosave still goes to the process's standard domain; the unbundled debug binary's domain is `BinMan`, never the shipped app's `uk.co.stevenmckinnon.binman`. `--data-dir` refuses the real folder; `--home` refuses anything outside the real home and needs `--data-dir`.

`AppPaths.home` is the resolved (realpath) home, so every path the scanner records is canonical; `Collector` relies on that to refuse anything whose path has come to resolve elsewhere since it went on the kerb.

One Bin Man runs per data folder (`InstanceLock`, an `flock` held for the process's life); a second launch brings the first forward and exits.

## Everything that can delete or move a file

1. `Collector.moveToTrash` → `FileManager.trashItem`. Called only by `Lorry.run`, from `KerbModel.collect`, from `BinManModel.collect`, which runs after: the window's "Collect now" confirmation, the menu bar's inline confirmation, the bin-day notification's "Collect now" button, or bin day itself when the user turned on "Collect automatically" (off by default). Every item is re-checked right before the move: `PathPolicy.mayBin` (home only, denylist, keep list, not a top-level or Library folder, not a container's data), not a symlink, still inside its bin's source folder, and its path still resolving to itself.
2. `Collector.deleteFromTrash` → `FileManager.removeItem`. Called only by `BinManModel.emptyTrash`, after the destructive "Empty Trash" confirmation on the Trash bin. Only items of the Trash bin, inside `~/.Trash`, allowed by `PathPolicy`.
3. `PutBack` → `FileManager.moveItem`, from "Put it back", the Hauls list's "Put back", or the result notification's button. Only from inside a Trash (`.Trash`/`.Trashes`), never over anything, only back into a listable folder in home.
4. `VersionedJSON` moves an unreadable record of its own aside (`*.unreadable-<time>-<id>.json`) in the data folder.

Head office has no path to any of these: its proposals become cards, and only "Put on the kerb" (a click) adds them to the kerb, where they meet the same checks as everything else (plus: a proposed path that now resolves somewhere else is refused).

## Testing the real app (Task 7)

`scripts/ui-smoke.sh` builds the debug app and runs it with `--data-dir`, `--home ~/binman-e2e-*/home` and `--ui-smoke`. `SmokeFixture` fills the stand-in home (caches, logs, Xcode sources, old downloads with back-dated "date added", a pretend `.Trash`, links and a fake `.ssh` that must be refused). `UISmoke` drives the real scenes: clicks and drags are posted to the app's event queue (so AppKit hit-tests them, including the street's `NSView` under the SwiftUI gesture), keys go straight to the window, controls are found by walking the accessibility tree in-process (it turns SwiftUI's tree on the way VoiceOver does), the model is checked after each step, and every step saves a PNG of the window (and any sheet). The run never steals focus from someone using the Mac: it makes the windows take the first click instead. Collection goes into the real Trash and is put back by the run; the script removes anything left by exact recorded path and checks the real data folder and preferences are unchanged. Phases: `main` (welcome, street, rows, kerb, keep, sections, drops, collection, put-back, emptying the pretend Trash, the chat with the scripted head office, finds, replies (after a scan, every action kind including collection through the confirmation and put-back, a stale reply refused, 1/2/3 and Esc, a small-talk chat end to end, snooze, never over a find or the welcome, 940 pt light and dark, the Settings toggle), an empty bin's detail (centred, says Empty), shelf, About, Settings, the menu bar glance, keyboard, an accessibility audit, light/dark at 940 and 1300 pt, a 50,000-row bin, closing and reopening), `relaunch` (everything persisted), `close-quits`, and `perf` (the big list without the accessibility tree). Not covered: a click on the real status item (AppKit won't deliver a synthetic one; the glance is hosted in a test window instead), real drag sessions (the drop entry point is driven), and real notifications.

## Packaging

`scripts/build-app.sh` makes `build/Bin Man.app`, the development build: release configuration, native architecture, version from `VERSION` (or `BINMAN_VERSION`), build number from the commit count (or `BINMAN_BUILD_NUMBER`), a full Info.plist (folder usage descriptions in his voice, category, copyright), README and PRIVACY inside for Help, `Sparkle.framework` and `libBinManUpdates.dylib` in Contents/Frameworks, rpaths into the build machine removed, signed inside out by `scripts/sign-app.sh` with an Apple Development identity if present or ad hoc, always with the hardened runtime and `scripts/BinMan.entitlements` (deliberately empty: not sandboxed, no exceptions). It has **no update feed**, so it never updates itself. `--release` (universal, with the feed and key) is for `release.sh`; `--update-test-feed URL` is for `update-test.sh`. It never signs with a Developer ID.

## Updates

Sparkle 2, wrapped so that only a released app ever loads it.

- **Where Sparkle lives.** `Sources/BinManUpdates/SparkleBridge.swift` is a dynamic library (`libBinManUpdates.dylib`) that links Sparkle and exports a handful of C functions (`binman_updates_start`, `_check_now`, `_automatic`, `_set_automatic`, `_last_check`, and the test's `_check_silently`) plus one callback for events. The app binary does **not** link Sparkle: `Updater` dlopens the library from Contents/Frameworks. So `BinMan --mcp` (started for every head-office turn), `--chat-probe`, `swift run`, the tests and every render never map Sparkle into memory. CI checks the binary has no Sparkle load command; the smoke run checks no Sparkle image is loaded.
- **When it's on.** `UpdatePolicy.decide` (Core, tested), once at launch: only a `.app` bundle whose Info.plist has `SUFeedURL` and `SUPublicEDKey` (release builds), not isolated (`--data-dir`), and without developer flags (`--ui-smoke`, `--mcp`, `--chat-probe`, `--stream-check`, `--fake-chat`, `--debug-binday`, `--render-*`). The one exception is the update test (below).
- **Settings.** Info.plist: `SUFeedURL` = `https://raw.githubusercontent.com/stevenmckinnon/bin-man/main/appcast.xml`, `SUPublicEDKey` from `Resources/sparkle-public-key.txt` (only written when that file exists), `SUEnableAutomaticChecks` YES, `SUScheduledCheckInterval` 86400, `SUEnableSystemProfiling` NO, `SUVerifyUpdateBeforeExtraction` YES. Sparkle keeps "check automatically" and the last check in the app's preferences; Settings › General › Updates shows and changes them. Gentle reminders are on (he spends a lot of time in the menu bar).
- **UI.** Bin Man › Check for Updates… (its own small view, so observing `canCheck` never rebuilds the whole menu), "Updates…" in the menu bar glance, Settings › General › Updates (version, check automatically, last checked, Check Now), and a status line plus button in About. Sparkle's own window shows the Markdown release notes from the feed; when it's about to show one he says a line on the street (`Voice.updateAvailable`).
- **Quitting to install.** Sparkle asks before relaunching (`shouldPostponeRelaunchForUpdate`): a collection, put-back or emptying of the Trash finishes first (polled each second; he says so). `AppModel.prepareForUpdate` stops a head-office run, with its `claude` and `BinMan --mcp`, as soon as an install is coming; `applicationWillTerminate` does it again. The kerb, keep list and history are written on every change, and the instance lock is an `flock` that goes with the process, so the relaunched app starts cleanly.
- **The signing key.** EdDSA, made with `generate_keys --account binman`, private half in the login Keychain only (item "Private key for signing Sparkle updates", account `binman`), public half in `Resources/sparkle-public-key.txt`. Only `sign_update` touches it (`release.sh` writes the appcast entry itself). Losing it means installed copies can never be updated again: back it up with `generate_keys --account binman -x <file>` to somewhere offline.
- **The update test.** `scripts/update-test.sh` serves a test appcast and the release dry run's DMG on 127.0.0.1, builds a 0.9.9 with `--update-test-feed` (adds `BinManUpdateTestFeed` to the signed Info.plist and uses the bundle id `uk.co.stevenmckinnon.binman.updatetest`, so Sparkle's preferences and caches stay out of the real app's), runs it isolated with `--update-test` (a silent check that installs the moment the download verifies), and checks it installs the new version, refuses a tampered DMG, and that the real data and preferences are unchanged. The test build doesn't relaunch (the new version would start without `--data-dir` and open the real records); the script runs the installed copy offscreen instead. `UpdatePolicy` honours the test feed only in a `.updatetest` bundle, isolated, pointing at this Mac; `release.sh` refuses a bundle that has the key.

## The installer

`scripts/make-dmg.sh` builds the DMG with dmgbuild from `packaging/dmg/settings.py`: volume "Bin Man", the app's icon as the volume icon, a 660 × 400 icon window with no toolbar or sidebar, 128 pt icons at (165, 214) and (495, 214). The background (`packaging/dmg/background.png` and `@2x`, 660 × 440 so a shorter title bar still shows street) is drawn in code by `BinMan --render-dmg-background` (`Dev/DMGBackground.swift`) on the street's 4 pt grid: the street at dusk, him between the icons reaching towards Applications, his line in the street's bubble ("Drag me to Applications. I'll take it from there."), and an arrow painted on the road. Finder labels sit on a mid-grey pavement, readable in its dark and light label colours. `--render-dmg-preview` shows it with stand-in icons. Finder on macOS 27 shows the @2x correctly (checked mounted).

## Releasing

`scripts/release.sh <version>`; the header of the script is the reference. In order: checks (tools; version newer than the feed; `release-notes/<version>.md`; clean tree on `main`, in step with origin; no tag yet; the Developer ID; the notary profile `binman`; the Sparkle key matches `Resources/sparkle-public-key.txt` and `sign_update` may use it; `gh` signed in), `swift test`, the universal release build (`BINMAN_BUILD_NUMBER` = the version, so Sparkle's comparison never depends on git history), the Info.plist and binary checks (version, bundle id, feed, key, no test feed, universal, no Sparkle link, no build-machine paths), inside-out Developer ID signing with the hardened runtime and a timestamp, notarization and stapling of the app, the DMG built from the stapled app, signed, notarized and stapled, `spctl` and `stapler validate` for both, the EdDSA signature (verified), the appcast entry (Markdown notes embedded), then `VERSION`, `appcast.xml`, `CHANGELOG.md` (the version's heading gets the date) and the cask's version and sha256. Only then does the tree change: one commit "Release <version>", tag `v<version>`, push the tag, `gh release create` with `Bin-Man-<version>.dmg` and the identical `Bin-Man.dmg` (the website links to `releases/latest/download/Bin-Man.dmg`), and finally push `main`, which is when the new appcast goes live. Artifacts live in `build/release/<version>/`; a rerun reuses a finished DMG built from the same source (a git tree id of the working tree, without `site/`), and every git and GitHub step checks whether it's already done. `--dry-run` stops before the first git write and prints the diff and the exact commands; `--no-sign` (with `--dry-run`) skips the Developer ID and Apple and signs with a throwaway Sparkle key, which is what CI's `release-check` job runs.

CI (`.github/workflows/ci.yml`): build with no warnings, tests, tests under Thread Sanitizer, the headless renders and stream check, the development bundle (and that it has no feed and doesn't link Sparkle), and the unsigned release dry run.

## Conventions

- Swift 6 toolchain, language mode 5 for now. `@MainActor` on stores and views; heavy work off the main actor; everything long-running is cancellable.
- No force unwraps on anything that depends on the outside world. No `try!`. Log with `os.Logger` (subsystem `uk.co.stevenmckinnon.binman`).
- Comments say why, not what. Match the existing style.
- Pixel art: everything is drawn in code on integer grid cells with antialiasing off. Fill each pixel block as its own rect (a combined multi-rect path mis-fills on this OS). Dev flags `--render-moods` and `--render-street` write PNGs so art can be checked without a screen; extend them when you add art.
- Accessibility: every control labelled, the street has button equivalents (the labels under the bins), Reduce Motion respected.
- Verify before reporting: `swift build` with no warnings, `swift test` green, and for UI work `scripts/ui-smoke.sh` (or a rendered PNG) you have actually looked at.
- Lists are capped at 500 rows per bin or section (`DetailView.rowLimit`); "Put all out" covers everything.
- Logs: file names, paths and error text (which can contain paths) are always `privacy: .private`.
- No new dependencies; don't change the bundle id. Only `scripts/release.sh` signs with the Developer ID and notarizes.

## Plan

| # | Task | Outcome |
|---|------|---------|
| 1 | Foundation | Core/app split, tests, streaming cancellable scanner, more cleanup spots, PathPolicy |
| 2 | Kerb and collection | Kerb store, keep list, collector, haul history, put-back; ticking puts things on the kerb; bags on the street |
| 3 | Bin day and settings | Schedule, notifications, launch at login, Settings window, menu-bar glance and drop target |
| 4 | Head office transport | Streaming ClaudeSession, `--mcp` server and tools, proposals, all tested |
| 5 | Chat experience | The chat UI described above |
| 6 | Character | Sound, onboarding, rummage finds, trophy shelf, more lines, street life (done) |
| 7 | Production pass | In-process UI smoke driver, isolation, safety fixes, accessibility, performance, packaging, docs (done) |
| 8 | Reply choices and more lines | Game-style replies on the street, small talk, about 1.8× the lines (done) |
| 9 | Updates, installer, releases | Sparkle, the DMG, `release.sh`, the public repository (done) |
| 10 | Bin Run | The easter egg: an endless runner on the street, specified exactly in `docs/GAME.md` (done) |
