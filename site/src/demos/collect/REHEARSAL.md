# Rehearsal: tick and collect

Gold: `table-edit` (kept: one window inset by one gutter, a list edited in place, the total it feeds rolling a beat after the edit, Roll and Count for the changing figures). Changed: the window is Bin Man's dark window (look in `../binman.css`, values sampled from `docs/screenshots` and `build/ui-smoke`), the street strip is the site's port of the app's pixel art (`src/street/`), the list is the Xcode bin's rows (kit `Row`), the bottom bar is the kerb bar. Reset borrowed from `subscriptions` and `story`: a real button (Put it back) is the cause.

Layout: wide 1072 × 676, the window at a 36px gutter top, left and bottom, running off the right through its chat pane (filler). Compact 358 × 372: a redesign for the phone column, not a squeeze: the window at 16px, its main column exactly the visible width so the chat pane begins at the stage edge; no bin labels or header, one-line rows, a four-bin strip, one-line speech.

Beats: 1 three rows ticked, a bag on the kerb for each, the kerb total rolls 4.12 → 6.43 → 7.91 GB, his line (Voice.putOut) … 2 Collect now, the app's own confirmation ("Collect 3 items (7.91 GB)?", Move to Trash) … 3 the lorry's real round (LorryRoute, 3.6 s) takes the bags, the three rows leave and the row below closes up, the bar settles on "Hauled to the Trash: 7.91 GB" … 4 payoff, his line (Voice.collected), Put it back waiting … 5 Put it back: the rows return unticked, his line (Voice.putBack). Loop about 15.5 s.

Poster: the three rows ticked, three bags at the Xcode bin's kerb, "On the kerb: 3 items · 7.91 GB", Collect now ready, his "Bagged and on the kerb." (`public/demos/collect-*.webp`).

Captured (scratchpad `stageshow-work/shots/collect/`): poster-wide.png, poster-390.png, loop-1280.png, loop-390.png, final-1280.png, final-390.png, states-wide.png, states-390.png, beat-lorry.png (150 ms), beat-putback.png (80 ms); page shots in `../page/` at 1280 and 390, light, dark and reduced. Gold still: `gold/table-edit.png`.

Film: `--gate` passes on the wide loop, the 390 loop and `--states`. Lines fixed along the way: `framing` (compact first cropped through the sky: top cut, then narrower than tall; recomposed), `uneven padding` (labels row, list), `clipped glyph` (the crab on the sheet), the kerb text clipped inside a Swap (now States, which holds the largest), `uneven padding` on the compact sheet. The street SVG carries `data-snap`: it is pixel art drawn in whole cells at 30 frames a second, as the app draws it, so its steps are intended, not a jump to fix.

Review (fresh eye, from frames): the cursor rested on "Collection: Thursday 9:00" after Put it back (beat-putback 0.8 to 2.2 s) → now moves off at once; the bubble overlapped the confirmation sheet → hidden while the sheet is up; the kerb text cut "7.91 G" mid-loop → States; compact speech hung off the right edge → bubble hangs leftwards with its tail on the right; the bin bags were hidden by his claws → he stands a step off the bin while bags are out.

Assumptions: kerb items each show as one bag (the app sizes bags by bytes per bin); the bar's "Hauled to the Trash" wording is the site's own street demo's, not the app's bar (which says "Clear kerb…" beside Put it back); the confirmation is drawn as a macOS 26 alert sheet.

Unresolved: during the hauled hold the list is one row over the app's empty bands for about 5 s (true to the app, but quiet). Mid-crossfade the kerb bar dips for a frame or two (States' crossfade).

Not checked: Safari and Firefox (Chrome only); a real phone (touch never matters here: nothing is interactive but Pause); fonts other than macOS's (the stage asks for the system font, so Windows shows Segoe UI).

0.12.0: the toolbar now carries the memory gauge (`MemoryGauge` in `../parts.jsx`: a chip, a green dot and "Memory", as the app shows it by default); the phone layout drops the title beside it, which no longer fits in the visible crop. Refilmed: `--gate` passes at 1280 and 390; posters rephotographed.

0.13.0: nine bins on the street, and Projects in the labels. `--gate` passes at 1280 and 390, loop and `--states`; captures had sampling gaps; posters rephotographed.

0.14.0: ten bins on the street (Moved out after Projects). Refilmed: `--gate` passes on the loop at 1280 and 390 (also "inconclusive": sampling gaps).
