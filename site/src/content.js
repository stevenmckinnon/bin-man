// Every word on the site that isn't the crab talking, in one place. The build reads this file too, for the
// structured data and the sitemap, so the page and its metadata can't drift apart.
//
// Facts here are checked against the app's README.md, PRIVACY.md, docs/ARCHITECTURE.md, Catalog.swift and
// Preferences.swift. Anything that depends on the app and not the site is listed in site/README.md.

import { SITE_URL, REPO, DOWNLOAD_URL, MACS } from "./config.js";

export { SITE_URL, REPO, DOWNLOAD_URL };

export const TITLE = "Bin Man: a bin man for your Mac";
export const DESCRIPTION =
  "A free Mac app with a hermit crab in a hi-vis vest who finds the clutter that's safe to delete: app caches, old logs, Xcode's leftovers, forgotten downloads. You tick what goes, and it only ever goes to the Trash. He's honest about memory too, and shows you what's using it.";

export const HERO = {
  kicker: "Free for macOS 14 and later",
  headline: "A bin man for your Mac.",
  lede:
    "Bin Man finds the clutter on your Mac that's safe to delete: app caches, old logs, Xcode's leftovers, package caches and forgotten downloads. You tick what goes. Collection only ever moves things to the Trash, so anything can be put back. And when memory gets tight, he tells you straight what's using it.",
};

/** The eight bins, in the app's order (Catalog.swift). Demo sizes are made up but typical. */
export const BINS = [
  { id: "caches", name: "App caches", short: "Caches", nick: "Crumbs", safety: "safe", demo: 3.7e9,
    plain: "Temporary files apps keep to load faster, in ~/Library/Caches. Apps rebuild them when needed. macOS's and iCloud's own are left alone.",
    quip: "Crumbs, basically. Apps drop 'em, apps make more. Bin away." },
  { id: "logs", name: "Logs", short: "Logs", nick: "Old diaries", safety: "safe", demo: 412e6,
    plain: "Diagnostic logs apps write in ~/Library/Logs. Only useful when you're chasing a crash.",
    quip: "Old diaries. Nobody reads 'em unless something's gone wrong." },
  { id: "xcode", name: "Xcode", short: "Xcode", nick: "Builder's rubble", safety: "safe", demo: 18.6e9,
    plain: "DerivedData, device support files and simulator caches. Xcode rebuilds or downloads them again when it needs them.",
    quip: "Builder's rubble and spare phone parts. Grows back faster than weeds." },
  { id: "packages", name: "Package caches", short: "Packages", nick: "The warehouse", safety: "safe", demo: 6.2e9,
    plain: "Copies your developer tools already downloaded once: npm, pnpm, Yarn, Bun, pip, Cargo, Gradle, CocoaPods, Homebrew. They fetch them again on the next install.",
    quip: "A warehouse of packages you've already downloaded once. They'll fetch 'em again." },
  { id: "downloads", name: "Old downloads", short: "Downloads", nick: "The porch pile", safety: "review", demo: 2.9e9,
    plain: "Things in Downloads you haven't touched in 90 days (you can change that). Installers, zips, forgotten PDFs. Your call, so have a look.",
    quip: "The porch pile. Installers, zips, that PDF you swore you'd read." },
  { id: "bigfiles", name: "Big old files", short: "Big files", nick: "Big lumps", safety: "review", demo: 11.4e9,
    plain: "Files over 500 MB you haven't changed in a year, in Movies, Documents and Desktop. Could be treasure, so look first.",
    quip: "Big lumps nobody's touched in a year. Could be treasure, could be an hour of screen recording." },
  { id: "backups", name: "Backups and archives", short: "Backups", nick: "The attic", safety: "review", demo: 24.1e9,
    plain: "Xcode archives and old iPhone or iPad backups. Might be the only copy, so keep any you still need.",
    quip: "The attic. Might be the only copy, so have a proper look." },
  { id: "trash", name: "Trash", short: "Trash", nick: "The skip", safety: "caution", demo: 1.3e9,
    plain: "What's already in your Trash. Emptying it is the only thing Bin Man deletes for good, and it asks first, separately.",
    quip: "Already in the skip. Empty it and it's gone for good. No take-backs." },
];

export const SAFETY_LABEL = { safe: "Safe to bin", review: "Have a look first", caution: "Already in the Trash" };

export const STEPS = [
  { n: 1, title: "He looks", sprite: "look",
    text: "He walks the street and measures each bin: names, sizes and dates only. He never opens a file. The fuller the folder, the fuller the bin." },
  { n: 2, title: "You tick", sprite: "tick",
    text: "Tick what you agree with and it goes out on the kerb as a bag. Nothing has moved yet. Untick it and it comes straight back in." },
  { n: 3, title: "The lorry comes", sprite: "collect",
    text: "Press Collect (it asks first) and everything on the kerb goes to the Trash. Changed your mind? Put it back, as long as it's still in the Trash." },
];

export const PROMISES = [
  { title: "The Trash, and only the Trash", text: "Collecting moves things to the Trash with macOS's own Move to Trash. Emptying the Trash is a separate button that asks again. It's the only thing Bin Man deletes for good." },
  { title: "Put it back", text: "Every collection is written down: what went and where it came from. \"Put it back\" returns it to where it was, and never overwrites anything that's appeared there since." },
  { title: "Nothing without a tick", text: "He suggests. You tick. Nothing goes on the kerb that you didn't tick, and nothing leaves the kerb until you collect. Bin day asks first unless you tell it otherwise." },
  { title: "A keep list", text: "\"Keep this, stop suggesting it\" on anything, and he never shows it to you again, never puts it out, and head office can't suggest it either." },
  { title: "Private places are off limits", text: "SSH and GPG keys, cloud credentials, keychains, iCloud Drive, Mail, Messages, Calendars, Contacts, browser profiles, password managers, Photos and Music libraries are never looked into, in one place in the code, for everything." },
  { title: "Inside your home folder only", text: "He only touches things inside your home folder, never follows a link out of it, and refuses anything whose path has changed since it went on the kerb." },
];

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
    "Names, paths, sizes and dates from the read-only tools head office uses, all inside your home folder.",
    "Bin Man's checks on any suggestion (paths, sizes, and why anything was turned down).",
    "Only if you ask about memory: memory pressure and where it's going, and your open apps' names, sizes and how long they've been open.",
  ],
  notSent: [
    "What's inside any file. Ever.",
    "Anything in the private places listed above.",
    "Your keep list's paths or your settings.",
    "Your apps' memory, unless you ask head office about memory.",
    "Anything at all when you're not using the chat.",
  ],
  can: "Head office can look (names, sizes, dates) and suggest. It can't delete, move, open or change anything, it can't quit an app, and it can't change your settings, your keep list or the kerb. A suggestion arrives as a card: you untick what you disagree with and press \"Put on the kerb\".",
};

export const INSTALL = [
  { title: "Download Bin Man", text: "Press the download button. You get a file called Bin-Man.dmg in your Downloads folder." },
  { title: "Open it and drag him in", text: "Double-click Bin-Man.dmg. A window opens: drag Bin Man onto the Applications folder. Then you can eject the disk image (the eject button next to it in Finder's sidebar)." },
  { title: "Open Bin Man", text: "Open Applications and double-click Bin Man. He's signed by the developer and checked by Apple (notarized), so macOS opens him normally. If macOS asks whether you're sure about an app downloaded from the internet, choose Open." },
  { title: "Say yes to the folder questions, or don't", text: "The first time he looks, macOS asks whether Bin Man may access your Downloads, Documents and Desktop folders. Downloads is for old installers; Documents and Desktop are only for very big files you haven't touched in a year. Say no and those bins stay empty; everything else works." },
  { title: "Full Disk Access, if you like (optional)", text: "macOS keeps the Trash and iPhone backups behind Full Disk Access. To let him see those two bins: System Settings, Privacy & Security, Full Disk Access, then switch on Bin Man. Without it, he simply tells you he couldn't look." },
];

export const FAQ = [
  { q: "Is it safe?",
    a: "He only suggests things from places junk is known to collect, rates every bin (safe to bin, or have a look first), and nothing moves until you tick it and collect. Collecting moves things to the Trash, so you can put them back. Private places like your keys, Mail, Photos and iCloud Drive are never looked into. And he never quits an app unless you press its Quit button." },
  { q: "What does it send, and where?",
    a: "Bin Man reads names, sizes and dates of files, never what's inside them, and how much memory your open apps are using. Apart from a daily check for updates on GitHub, it sends nothing anywhere unless you use the optional head office chat, which goes through your own Claude Code sign-in to Anthropic. The chat only sees your apps' memory if you ask it about memory. The privacy page lists exactly what that chat sends." },
  { q: "Why does macOS ask about my Downloads, Documents and Desktop?",
    a: "macOS protects those folders and asks you before any app looks in them. He looks in Downloads for old installers, and in Documents and Desktop only for very big files you haven't touched in a year. Say no and those bins stay empty; everything else works." },
  { q: "Do I need Claude?",
    a: "No. The street, the bins, the kerb, collecting, putting back, bin day and the memory panel all work without it. Head office is an extra for people who already have Claude Code: it can look around further and suggest cleanups for you to approve." },
  { q: "Does it free up RAM?",
    a: "No, on purpose. macOS keeps spare memory busy as cache and hands it back the moment an app needs it, so clearing it out only makes your Mac slower while it fills up again. Instead, Bin Man shows memory pressure, the same signal Activity Monitor uses, and which open apps are using the most. When pressure is tight, quitting something you've finished with is the real fix, and he shows you which apps are worth a look." },
  { q: "Will it quit my apps?",
    a: "Only when you press Quit on a named app in the Memory panel. Quit asks the app to close the normal way, so it can ask you about saving first. Force Quit is separate: it's only offered for an app that was asked and didn't go, and you confirm it first. He never quits anything by himself, and head office can't quit anything at all." },
  { q: "Does the chat cost anything?",
    a: "It uses your Claude Code plan, the same as using Claude Code in Terminal. Each answer is capped so a runaway can't happen." },
  { q: "Where did the space go after collecting?",
    a: "To the Trash. The space comes back when the Trash is emptied, by you in Finder or with the Trash bin's own Empty button." },
  { q: "How do I uninstall it?",
    a: "Quit Bin Man and drag it from Applications to the Trash. To remove everything it kept too, delete the folder ~/Library/Application Support/BinMan and the file ~/Library/Preferences/uk.co.stevenmckinnon.binman.plist." },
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
