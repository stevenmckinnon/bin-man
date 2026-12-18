// Every word on the site that isn't the crab talking, in one place. The build reads this file too, for the
// structured data and the sitemap, so the page and its metadata can't drift apart.
//
// Facts here are checked against the app's README.md, PRIVACY.md, docs/ARCHITECTURE.md, Catalog.swift and
// Preferences.swift. Anything that depends on the app and not the site is listed in site/README.md.

import { SITE_URL, REPO, DOWNLOAD_URL, MACS } from "./config.js";

export { SITE_URL, REPO, DOWNLOAD_URL };

export const TITLE = "Bin Man: a bin man for your Mac";
export const DESCRIPTION =
  "A free Mac app with a hermit crab in a hi-vis vest who finds the clutter that's safe to delete: app caches, old logs, Xcode's leftovers, old projects' build folders, what removed apps left behind, forgotten downloads. You tick what goes, and it only ever goes to the Trash. Drop an app on him and he uninstalls it with its leftovers. He'll weigh your disk and show you what's eating it, and he's honest about memory too.";

export const HERO = {
  kicker: "Free for macOS 14 and later",
  headline: "A bin man for your Mac.",
  lede:
    "Bin Man finds the clutter on your Mac that's safe to delete: app caches, old logs, Xcode's leftovers, package caches, what AI coding tools leave, old projects' build folders, what removed apps left behind and forgotten downloads. You tick what goes. Collection only ever moves things to the Trash, so you can put them back while they're there. And when memory gets tight, he tells you straight what's using it.",
};

/** The eleven bins, in the app's order (Catalog.swift). Demo sizes are made up but typical. */
export const BINS = [
  { id: "caches", name: "App caches", short: "Caches", nick: "Crumbs", safety: "safe", demo: 3.7e9 },
  { id: "logs", name: "Logs", short: "Logs", nick: "Old diaries", safety: "safe", demo: 412e6 },
  { id: "xcode", name: "Xcode", short: "Xcode", nick: "Builder's rubble", safety: "safe", demo: 18.6e9 },
  { id: "packages", name: "Package caches", short: "Packages", nick: "The warehouse", safety: "safe", demo: 6.2e9 },
  { id: "aitools", name: "AI tools", short: "AI tools", nick: "Old radios", safety: "safe", demo: 2.0e9 },
  { id: "projects", name: "Old projects", short: "Projects", nick: "Round the back", safety: "review", demo: 4.8e9 },
  { id: "leftovers", name: "Moved out", short: "Moved out", nick: "The cupboards", safety: "review", demo: 2.1e9 },
  { id: "downloads", name: "Old downloads", short: "Downloads", nick: "The porch pile", safety: "review", demo: 2.9e9 },
  { id: "bigfiles", name: "Big old files", short: "Big files", nick: "Big lumps", safety: "review", demo: 11.4e9 },
  { id: "backups", name: "Backups and archives", short: "Backups", nick: "The attic", safety: "review", demo: 24.1e9 },
  { id: "trash", name: "Trash", short: "Trash", nick: "The skip", safety: "caution", demo: 1.3e9 },
];

/** What each one is, for the page only (kept apart so the street's first load doesn't carry it). */
export const BIN_PLAIN = {
  caches: "Temporary files apps keep to load faster, in ~/Library/Caches. Apps rebuild them when needed. macOS's and iCloud's own are left alone.",
  logs: "Diagnostic logs apps write in ~/Library/Logs. Only useful when you're chasing a crash.",
  xcode: "DerivedData, device support files and simulator caches. Xcode rebuilds or downloads them again when it needs them.",
  packages: "Copies your developer tools already downloaded once: npm, pnpm, Yarn, Bun, pip, Cargo, Gradle, CocoaPods, Homebrew. They fetch them again on the next install.",
  aitools: "Claude Code builds it has stopped using: never the one you're on, the newest, or one a session is still running on. And the caches VS Code, Cursor, Windsurf, Antigravity and Claude keep in Application Support. Their settings, sign-ins, extensions and chats are left alone.",
  projects: "Build and dependency folders (node_modules, .build, target and the like) in projects you haven't worked on for 90 days (you can change that). Each is only listed when the file that makes it again sits beside it. He looks in your code folders, like ~/Developer, never your whole home folder.",
  leftovers: "What apps that aren't installed any more left in your Library. Exact bundle id matches only, and only when nothing on your Mac could still own it. Anything unsure isn't listed. Caches and logs can go together; an app's data you tick one thing at a time. An app on a disk that isn't plugged in can look like it's gone, so look first.",
  downloads: "Things in Downloads you haven't touched in 90 days (you can change that). Installers, zips, forgotten PDFs. Your call, so have a look.",
  bigfiles: "Files over 500 MB you haven't changed in a year, in Movies, Documents and Desktop. And whole downloaded AI models that size, however new (Hugging Face, LM Studio, Ollama). Could be treasure, so look first.",
  backups: "Xcode archives and old iPhone or iPad backups. Might be the only copy, so keep any you still need.",
  trash: "What's already in your Trash. Emptying it is the only thing Bin Man deletes for good, and it asks first, separately.",
};

export const SAFETY_LABEL = { safe: "Safe to bin", review: "Have a look first", caution: "Already in the Trash" };

export const STEPS = [
  { n: 1, title: "He looks", sprite: "look",
    text: "He walks the street and measures each bin: names, sizes and dates. He never opens your files. The fuller the folder, the fuller the bin." },
  { n: 2, title: "You tick", sprite: "tick",
    text: "Tick what you agree with and it goes out on the kerb as a bag. Nothing has moved yet. Untick it and it comes straight back in." },
  { n: 3, title: "The lorry comes", sprite: "collect",
    text: "Press Collect (it asks first) and everything on the kerb goes to the Trash. Changed your mind? Put it back, as long as it's still in the Trash." },
];

export const PROMISES = [
  { title: "The Trash, and you can put it back", text: "Collecting moves things to the Trash with macOS's own Move to Trash, and writes down where each one came from, so \"Put it back\" can return it while it's still in the Trash, never over anything that's appeared there since. Emptying the Trash is a separate button that asks again. It's the only thing Bin Man deletes for good." },
  { title: "Nothing without a tick", text: "He suggests. You tick. Nothing goes on the kerb that you didn't tick, and nothing leaves the kerb until you collect. Bin day asks first unless you tell it otherwise." },
  { title: "Only what he can move", text: "Everything is checked before it's offered: he only suggests what you can actually move. Things that belong to the system are counted in one quiet line, not listed. If anything stays on the kerb after a collection, he says why and what would help." },
  { title: "A keep list", text: "\"Keep this, stop suggesting it\" on anything, and he never shows it to you again, never puts it out, and head office can't suggest it either." },
  { title: "Private places are off limits", text: "SSH and GPG keys, cloud credentials, keychains, iCloud Drive, Mail, Messages, Calendars, Contacts, browser profiles, password managers, Photos and Music libraries are never looked into, in one place in the code, for everything. Sizes leave them out, and a folder with something private inside is refused whole: never listed for binning, dropped, suggested or collected." },
  { title: "Your home folder, and one exception", text: "He only touches things inside your home folder, never follows a link out of it, and refuses anything whose path has changed since it went on the kerb. The one exception: a whole app in an Applications folder, when you drop it on him (or choose it yourself) to uninstall. It still only goes to the Trash, and you can put it back while it's there. Nothing else outside your home folder can be touched, and head office can't start an uninstall." },
];

/** Uninstalling (0.13.0): release-notes/0.13.0.md, docs/ARCHITECTURE.md (Uninstalling an app), UninstallCard.swift, Voice.Uninstall. */
export const UNINSTALL = {
  heading: "Finished with an app? Drop it on him.",
  lede: "Drag an app from Applications onto his street, or choose Uninstall an App… from the File menu. He shows you the app and what it's left lying about, and tells you straight what stays.",
  beats: [
    { title: "Matched by its identifier",
      text: "He finds what the app left in your Library by its identifier, not by guessing at names. Anything that only might be the app's is shown unticked, marked \"might be this app's\"." },
    { title: "Your data stays unless you say",
      text: "Its caches, logs, saved state and preferences are ticked. Its data, what you made or set up in it, stays unticked behind one switch: \"Also remove its data\". Anything shared with your other apps, and any password manager's or browser's private data, is left alone." },
    { title: "It all comes back together",
      text: "The app and its bits go on the kerb as one group, in a crate at the end of his street, and to the Trash together with the next collection. Put it back from Hauls and the lot goes back where it was, as long as it's still in the Trash." },
    { title: "He says when he can't",
      text: "He won't touch Apple's own apps or one you've kept, an open app has to quit first (he only ever asks it nicely), and when he can't move something, he says why." },
  ],
  appStore: "App Store apps: most need an administrator's password to move, and he can't ask for one. For those he clears what you tick from your Library (its caches, logs and the like) and shows you the app in Finder to drag to the Trash yourself. Until you do, it stays installed and starts fresh.",
};

/** The weigh-in (0.14.0): docs/ARCHITECTURE.md (The weigh-in), Voice.WeighIn. The panel's sizes are made up. */
export const WEIGH_IN = {
  heading: "What's eating my disk?",
  lede: "Click the free-space gauge, or press ⌘D, and he puts your home folder on the scales: biggest lumps first, and click one to look inside. No Claude needed.",
  points: [
    "He tells you where the space went. He won't tell you what to bin: nothing is suggested, and nothing moves until you say.",
    "Private places (your mail, messages, keys, browser profiles, Photos, iCloud Drive and the rest) are never looked in, so they're not measured.",
    "Sizes are \"up to\": copies that share their storage count in full.",
    "It's kept in memory until you quit or weigh again. Never saved, never sent anywhere.",
  ],
  rows: [["Library", "182.4 GB", 100], ["Movies", "64.2 GB", 35], ["Developer", "41.7 GB", 23], ["Downloads", "18.3 GB", 10], ["Documents", "9.6 GB", 5]],
  line: "That's 316.2 GB on the scales, and 182.4 GB of it's Library.",
};

export const BIN_DAY = {
  points: [
    "Pick a day and a time in Settings, like real bin day. Thursday at 9 in the morning, unless you choose another.",
    "The evening before, a notification: \"Bin day tomorrow. Anything to put out?\"",
    "On the day he asks before collecting. Or, if you turn it on, he collects by himself and tells you what went.",
    "The menu bar shows free space, what's on the kerb, the next bin day, the last haul and memory pressure.",
  ],
};

/** Memory (0.12.0): MemoryViews.swift, Voice.Memory, docs/ARCHITECTURE.md (Memory), release-notes/0.12.0.md. */
export const MEMORY = {
  heading: "Memory's tight? He'll show you who's hogging it.",
  lede: "Most Mac cleaners sell you a button that makes your Mac slower. He tells you the truth and shows you what to close.",
  beats: [
    { title: "Pressure, not percent",
      text: "A word and a colour in the toolbar: normal, tight or critical, the same signal macOS and Activity Monitor use. Memory that looks full is fine: your Mac keeps spare memory busy with cached files and hands it back the moment it's needed." },
    { title: "Who's using it",
      text: "Click it for your open apps, biggest first, each with its helper processes counted in one total, so a browser with forty helpers is one row. When memory's tight, he points out the ones worth a look and says why." },
    { title: "A polite Quit",
      text: "Quit asks an app to close the normal way, so it can ask you about saving. Force Quit is only offered, after you confirm it, for an app that was asked and didn't go." },
  ],
  quiet: "When pressure's normal he has nothing to say about it. If it turns tight while his window's open, he mentions it once. A notification for critical pressure is in Settings, off unless you turn it on.",
  wont: "What he won't do: there's no \"free up RAM\" button, and there never will be. macOS uses spare memory as cache on purpose, and clearing it out makes a Mac slower. He never quits anything by himself.",
};

export const HEAD_OFFICE = {
  needs: "Optional. Needs Claude Code installed and signed in on your Mac (run claude in Terminal once). It uses your own Claude account and plan. Bin Man never asks for an API key.",
  sent: [
    "A short note: free and total disk space, and each bin's name, size, item count and rating.",
    "What you type, and the question behind any button you press.",
    "Names, paths, sizes and dates from the read-only tools head office uses, all inside your home folder. Sizes leave out private places, and say how many were left out.",
    "Only if you ask what uninstalling an app would remove: that app's name, identifier, version, location and size, and what in your Library would go with it.",
    "Bin Man's checks on any suggestion (paths, sizes, and why anything was turned down).",
    "Only if you ask about memory: memory pressure and where it's going, and your open apps' names, sizes and how long they've been open.",
  ],
  notSent: [
    "What's inside your files. Ever.",
    "Anything in the private places listed above.",
    "Your keep list's paths or your settings.",
    "Your apps' memory, unless you ask head office about memory.",
    "Anything at all when you're not using the chat.",
  ],
  can: "Head office can look (names, sizes, dates), suggest, and explain what uninstalling an app would include. It can't delete, move, open or change anything, it can't start an uninstall or quit an app, and it can't change your settings, your keep list or the kerb. A suggestion arrives as a card: you untick what you disagree with and press \"Put on the kerb\".",
};

export const INSTALL = [
  { title: "Download Bin Man", text: "Press the download button. You get a file called Bin-Man.dmg in your Downloads folder." },
  { title: "Open it and drag him in", text: "Double-click Bin-Man.dmg. A window opens: drag Bin Man onto the Applications folder. Then you can eject the disk image (the eject button next to it in Finder's sidebar)." },
  { title: "Open Bin Man", text: "Open Applications and double-click Bin Man. He's signed by the developer and checked by Apple (notarized), so macOS opens him normally. If macOS asks whether you're sure about an app downloaded from the internet, choose Open." },
  { title: "Say yes to the folder questions, or don't", text: "The first time he looks, macOS asks whether Bin Man may access your Downloads, Documents and Desktop folders. Downloads is for old installers; Documents and Desktop are for very big files you haven't touched in a year, and for any project folders you keep in Documents. Say no and those bins stay empty; everything else works." },
  { title: "Full Disk Access, if you like (optional)", text: "macOS guards a few places behind Full Disk Access. Switching it on lets him do four more things: look in the Trash, find old iPhone backups, weigh other apps' containers and your Music library, and remove an app's containers when you uninstall it. System Settings, Privacy & Security, Full Disk Access, then switch on Bin Man. Without it everything else works: he tells you where he couldn't look, and shows an app's containers as guarded, with a button to the right page of System Settings." },
];

export const FAQ = [
  { q: "Is it safe?",
    a: "He only suggests things from places junk is known to collect, rates every bin (safe to bin, or have a look first), and only offers what you can actually move. A folder with something private inside is refused whole. Nothing moves until you tick it and collect, and collecting moves things to the Trash, so you can put them back while they're still there. He works inside your home folder; the one exception is a whole app in an Applications folder that you drop on him (or choose) to uninstall, which goes to the Trash the same way. Private places like your keys, Mail, Photos and iCloud Drive are never looked into. And he never quits an app unless you press a button that asks it to." },
  { q: "What does it send, and where?",
    a: "Bin Man reads names, sizes and dates, and never opens your files to look inside. The few small files it does read are the Info.plists of your apps and plug-ins and your launch agents (to tell what's installed, for Moved out and uninstalling), an app's signature when you uninstall it, and each simulator's device.plist when you run the weigh-in. It also reads how much memory your open apps are using. The weigh-in is kept in memory until you quit or weigh again, and never sent anywhere. Apart from a daily check for updates on GitHub, it sends nothing anywhere unless you use the optional head office chat, which goes through your own Claude Code sign-in to Anthropic. The chat only sees your apps' memory if you ask it about memory. The privacy page lists exactly what that chat sends." },
  { q: "Why does macOS ask about my Downloads, Documents and Desktop?",
    a: "macOS protects those folders and asks you before any app looks in them. He looks in Downloads for old installers, and in Documents and Desktop for very big files you haven't touched in a year (and for project folders, if you keep any in Documents). Say no and those bins stay empty; everything else works." },
  { q: "Do I need Claude?",
    a: "No. The street, the bins, the kerb, collecting, putting back, uninstalling apps, the weigh-in, bin day and the memory panel all work without it. Head office is an extra for people who already have Claude Code: it can look around further and suggest cleanups for you to approve." },
  { q: "Can it uninstall apps?",
    a: "Yes. Drop an app from your Applications folder onto him, or choose Uninstall an App… from the File menu. He lists the app and what it left in your Library, matched by the app's identifier. Its caches, logs, saved state and preferences are ticked; its data (what you made or set up in it) stays unless you switch on \"Also remove its data\", and anything that only might be the app's is left unticked. Things shared with your other apps, and a password manager's or browser's private data, are left alone. The lot goes on the kerb as one group, moves to the Trash together with the next collection, and can be put back together while it's still in the Trash. He won't uninstall Apple's own apps, and an open app has to quit first. Most App Store apps need an administrator's password to move, which he can't ask for: for those he clears what you tick from your Library and shows you the app in Finder, to drag to the Trash yourself." },
  { q: "What are Old projects?",
    a: "One of his amber bins: build and dependency folders in projects you haven't worked on for 90 days (30, 90, 180 days or a year, in Settings). A folder is only listed when the file that makes it again sits right beside it: node_modules beside package.json, .build beside Package.swift, target beside Cargo.toml and so on, so one command brings it back. He looks only in the usual code folders that exist, like ~/Developer, ~/Projects and ~/Code, plus any you add in Settings; never your whole home folder. It's amber, have a look first, because getting a folder back takes a command and often the internet. \"Keep this project\" and he leaves it alone." },
  { q: "What's in Moved out?",
    a: "What apps that aren't installed any more left in your Library, grouped by app. Only exact bundle id matches, only when nothing installed, running, plugged in or known to macOS could own it, and only when nothing of its maker's has changed for 60 days. Anything unsure isn't listed. \"Select all crumbs\" takes caches, logs, saved windows and HTTP storage; an app's data is ticked one thing at a time. It's all checked again at collection. An app on a disk that isn't plugged in can look like it's gone, so have a look before you tick." },
  { q: "What's eating my disk?",
    a: "Click the free-space gauge, or press ⌘D, and he weighs your home folder and shows the biggest lumps first. No Claude needed. It says where the space went, not what to bin. Private places are never looked in, links aren't followed, other disks aren't looked at and nothing kept in the cloud is downloaded. Copies that share storage count in full, so totals are \"up to\"." },
  { q: "What did 0.14.0 fix?",
    a: "Two things, both there since the first release, 0.10.0. Privacy: asking the chat how big a folder was could add up what was inside private places too: your mail, say, in the total for your Library. Bin Man listed those folders on your Mac to do it, which he'd said he never did. Names and contents from inside them weren't sent to Claude. Totals and counts that included them were, and so, at times, was the name, size and date of a private file sitting in an ordinary folder (a .netrc or a keychain file). Since 0.13.0, the date of a file inside a Photos library could also be given as a project's last activity, if you kept one inside the project. Now private places are left out, and the chat is told when they are. Safety: a folder with something private inside it, such as a Photos library in a Downloads folder, or the folder that holds Chrome's profile, could be put out and collected: by a tick, a drop, a chat card you put on the kerb, or a bin day set to collect by itself. Now he refuses the whole folder, and looks again before the lorry takes anything and before the Trash is emptied. If you're not sure, check the Trash and Hauls: anything still in the Trash can be put back. If the Trash has been emptied since, it's gone." },
  { q: "Does it free up RAM?",
    a: "No, on purpose. macOS keeps spare memory busy as cache and hands it back the moment an app needs it, so clearing it out only makes your Mac slower while it fills up again. Instead, Bin Man shows memory pressure, the same signal Activity Monitor uses, and which open apps are using the most. When pressure is tight, quitting something you've finished with is the real fix, and he shows you which apps are worth a look." },
  { q: "Will it quit my apps?",
    a: "Only when you press Quit on a named app in the Memory panel. Quit asks the app to close the normal way, so it can ask you about saving first. Force Quit is separate: it's only offered for an app that was asked and didn't go, and you confirm it first. He never quits anything by himself, and head office can't quit anything at all." },
  { q: "Does the chat cost anything?",
    a: "It uses your Claude Code plan, the same as using Claude Code in Terminal. Each answer is capped so a runaway can't happen." },
  { q: "Where did the space go after collecting?",
    a: "To the Trash. The space comes back when the Trash is emptied, by you in Finder or with the Trash bin's own Empty button." },
  { q: "How do I uninstall Bin Man?",
    a: "Quit Bin Man and drag it from Applications to the Trash (he won't uninstall himself). To remove everything it kept too, delete the folder ~/Library/Application Support/BinMan and the file ~/Library/Preferences/uk.co.stevenmckinnon.binman.plist." },
  { q: "Is it free?",
    a: "Yes. Free, with no account, no subscription and no ads. The code is open source under the MIT licence, on GitHub." },
  { q: "Does it update itself?",
    a: "Yes. When a new version comes out, Bin Man offers to install it. Updates come from the project's GitHub releases and are signed, so only genuine updates install." },
  { q: "Which Macs does it run on?",
    a: MACS },
];

export const NOT_FOUND = {
  title: "Nothing here.",
  line: "Nothing here. Even I can't find it, and I've looked in worse.",
};
