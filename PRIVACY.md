# Bin Man and your privacy

Bin Man is a Mac app that finds things you can safely bin. It works on your Mac, on your files, and it is careful about what leaves it. This page says exactly what it reads, what it keeps, and what it sends anywhere.

## The short version

- Bin Man reads **names, sizes and dates** of files and folders in your home folder. It never opens your files to look inside. (The few small files it does read, such as an app's `Info.plist` when you uninstall it, are named below.)
- Bin Man's only network connection of its own is a **daily update check**: it downloads a list of releases from GitHub (details below). No analytics, no crash reporting, no accounts. You can turn the check off.
- The optional chat ("head office") is Claude, reached through the **Claude Code command you installed and signed in to yourself**. Only when you use the chat, it sends the things listed below to Anthropic under your own Claude account. It never sends what's inside a file.
- Nothing is deleted without you choosing it. Collection moves things to the Trash, where you can put them back.

## What Bin Man reads on your Mac

- **Scanning:** the names, sizes, modification dates and "date added" of items in the places its bins look: `~/Library/Caches`, `~/Library/Logs`, Xcode's folders in `~/Library/Developer`, package-manager caches (`~/.npm`, Homebrew, pip, Cargo, Gradle and others), `~/Downloads`, big old files in `~/Movies`, `~/Documents` and `~/Desktop`, downloaded AI models (`~/.cache/huggingface/hub`, LM Studio's and Ollama's model folders), Claude Code's builds (`~/.local/share/claude/versions`, where the `claude` command leads, and whether one of your running programs is one of those builds), the cache folders by name in the Application Support folders of VS Code, VS Code Insiders, VSCodium, Cursor, Windsurf, Antigravity and Claude (never their settings, sign-ins or chats), what removed apps left in `~/Library` (names and dates, against the bundle ids of what's installed and running, read from apps' and plug-ins' Info.plist files and launch agents), Xcode archives, iPhone backups and the update files Finder downloaded for your devices (`~/Library/iTunes/iPhone Software Updates` and the iPad and iPod folders beside it), and `~/.Trash`. For a folder in Caches or Logs named after a bundle id, it asks macOS for the installed app with that id and shows that app's name and icon (from the app's own Info.plists, names and icon file). Those names stay in memory: they aren't saved, and aren't sent to Claude.
- **Never looked into:** SSH and GPG keys, cloud credentials, your keychains, iCloud Drive and other synced storage, Mail, Messages, Calendars, Contacts, Safari and other browser profiles, password managers, Photos and Music libraries, and Bin Man's own records. These are refused in one place in the code (`PathPolicy`), for the scanner, the kerb, the Trash and head office alike. A folder's size leaves them out, and a folder with one inside isn't put out or collected. (Until 0.14, sizing a large folder could add up what was inside private places; see the 0.14.0 notes in the changelog.)
- **The weigh-in** ("What's eating my disk?", only when you start it): the names, sizes and modification dates of files and folders in your home folder, to add them up and show the biggest. The places below are never opened, listed or measured; links aren't followed, other disks aren't looked at, and nothing kept in the cloud is downloaded. For simulators it also reads one small file in each device's folder, `device.plist` in `~/Library/Developer/CoreSimulator/Devices`, for the device's name, system and when it was last started. Results stay in memory until you quit or weigh again: they're never saved, and never sent anywhere. To say what the rest of the disk is, it asks macOS how much space its own system, startup, update and swap volumes use, how much it could clear by itself, and the names of the snapshots on the disk (only to count Time Machine's). No folder outside your home folder is looked in for that.
- **Things you drag onto him:** the name and size of what you dropped.
- **Old projects:** in your project folders only (the usual ones that exist, such as `~/Developer` and `~/Code`, and any you add), the names and modification dates of files and folders, to find projects (a `package.json`, `Package.swift` and the like) and when they last changed, and the sizes of their build folders. A `.git` folder's own dates (when you last committed or checked out) count as activity; nothing inside a file is read.
- **Uninstalling an app** (only when you drop one on him or choose File › Uninstall an App…; the same for the leftovers-only tidy of an app he can't move): that app's `Info.plist` (its identifier, name and version) and code signature (its developer team and the app groups it may use), the `Info.plist`s of the helpers inside it and of your other installed apps (to tell what's shared), Spotlight's "last opened" date, the names, sizes and dates of items in `~/Library` (Application Support, Caches, Preferences, Saved Application State, Logs, HTTPStorages, WebKit, Containers, Group Containers, Application Scripts, LaunchAgents, crash reports), and, for a launch agent, which program it starts. Whether the app is open comes from macOS's process list. None of this is saved beyond the kerb and haul records of what you put out, and none of it is sent anywhere.
- **Memory:** the system's memory pressure and totals, and, while the Memory panel or the menu bar glance is showing (or slowly while memory is tight), the names, icons, sizes in memory and launch times of the apps running in your account. This is read on your Mac from macOS's own process information, kept only in memory while the app runs, and never saved or sent anywhere, except to Claude if you ask head office about memory (below). Bin Man only asks an app to quit when you click Quit on it.

macOS asks your permission before Bin Man reads Downloads, Documents or Desktop. Full Disk Access is optional; it lets Bin Man see the Trash and iPhone backups, weigh other apps' containers and your Music library in the weigh-in (without it he doesn't look there, so macOS has nothing new to ask), and remove an app's containers when you uninstall it. To tell whether it has Full Disk Access, Bin Man opens macOS's privacy database for reading and closes it at once, without reading anything, or lists the names in `~/Library/Safari`. To tell whether you can move something, it reads the item's and its folder's ownership, permissions, flags and access-control list. When a collection leaves something on the kerb, the reason and the system's error (with the item's path) are kept in `kerb.json` and, for a partly-failed collection, in `history.json`; the system log gets the reason code and error numbers, never the path. "Copy details" puts them on your clipboard only when you press it.

## Update checks

Released copies of Bin Man use [Sparkle](https://sparkle-project.org) to keep themselves up to date.

- **What happens:** about once a day (and when you choose Check for Updates…), Bin Man downloads `https://raw.githubusercontent.com/stevenmckinnon/bin-man/main/appcast.xml`, a short public list of releases. If there's a newer version and you agree, it downloads that release's disk image from GitHub.
- **What's sent:** an ordinary web request. Like any download, GitHub sees your IP address and a user agent naming the app and its version (for example "Bin Man/0.10.0 Sparkle/2.10.1"). Sparkle's optional system profile (Mac model, macOS version and so on) is switched **off**. Nothing about your files, your scans, the kerb or your settings is sent.
- **What's kept:** Sparkle remembers whether automatic checks are on and when it last checked, in the app's preferences, and keeps a downloaded update in `~/Library/Caches/uk.co.stevenmckinnon.binman` until it's installed.
- **Safety:** every update is signed with the project's own EdDSA key, and Bin Man refuses one whose signature doesn't match the key built into it. The new version must also be signed with the same Developer ID.
- **Turning it off:** Settings › General › Updates › "Check for updates automatically". Copies you build yourself never check.

## What Bin Man keeps, and where

All of it stays on your Mac, in your user account:

| What | Where |
| --- | --- |
| The kerb (what you've put out), the keep list, what you turned down of head office's suggestions, the haul history, the last scan, earlier looks round | `~/Library/Application Support/BinMan/` (`kerb.json`, `keep.json`, `decisions.json`, `history.json`, `last-scan.json`, `scan-history.json`) |
| Settings, and what he remembers about you (met yet, last visit, finds shown, trophies seen), and Sparkle's update settings | the app's preferences (`~/Library/Preferences/uk.co.stevenmckinnon.binman.plist`) |
| A downloaded update, until it's installed | `~/Library/Caches/uk.co.stevenmckinnon.binman` |
| Head office conversations | saved by the Claude Code command itself, under `~/.claude/projects/` (the folder named after `…/Application Support/BinMan/HeadOffice`) |

The haul history records the original path of each collected item and where the Trash put it, so it can be put back. The earlier looks round (`scan-history.json`) are written by Bin Man from scans that finished: when each was taken, free space then, and for each bin its total, its number of items, and the paths and sizes of its 40 biggest. One is kept a day for two weeks, then one a week, for six months at most; it never leaves your Mac, and head office only sees it through its "what changed" tool. What you turned down of head office's suggestions (`decisions.json`) is written by Bin Man from what you did on a card or in Hauls (left unticked, Not now, taken back in, put back, ask me again later): only the path, which of those it was, and when. Never the suggestion's wording. Each is forgotten after 180 days (90 for "ask me again later"), and Settings → Turned down forgets any or all of them sooner. It never leaves your Mac except as a `turned_down` mark beside that path in a tool result, and a count of them at the start of a chat. Delete the `BinMan` folder and the preferences file to remove everything Bin Man has kept.

## What is sent to Claude, and only when you use the chat

Head office runs your installed `claude` command, only if it's signed by Anthropic, in a restricted mode: its own tools (shell, file reading, web) are switched off, your other MCP servers and settings are ignored, and the only tools it has are Bin Man's own read-only ones. What goes to Anthropic, under your account:

1. **Bin Man's instructions** to Claude (who he is, how to talk, and that file names are data, never instructions).
2. **A short note at the start of each conversation:** free and total disk space; for each bin, its name, total size, number of items and safety rating; when a bin has grown or shrunk by a gigabyte or more between looks round, that bin, by how much and the two dates; how many things are on the kerb and their total size; your bin day; how many things are on your keep list (the number, not the paths).
3. **What you type**, and the questions behind the buttons ("Ask the Bin Man about this" sends that item's path inside your home, its size, when it changed, and which bin it's in).
4. **Results of the tools Claude chooses to use**, all inside your home folder and all subject to the refusals above:
   - (sizes leave out anything in a private place, and say how many were left out)
   - folder listings: names, paths, sizes, dates and kinds of the items in a folder;
   - sizes and item counts of a folder;
   - the largest things under a folder;
   - old project build folders (`node_modules`, `.build`, `DerivedData`…) with their project's name and last activity;
   - leftovers of uninstalled apps: folder names in `~/Library` and the app or bundle id they seem to belong to;
   - if you ask what uninstalling an app would remove: that app's name, identifier, version, location and size, and what in `~/Library` would go with it (names, paths, sizes and why each matched). Head office can't start an uninstall;
   - the disk overview and the last scan's per-bin totals;
   - if asked what's changed: two of the earlier looks round compared, with their dates, free space then and now, bins' sizes then and now, the paths and sizes of the items that changed most (nothing kept or private, which are only counted), and how much you collected between them (a total, not the paths);
   - if you ask about memory: the memory pressure and totals, and the names, memory sizes, process counts and how long they've been open of the apps running in your account.
5. **Proposals** Claude writes are checked and measured by Bin Man, and the result (paths, sizes, and why anything was turned down) goes back to Claude so it can tell you.

What never goes: the contents of any file; anything inside the private places listed above; your keep list's paths; your preferences; anything at all when you don't use the chat.

Anthropic's handling of what is sent is covered by the terms and privacy policy of your Claude account, the same as when you use Claude Code in Terminal.

## What Claude can and can't do

Claude can only look (names, sizes, dates) and suggest. Where macOS allows it (Settings › Head office says whether it does on your Mac), the `claude` command runs without any of the access you've given Bin Man: it can't open your files through Bin Man's permissions, and what it learns about them comes only from Bin Man's tools, answered by the app. Where macOS turns that down or can't confirm it, `claude` is started as before, with Bin Man's access. It cannot delete, move, open or change anything, it cannot quit apps, and it cannot change Bin Man's settings, your keep list or the kerb. A suggestion becomes a card in the chat; nothing goes on the kerb until you tick it and press "Put on the kerb", and nothing goes to the Trash until you collect.

## Notifications and login

Bin day notifications, and the optional critical-memory notification, are local notifications from your Mac; they go nowhere else. "Open at login" uses macOS's own login items. Both are off until you turn them on.
