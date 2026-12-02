# Changelog

All notable changes to Bin Man. Versions follow `VERSION`. Release builds use the version as the build number too (Sparkle compares it); development builds use the commit count. What people see in the update window is in `release-notes/`.

## 0.15.0 (2026-12-02)

Found a few things on the round. Some of them fit.

- **Lost property.** There's a row of pegs under the trophy shelf now. Four of the trophies come off the shelf and onto my head once they're earned: the traffic cone, the hard hat, the brass bin lid and the rubber duck. Click a peg and it goes on; click it again and it comes off. The Santa hat still turns up by itself at Christmas unless you tell me otherwise.
- **A box from the seaside.** Somebody left it on the kerb: a castle bucket, a starfish and a pirate hat. They're yours to put on me, no catch. There's an honesty box beside it. Put something in if you like the hats; it opens a page in your browser. I don't check, and nothing is locked either way.
- **The menu bar, tidied.** One main button that does the obvious thing: Collect now if something's out, otherwise Open Bin Man. A bar for your free space, rows that take you where they say, and the last haul can be put back from there.
- **Uninstalling is fussier about what's whose.** An app could claim settings, launch agents and data that belonged to another app, or to Apple, by what it called itself, and they'd turn up ticked. Now I check the signature and who else on your Mac has the same thing, and I look again before the lorry takes it. You'll see fewer things ticked. Anything left unticked you can still tick yourself.
- **Two more bolts.** Whoever started me could tell me your home folder was somewhere else, which would have moved the private places with it. I ask your account now. And the workshop tools aren't in released copies at all any more.

As always, nothing moves until you say.

## Unreleased

- New: **lost property**, a row of pegs under the trophy shelf with things he can wear. Four of the trophies come off the shelf and onto his head once they're earned: the traffic cone, the hard hat, the brass bin lid (balanced flat, handle and all) and the rubber duck, who rides a frame behind him when he bobs. Then a box someone left on the kerb, from the seaside: a castle bucket, a starfish and a pirate hat, there for anyone. Click a peg and it goes on him there and then (he looks up at it); click it again and it comes off. Whatever he's wearing, the street, Bin Run, the menu bar and the About window all see it. The Dock icon still never wears anything. Pegs are buttons that say what's on them and whether he's wearing it, and work from the keyboard.
- New: an **honesty box** beside the seaside box. "Put something in…" opens a Ko-fi page in your browser, if you like the hats. Nothing is locked and nothing is checked: everything in the box is yours either way. Tell him "I have" and a Paid up ticket goes on the board; that's all he ever knows, and it stays on this Mac. It's the only place in the app that mentions money.
- Changed: **the menu bar glance**. One main button: Collect now when something's on the kerb, otherwise Open Bin Man. A free-space bar with what's out marked on it. Rows for the kerb, bin day and the last haul that each lead somewhere, and the last haul can be put back from there. Scan progress while he's scanning. Memory only shows when it's tight. Shelf, Settings and Quit sit in a quiet footer.
- For developers: a plain `scripts/build-app.sh` now builds **Bin Man Dev** (`build/Bin Man Dev.app`, id `uk.co.stevenmckinnon.binman.dev`, an icon with a DEV sign and hazard stripes). Under the released id a local build and the installed app took turns invalidating each other's privacy permissions, so each asked again after every switch. `release.sh` removes its built app once the release is live, so copies don't pile up in Launchpad. CI only runs the release check when release files change, and runs the tests under the thread sanitizer.
- Changed: nothing, if you never touch the pegs. The Santa hat still turns up by itself from 29 November to 27 December. Take it off at Christmas and he stays bare-headed; pick something else and he wears that instead; "Whatever he likes" hands it back to him. A new trophy he can wear says so on its card.
- Fixed: the shelf's second row (nine trophies since the seventeenth) was wider than the shelf, and both ends were cut off. The shelf is a little wider now.
- For developers: `--render-lost-property` (every hat on him in every mood that uses the rows above his head, Bin Run's poses, the menu bar at real size and ×6, light and dark) and `--render-pegs` (the shelf with the pegs, light over dark; `--almanac` picks the day). `LostPropertyTests`.
- Fixed: Bin Man's idea of your home folder could be moved by whoever started it, through the environment. It now always comes from your account, so the private places stay private wherever it's started from.
- Fixed: head office's tool server took extra arguments it never needs. It now only starts exactly as Bin Man starts it, and released copies no longer contain the developer's test modes at all.
- Fixed: an app calling itself `com.apple` (or `COM.Apple.`, or the like) got past the check for Apple's own apps, and uninstalling it offered Apple's settings as its own. It's refused now, and nothing of Apple's is ever offered with an uninstall.
- Fixed: an app's bundle id was taken at its word. One with an id like `com`, `com.google` or `Signal` could claim other apps' settings, launch agents and data, ticked. Now only an id of three parts or more counts for things that start with it; a two-part id only matches exactly (and not when anything else from that maker is installed), though the extensions inside the app named under it are still its own; a one-word id is just a name.
- Fixed: something another installed app also has was offered, mostly ticked, as the uninstalled app's own: a helper both carry, an App Group only another app's extension, or a background program outside the Applications folders, uses, an id a background tool, helper tool or plug-in outside the Applications folders goes by, or a copy elsewhere that macOS knows about. It's left alone now, and the card says with whom.
- Fixed: a Group Container counted as the app's because the app said so. Now it's only ticked by "Also remove its data" when the signature checks out and the group is its team plus the app's own id, or, for an App Store app, a group named for the app or its maker. A group under the team alone is the maker's, shared by its other apps; that, and anything else, is shown unticked as "might be this app's". Nothing of Apple's behind a team id is offered either.
- Fixed: a launch agent named after the app but starting something outside it was ticked. It's unticked now, and one that starts another app is left alone.
- Fixed: a container or Group Container on the kerb could be collected on the strength of who the kerb file said owned it. The lorry now works that out again from the app itself, from the Trash if it went on an earlier trip; when it can't (the app's gone from the Trash, or isn't the one that was approved), the container stays, and he says to take it back in.
- Fixed: head office's look for removed apps' leftovers followed a link inside an app's container and told Claude the names of what was there, private places included.
- Changed: fewer things are ticked when you uninstall. An app with a two-part id, a helper from the same maker that other apps carry too, or an app whose signature doesn't check out gets fewer leftovers ticked. Anything still listed can be ticked by hand.

## 0.14.4 (2026-12-01)

- Fixed: released copies could still be given a developer flag as the program's own name, which whoever starts a program chooses.
- Fixed: on macOS 14.4 and later, the kernel now refuses to run a `claude` that isn't Anthropic's. Before, another program running as you could let one run for a moment before Bin Man ended it, and a script using Anthropic's own program could add arguments of its own. Older macOS keeps the earlier check, with the arguments looked at too.
- Fixed: an uninstall's leftovers could be collected although the app stayed, when it had been updated, replaced, kept or taken back in. Now they stay with it.
- Fixed: the keep list, and some private places, missed things whose name starts with a combining mark or a joiner.
- Fixed: a private place that's a link (`~/.ssh` kept with dotfiles) wasn't private where it leads. And more browsers and password managers are on the private list: Chrome's other channels, Chromium, Zen, Orion, Tor, Dia and others.
- Fixed: the file that stops two copies running could be swapped for a link, and what it led to was emptied.
- The security notes said more about that check than was true. They don't now.

## 0.14.3 (2026-12-01)

- Fixed: **a folder holding something on the keep list could be put out and collected**, by a tick, a drop, a chat card or an uninstall, because only the thing itself and the folders above it were checked. Now the whole folder is refused; one that's already out comes off the kerb when something in it is kept. Emptying the Trash uses the keep list too.
- Fixed: a folder with a part Bin Man couldn't look in (no permission, another disk, kept in the cloud) counted as having nothing private inside. Now it's left alone, with a line saying so, and looked at again right before it's collected or deleted from the Trash.
- Fixed: head office's uninstall preview would say whether any path exists, and where a link or alias leads, private places included. It only answers about apps in the Applications folders now, and never says where a link leads.
- Fixed: links on chat cards and in chat tables weren't limited to web and email addresses. Anything else is plain text now.
- Changed: released copies refuse every developer flag except `--mcp`, so another program can't start Bin Man with them and use the folder access he's been given. Development builds still take them; `--home` no longer accepts `~/Library` or anywhere private.
- Changed: **head office only starts a `claude` signed by Anthropic**, checked on the process itself before any of it runs, and passes it a short list of environment variables and the system's own PATH. A `claude` that isn't (some npm installs) is turned down, and the chat says so. Amazon Bedrock and Google Vertex settings from the environment are no longer passed on.

## 0.14.2 (2026-11-30)

- New: **Select all**, a checkbox at the top of every bin's list that stays put while the list scrolls: ticked, unticked, or a dash when some are ticked ("Select all · 5 of 22 selected · 900 MB"). It replaces "Put all out" and covers exactly the same things, including anything past the end of a long list, and says how many those are. Sections, projects and removed apps have their own in place of the text link. In Moved out it's "Select all crumbs": an app's data is still ticked one thing at a time. The Trash has none.
- New: with the list clicked, ⌘A selects all and ⇧⌘A deselects all (Edit menu); the arrow keys pick rows and Space ticks them; Shift-click ticks a run of rows.
- New: head office's cards with more than three rows have a Select all too.
- New: **app names** in App caches, Logs, the kerb review and head office's cards. A folder named after an installed app's bundle id shows the app's name and icon, with the folder underneath ("com.example.Paintbox · Modified 2 hours ago"); so does one named after something inside an app. Only exact matches: anything else keeps its own name. A dozen well-known folders get a few words of explanation. It's only for show: paths, records, order and what Claude is told haven't changed.
- Changed: Deselect all takes in only what that bin has out. "Take all back in" also took in things another bin or an uninstall had put out, if they were listed here.
- Fixed: "Put all out" never turned into "Take all back in" when something in the list couldn't go out because its folder was already out.
- Fixed: putting tens of thousands of things out at once no longer freezes the window for a couple of seconds.
- Long lists in Old projects now say what isn't listed, as other bins do.
- For developers: `--render-select`, `--bench-select`, `--render-names`, `--names-probe`, `SelectAllTests`, `AppNamesTests`.

## 0.14.1 (2026-11-29)

- New: **Christmas on the street**, 29 November to 27 December (by your own clock, changing over at midnight). He wears a Santa hat everywhere he's drawn, menu bar included (not on the app icon); fairy lights on the wall, snow lying on the roofs, wall, lamps and lids, bows and tinsel on some bins, the odd bag in wrapping paper, antlers on the lorry. It snows on about a third of days, and on the 24th and 25th. Below the equator there's everything but the snow. Bin Run is dressed the same way and plays exactly as before.
- New: 30 lines to go with it, mixed in about a third of the time. Lines that say what happened, how much, or ask you something are the same as ever.
- New: **Settings › General › "Dress up for the season"** (on by default). Off, all decorations and lines for every occasion go at once: Christmas, Halloween and the rest.
- Changed: the fairy lights step through their colours slowly instead of blinking.
- Changed: occasions and seasons now go by the ordinary date even if your Mac uses another calendar (Buddhist, Hebrew, Islamic…).
- Fixed: the chat's empty screen said only names, sizes and dates leave your Mac. As PRIVACY.md says, what you type and a short summary go to Claude too, so it now says so. What's sent hasn't changed.
- For developers: `--render-christmas`, `--bench-street`, `--almanac` takes a date, and `scripts/ui-smoke.sh --almanac`.

## 0.14.0 (2026-11-29)

- New: **the weigh-in**, "What's eating my disk?" without Claude. He weighs your home folder and shows the biggest lumps first, with pixel bars; click one to look inside. Open it from the free-space gauge, the toolbar, View › Weigh-In (⌘D), his replies, or the chat pane when Claude isn't connected. It says what the disk says is used, what he found and the rest, without guessing at a breakdown. Nothing is suggested, and nothing is saved: results last until you quit.
- The weigh-in counts space on disk, hard links once, and follows no links, crosses onto no other disk and downloads nothing from the cloud. Private places are never looked in, and places macOS won't open are listed as not measured. Without Full Disk Access it leaves out other apps' containers and the Music library, so macOS has nothing new to ask. Copies that share storage (APFS clones) count in full, so totals are "up to".
- Well-known places are explained in a few words, with a link to the bin that looks after them. Simulators show their names and when they were last started (read from each one's `device.plist`, and nothing else), and how to remove them in Xcode. Anything you put out from there goes on the kerb like something dropped on him, weighed and checked again first. Whole top-level folders, simulators, virtual machines, Docker's disk and the like can't be.
- New: a **Moved out** bin, the tenth on the street (amber): what apps that aren't installed any more left in your Library, grouped by app. Only exact bundle id matches, only when nothing installed, running, plugged in or known to macOS could own it, and only when nothing of its maker's has changed for 60 days; anything unsure isn't listed. "Put the crumbs out" takes caches, logs, saved windows and HTTP storage; an app's data is ticked one thing at a time. It's all checked again at collection. An app on a disk that isn't plugged in can look like it's gone, so have a look before you tick.
- New: downloaded **AI models** in Big files (Hugging Face, LM Studio, Ollama), whole models only, whatever their age. The sign-in tokens and keys beside them are never looked at.
- Privacy fix (present since 0.10.0, the first release): asking the chat how big a folder was (`measure`, `list_folder`, `largest_items`) added up everything in it, private places included, so a total for your Library could include the size of your mail. Bin Man had to list those folders on your Mac to do that, though PRIVACY.md said they were never looked into. Names and contents from inside private folders were never sent. What was: totals, and from `measure` counts of files and folders, that included them. `largest_items` could also name a private file kept in an ordinary folder (`.netrc`, or a keychain file), with its size and date. And since 0.13.0, `find_dev_leftovers` could give the date of a file inside a Photos library as a project's last activity, if you kept one inside the project. Now none of them, nor any bin, drop, proposal or uninstall, opens a private place to add it up. Results say how many places a size leaves out.
- Safety fix (present since 0.10.0): a private place itself was never offered, but a folder with one inside could be. A folder in Downloads holding a Photos library could be listed and collected, and `~/Library/Application Support/Google`, which holds Chrome's profile, could be put out by dropping it on him or from a chat card. It took your tick, your drop or "Put on the kerb" (or a bin day set to collect by itself), and went to the Trash. If the Trash was then emptied, from Bin Man or Finder, it was gone for good. Now any folder with something private inside is refused everywhere: never listed for binning, dropped, proposed or put out, taken off the kerb if it's a fixed place, and checked again right before the lorry takes anything and before the Trash is emptied. What a bin finds like that is counted in one quiet line.
- Sizing anything no longer lists folders kept in the cloud (which downloaded their listings) or crosses onto other disks.
- For developers: `--survey-probe [--store] [--names]`, `--render-survey`, `--leftovers-probe [--why]`, `--models-probe`, `--render-moved-out`; `PrivatePlacesTests` watches every folder opened. The smoke run has `weighIn` and `movedOut` steps.

## 0.13.2 (2026-11-28)

- Fixed: things on the kerb that belong to no bin on the street (put out from head office's card, dropped from Finder, or from a bin that's switched off) were counted and collected but never drawn. They now show as an **Extras** pile at the right-hand end of the street, with a label and size; it opens Review and is the lorry's last stop. Things of unknown size show too.
- Fixed: a head office card went on saying "out on the kerb" after collection. It now follows its things (out, collected with a link to Hauls, or off the kerb again), and "Take them back in" only takes in what that card put out and is still out, never during a collection.
- Changed: head office is told that "accepted" means the checks passed, not that you agreed, and that a card's items start ticked.

## 0.13.1 (2026-11-28)

- Fixed: "Open Bin Man at login" was greyed out in the released app, with a note meant only for developers ("Only available in the built app"). macOS reports a never-registered app as "not found", and Bin Man took that to mean it couldn't be done. The switch now works, and if macOS refuses, the real reason is shown with a button to Login Items. Present since 0.10.0.

## 0.13.0 (2026-11-28)

- New: an **Old projects** bin, the ninth on the street (amber: have a look first). It finds build and dependency folders that a tool can make again (`node_modules`, `.build`, `target`, `Pods`, Xcode's `DerivedData`/`build`, `.next`, `.gradle`, `.venv`, `__pycache__`, Composer's `vendor` and more), only when the file that rebuilds it sits right beside it (`package.json`, `Package.swift`, `Cargo.toml`, `Podfile`…), inside projects with no changes for 90 days (30, 90, 180 days or a year in Settings › Scanning). "Not worked on" is the newest change to the project's own files, leaving out those folders, version-control internals and Finder's junk; a recent commit or checkout counts as work, and a project too big to judge counts as active. A folder named `build`, `dist`, `out` or `target` with no manifest beside it is never listed, and release output (`dist`, `out`) never is.
- He looks only in your project folders: the usual ones that exist (`~/Developer`, `~/Projects`, `~/Code`, `~/src`, `~/dev`, `~/work`, `~/repos`, `~/git`, `~/Sites`, `~/Documents/GitHub`, `~/Documents/Projects`) and any you add ("Add a project folder…" in the bin, or Settings › Scanning). With none, the bin says so and offers to add one.
- The list is grouped by project: its folder, when it was last worked on, its total, Put all out, and "Keep this project" (nothing inside it is suggested again). Each folder says what it is and how it comes back.
- New: **uninstall an app by dropping it on him** (the street or the menu bar), or File › Uninstall an App…. A card shows the app (version, size, where it is, when it was last opened) and what he found that belongs to it, grouped by kind with sizes: caches, preferences, saved state, logs, web data, crash reports and launch agents, then **its data** (Application Support, containers, group containers, Application Scripts) under its own heading with its total. What the app makes for itself is ticked when it matched by bundle id; **its data never is**, however confident the match (Docker's container is your images and volumes): one switch, "Also remove its data", ticks the confident data, or tick rows by hand. Matches by name only are always unticked ("might be this app's"). His line and the total say exactly what's ticked ("That's Figma and its crumbs, 310 MB. Its data, 5.5 GB, stays unless you say."). Anything shared with another installed app (a group container, the maker's folder) is left alone and says with whom; a password manager's or browser's own data is never offered.
- He won't uninstall Apple's own apps, himself, anything you've kept, a folder that isn't a real app, an app on another disk or a read-only one, or an app outside the Applications folders. A link or alias is explained, not followed. An open app has to quit first: "Ask it to quit" asks politely, never forces.
- An app he can't move himself (it needs an administrator's password: most App Store apps) gets a **leftovers-only tidy** instead of a refusal: the card says why, offers Show in Finder for the app, and warns that the app stays installed and clearing its files resets it to fresh. Only caches, logs, saved state, crash reports and web data are ticked (not its preferences or data: the app's still in use). They go out as "Leftovers of Keka", never called an uninstall, and not while the app is open.
- After collection he says what stayed behind ("Its data, 5.5 GB, is still in your Library"), and Hauls shows it with Show in Finder.
- The app and its things go on the kerb as one group ("Uninstall Figma"), in a crate of its own at the end of the street, collected with everything else to the Trash, and put back as a group from Hauls (the app back into its Applications folder). If the app has changed or is open again at collection time, the whole group stays on the kerb with the reason.
- Two trophies: the Screwdriver (the first uninstall) and the Removal van (an uninstall of 1 GB or more).
- Head office: `find_dev_leftovers` now uses the same rules as the Old projects bin (one implementation), and a new read-only `preview_uninstall` explains what an uninstall would include. Head office can't start an uninstall; proposals of apps (or anything inside one) are turned down.
- Safety, for the record: until now nothing outside the home folder could ever be binned. Uninstalling adds exactly one, separate permission (`AppBundlePolicy`): a whole, real app bundle in `/Applications` or `~/Applications` (or one folder down), checked when you approve it and again just before it moves, plus its mirror image for putting it back. The ordinary rules are unchanged. docs/ARCHITECTURE.md lists every path that can move a file.
- Fixed (present since 0.10.0): Bin Man offered things you can't actually move, such as a folder in `~/Library/Logs` owned by root, and when a collection then failed it gave no reason and said "Mostly done" even when nothing had moved. Now every bin, drop, head-office proposal and uninstall checks up front that you can move each thing (it and its folder writable by you; not locked; no ACL denying it). What fails is counted in one quiet line ("1 thing here belongs to the system: 12 KB. Finder can remove it with an administrator's password.") with Show in Finder, never offered, and taken off the kerb if it was already out.
- Containers: macOS guards everything directly in `~/Library/Containers` and `~/Library/Group Containers` from any app without Full Disk Access. Moving one fails with a permission error, with no prompt. The uninstall card now shows those rows as guarded ("Bin Man needs Full Disk Access to remove another app's container"), with Open System Settings and Check again, instead of letting the collection fail. The welcome and Settings › Scanning say this is a third thing Full Disk Access enables.
- Every failure has a reason: what stays on the kerb keeps why (in plain words, with the raw error behind Details, and Show in Finder or Open System Settings), Review has Copy details for bug reports, a partly-failed collection records what stayed in the haul, and the log keeps a fixed reason code and the error numbers (`log show --predicate 'subsystem == "uk.co.stevenmckinnon.binman" AND category == "collector"'`). His lines are true: "Nothing went: 3 need Full Disk Access and more", never "Mostly done" when nothing moved.
- For developers: `--collect-preview` says what a collection would do to each thing on the real kerb right now, without moving anything; `--scan-probe` counts what each bin finds that you can't move. `--projects-probe [folders…] [--days N]` and `--uninstall-probe <app…>` look at the real Mac read-only; `--render-uninstall` and `--render-projects`; `--render-street` draws nine bins at 560, 940 and 1400 pt; the smoke run collects and puts back a fixture app from a fake Applications folder.

## 0.12.0 (2026-11-28)

- Fixed: the secret on the street could freeze. After a pause (including switching to another app, which pauses it) or Again, the picture often stopped moving while the game went on underneath; only leaving and starting again got it going. Carrying on and Again now always pick up where they should.
- New: memory, honestly. A second gauge in the toolbar shows memory pressure (normal, tight, critical: the signal macOS and Activity Monitor use) as a word and a colour, never a percentage. Click it for the Memory panel: what pressure means, where the memory is (app memory, wired, compressed, cached files, free, swap), and your open apps biggest first, each app with all its helper processes counted in one total. Quit asks an app to close normally, so it can ask about saving; Force Quit is only offered, behind a plain-words confirmation, for an app that was asked and didn't go. There's no "free up RAM" button and never will be: macOS uses spare memory as cache on purpose. When pressure is normal he has nothing to say about it.
- New: when memory turns tight with the window open he says one line about it ("Show me" / "Not now"), once per episode. A notification for critical pressure is available, off by default. Settings › Memory has all three switches. The menu bar glance shows the pressure, and when it's tight, the one app most worth a look with a Quit button.
- New: head office can look at memory (`memory_overview`, read-only) and explains it honestly: pressure, not percent; cache isn't waste; the fix is quitting something, which only you can do, from the Memory panel. No tool can quit anything.
- For developers: `--memory-probe` prints the real census on this Mac (read-only); `--render-memory out.png` draws the panel in each state, light and dark; `--memory-fixture` runs the app on a pretend Mac. Any isolated run (`--data-dir`) quits nothing for real, and the smoke run drives the panel with a fake terminator.

## 0.11.0 (2026-11-28)

A quieter week on the street, and a few things to show for it.

- **A new secret.** Twenty years of dodging bins has made him quick on his feet. On a quiet day, see if he fancies a bit of fun. There are two new trophies on the shelf, if you can work out how to earn them.
- **Lighter after dark.** The street draws its evenings and street lamps more efficiently, so Bin Man uses less of your Mac once the sun goes down.

As always, nothing moves until you say, and you can put any collection back while it's still in the Trash.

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
