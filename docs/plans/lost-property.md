# Lost property: the character, sold separately

Status: plan. Written 1 December 2026 for the workers building it. Nothing here is released.

## The idea

Bin Man finds things on the round. Some of them he wears.

Today he has exactly one thing to wear: a Santa hat, which turns up by itself at Christmas
(`PixelCrab.Hat`, `EnvironmentValues.santaHat`, `BinManModel.wearsHat`). This plan turns that one
hat into a peg board of **lost property**: hats, and later vests and other bits, that he can put on.

Three ways a thing ends up on his pegs:

1. **Earned.** Several shelf trophies are already wearable objects: the traffic cone, the hard hat,
   the brass bin lid, the rubber duck. Earn the trophy, and he can wear it. Free, always.
2. **Seasonal.** The Santa hat stays exactly as it is: automatic, free, at Christmas. More dates can
   follow (a pumpkin, a party hat on the anniversary of his first haul).
3. **Left on the kerb.** A *box* is a small themed set (three or four things). Boxes are how the
   character is sold.

## How it is sold: the honesty box

Recommended, and the only model this plan builds towards: **an honesty box.**

Everything in a box is in the app, drawn and wearable by anyone. Next to each box is an honesty
box: "Put something in if you like it." It opens a web page where you can pay. Nothing is locked,
nothing is checked, nobody is tracked. If you tell him you've paid, he tips his hat, and a small
"Paid up" ticket goes on the peg board. That is all the app ever knows, and it never leaves the Mac.

Why this and not locked packs:

- The repo is MIT and the art is in it. A lock would be theatre; anyone can build without it.
- No accounts, no licence server, no receipts to validate, no refunds logic, no analytics. The
  privacy promise stays word for word true.
- Safety is never a paid feature. Nothing about cleaning, keeping or putting back changes.
- It is in character. He is not a shop.

The alternative, for the owner to choose instead if income matters more: **signed boxes**. A box is
a file bought from a storefront, signed with an Ed25519 key, dropped onto the window and verified
offline against a public key in the app. The art would have to live outside the public repo. It is
real work (a storefront account, key handling, support) and it is not built here. The data model
below does not rule it out: an item's `source` can grow a case.

**Owner decisions, none of which block the build:**

- Honesty box or signed boxes.
- Where the money goes (Ko-fi, Buy Me a Coffee, GitHub Sponsors, Lemon Squeezy, Stripe link). Until
  a URL exists, the honesty box does not appear at all (`HonestyBox.url == nil` hides it).
- Suggested amount and wording.
- Whether the character art stays under MIT or gets its own licence going forward.

## What gets built now (stage 1)

A worker builds this on the branch it is given. It ships nothing and adds no payment link.

### Model (BinManCore, pure and tested)

- `Kit` (or a better name in his voice): an item he can wear. Stable string id, name, one line in
  his voice about where he found it, a `slot` (start with `.hat`; design so `.vest` can follow), and
  a `source`: `.earned(Trophy)`, `.seasonal`, `.box(BoxID)`.
- `Box`: id, name, one line, its items.
- `Wardrobe` rules: what is available given the earned trophies and the date; what he is wearing.
  The choice persists the same way other small preferences do (find how `AppSettings` stores things;
  it must respect `--data-dir` isolation via `AppPaths`).
- **Christmas wins by default, and can be turned down.** If the user has never chosen anything, the
  Santa hat still appears at Christmas exactly as today. If they chose a hat, they get their hat. A
  "Whatever he likes" choice restores the automatic behaviour. Existing behaviour and its tests must
  not change for someone who never opens the peg board.
- The app icon in the Dock never wears anything (that rule exists today; keep it).

### Drawing

- Generalise `PixelCrab.Hat` from "Santa, tall or small" to "which hat, tall or small". Every hat
  needs both sizes, because small pictures of him (menu bar, 24 × 16) have no headroom. Study how the
  Santa hat is drawn, where it sits on the eye stalk, how it bobs, and `maxLift`.
- Same palette discipline as the rest of him: the `Tone` enum, a handful of new tones at most,
  readable at menu bar size, no anti-aliasing, 8 frames a second.
- Every mood and pose must still read with a hat on: radio aerial, clipboard, music notes, the
  Bin Run poses (run, jump, faceplant). Check the ones that use the rows above his head.

### Stage 1 items

Earned (free):

- Traffic cone (trophy `oneGig`), worn as a hat.
- Hard hat (`rubble`).
- Brass bin lid (`tenGigs`), worn like a shield-boss hat, or balanced flat.
- Rubber duck (`clearOut`), sitting on his head.

Seasonal: Santa hat, unchanged.

One box, as the worked example of something sold: **"A box from the seaside"**: a knotted hankie, a
bucket hat, a pirate tricorn. Pick different ones if they draw better at this size; three that are
unmistakable beat four that are muddy. Use British names and his voice (see `Voice.swift` for how he
talks: short, dry, never salesy).

### Where it lives in the app

- The shelf (`Character/ShelfView.swift`) is where trophies are. The peg board belongs with it: a row
  of pegs, each with the thing hanging on it; locked earned items show as an empty peg with the
  trophy's name as the hint, the way unearned trophies are shown today. Clicking a hat puts it on
  him, right there, so the change is seen at once. Clicking it again takes it off.
- Keyboard and VoiceOver work: each peg is a button with a label ("Traffic cone. Wearing it." /
  "Hard hat. Not found yet: put out 5 GB from the Xcode bin in one go.").
- Earning a wearable trophy mentions it once in the existing trophy toast ("He can wear that.").
- No new window, no new Settings pane, no nagging. Nothing appears on the street unprompted.
- `HonestyBox.url` is `nil`. With `nil`, there is no honesty box, no "Paid up", no link anywhere.
  Write the view so that giving it a URL is a one-line change, and cover both states in tests.

### Proof

- `swift build` and the full `swift test` pass. New tests cover the wardrobe rules (availability by
  trophy and date, the Christmas default and its override, persistence, isolation under
  `--data-dir`), and that every item has both hat sizes.
- A contact sheet: extend `CharacterRender` (it already has `--render-hats`) to write one PNG with
  every item on him at full size and at menu bar size, on light and dark. Save it as
  `docs/plans/lost-property-sheet.png`. Look at it and redraw until each hat is recognisable at both
  sizes. This picture is how the work gets judged.
- A second PNG of the shelf with the peg board, light and dark, if the render tool can do views.
- The UI smoke test needs the screen and the owner is asleep: do not run `scripts/ui-smoke.sh`.

## Later stages (not now)

- Vests: his hi-vis in other colours, a Christmas jumper, a kagoul.
- Cousins: other crabs who cover his round on some days.
- Sounds: an 8-bit lorry beep, a bin lid, his whistle. Off by default.
- The honesty box page on the site, once there is somewhere for the money to go.
- A box each season, announced in the release notes in his voice.

## Notes from the build

Stage 1 is built on `after-0.14.4` (uncommitted). Pictures: `lost-property-sheet.png` (every hat
on him, every mood that uses the rows above his head, Bin Run's poses, the menu bar at real size and
×6, light and dark, plus the duck's lag and the poked cone frame by frame) and
`lost-property-shelf.png` (the shelf with the pegs, light over dark). Rebuild them with
`.build/debug/BinMan --data-dir <tmp> --render-lost-property out.png` and `--render-pegs out.png`.

Where it differs from the brief, and why:

- The seaside box is a **castle bucket, a starfish and a pirate hat**. The knotted hankie was a
  white blob on a light menu bar and cat's ears on a dark one; a bucket hat reads as any hat; a
  beach ball came out as a flag. The castle bucket (battlements and a door, worn upside down) and
  the starfish read at 24 × 16 on both. The pirate hat needed a gold trim to show on a dark bar.
- Names: `Kit` (one thing he wears), `KitBox`, `LostProperty` (the rules, in place of `Wardrobe`),
  `Wearing` (`.whateverHeLikes`, `.nothing`, `.kit(id)`), saved in `CharacterState.wearing` as a
  plain string. Nil means never chosen, which is the old behaviour exactly.
- The hats' pixels live in BinManCore (`HatArt`), as rows of characters, so a test can prove every
  item has both sizes and fits the rows above his eye. The Santa hat was moved onto the same rows;
  `--render-hats` and `--render-christmas` are byte-for-byte what they were before.
- Seven new tones (orange, yellow, brass, blue, a hat-black and two shades), all in the hat layer.
- The shelf is 650 pt wide, not 580: the second row of nine trophies was already cut off at
  both ends before any of this.

What I'd do next:

1. Look at it live: the peg board in the Shelf popover, the glance up when a hat goes on, the
   duck's bob at 8 frames a second, VoiceOver on the pegs and Full Keyboard Access. None of that
   was seen on a screen.
2. The brass bin lid is the weakest at menu-bar size (a gold smudge with a dark dot). Try it once
   more next to the trophy sprite, or tilt it.
3. Decide the honesty box (URL, wording). Showing it is one line, `HonestyBox.url`; "I have" and
   the "Paid up" ticket are built and tested but have never been on screen. The plan's hat-tip on
   paying isn't drawn.
4. A line from him when something goes on (only when you did it, never by himself), and the gull:
   at the moment it only steals the Santa hat; with anything else on, the hat simply isn't drawn
   while the gull sits there.
5. Vests (the slot is there: `KitSlot`), then the next box.
