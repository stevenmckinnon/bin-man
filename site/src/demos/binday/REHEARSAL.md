# Rehearsal: bin day

Gold: `corner-chip` for the idea (one live fact at the product's own corner) with the notification-over-a-desktop layout (`references/framing.md`) and `panel-annotation`'s anchored panel; the banner keeps a system surface's size and has its own entrance and exit (`dynamic-island`'s rules). Changed to Bin Man: his crab as a white template image in the menu bar, his window left open on the desktop (title bar, street, labels, the Xcode bin's header), his notification (Voice.binDayReminder: "Bin day tomorrow at 9:00 / Kerb's got 3 things, 7.91 GB on it. Last call for anything else.") with the app icon, and the menu bar glance from MenuBarView.swift (his line, Free space, On the kerb, Bin day, Last haul, Scan, Collect now, Open Bin Man).

Layout: wide 550 × 364: the top of a screen filling the stage (dusk wallpaper, menu bar), the window at a 44px gutter off the right and bottom, the banner and the glance at the same gutter from the top and right. Compact 358 × 290: the whole window at 28px, centred under the menu bar; banner and glance at the window's width; three glance rows.

Beats: 1 the banner slides in from the screen's edge … 2 it goes back out to the right, as banners time out; the pointer goes to the crab … 3 payoff: the glance opens; the pointer rests by Collect now … 4 a click on the desktop closes it. Loop about 9 s.

Poster: the glance open over the window (`public/demos/binday-*.webp`).

Captured (`stageshow-work/shots/binday/`): states-1280.png, states-390.png, poster-wide.png, poster-390.png, final-1280.png, final-390.png. Gold still: `gold/corner-chip.png`.

Film: `--gate` passes on both widths and `--states`. Fixed: a desktop with nothing on it but the banner (bland, an empty corner) → his window on the desktop; overlays at 10 and 16px from the edge where the gutter is 44 (`framing`); a phone window narrower than tall; translucent banner and glance showing the window through them (`onion skin` in spirit) → opaque materials; uneven insets in the compact title bar.

Review (fresh eye): the banner is narrower than macOS's 344 pt on the phone (302) so it keeps the gutter: a deliberate compromise; the wallpaper is a plain dusk gradient, not a real macOS wallpaper.

Not checked: Safari, Firefox, a real phone.

0.12.0: the toolbar now carries the memory gauge (`MemoryGauge` in `../parts.jsx`: a chip, a green dot and "Memory", as the app shows it by default); the wide glance has the real glance's memory row (dot, Normal, Details…); the phone glance keeps its three rows, as it already left out the last haul. Refilmed: `--gate` passes at 1280 and 390; posters rephotographed.

0.13.0: nine bins on the street, and Projects in the labels. The seventh label was cut by the crop at 1280 (`framing`, the gate failed): labels past the crop left out; 390 passes; 1280 was re-gated after that fix and passes; captures had sampling gaps; posters rephotographed.

0.14.0: ten bins on the street (Moved out after Projects). Refilmed: `--gate` passes on the loop at 1280 and 390 (also "inconclusive": sampling gaps).
