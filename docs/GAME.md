# Bin Run: the specification

Bin Run is the easter egg in Bin Man: the street turns into an endless runner. He scuttles along the road, the street scrolls past, and things come at him to hop, duck or leave alone. This document is the exact specification, written so the game can be ported (to JavaScript for the website, say) and give **the identical game**: the same seed and the same key presses produce the same course, the same score and the same state, tick for tick.

The source of truth is `Sources/BinManCore/BinRun.swift` (the simulation, pure and tested) and `Tests/BinManCoreTests/BinRunTests.swift` (which asserts the test vectors below). Drawing lives in `Sources/BinMan/Game/` and is not part of what must match exactly, but section 9 describes it closely enough to look the same.

Contents: 1 units, 2 constants, 3 state, 4 the tick, 5 hit boxes, 6 the course generator, 7 score, 8 input, 9 drawing and feel, 10 his lines, 11 test vectors, 12 porting notes, appendix: sprites.

## 1. Units and coordinates

- **Time** runs in ticks, **120 a second**. Nothing in the simulation looks at a clock.
- **Space** is in units: **1,200 units to a grid cell** (`U = 1200`). At 120 ticks a second, one cell a second is 10 units a tick.
- **Everything is integer arithmetic.** No floating point anywhere in the simulation. Division is integer division and every dividend in the game is non-negative, so "truncate" and "floor" agree (in JavaScript use `Math.floor(a / b)`).
- **x** runs along the street to the right, from 0 at the start of the run. He is always at `x = distance` (his sprite's left edge).
- **y** is height above the road, up positive. His `y` is the height of his feet. An obstacle's `y` is the height of its sprite's bottom.

## 2. Constants

| Name | Value (units, ticks) | Meaning |
|---|---|---|
| `ticksPerSecond` | 120 | |
| `U` | 1200 | units per cell |
| `startSpeed` | 800 | units/tick (80 cells/s) |
| `maxSpeed` | 1900 | units/tick (190 cells/s) |
| `rampDistance` | 12000 | +1 unit/tick of speed per 12,000 units (10 cells) covered |
| `jumpVelocity` | 1500 | units/tick up (150 cells/s) |
| `gravity` | 43 | units/tick² (516 cells/s²) |
| `holdGravity` | 22 | units/tick² while jump is held on the way up (264 cells/s²) |
| `maxHoldTicks` | 18 | the hold counts for at most 18 ticks (0.15 s) |
| `fastFallGravity` | 129 | extra units/tick² while down is held in the air |
| `bufferTicks` | 12 | a jump press is remembered this long |
| `coyoteTicks` | 9 | set when he walks off a bin (see 8) |
| `landTolerance` | 1200 | may come down onto a bin top from up to 1 cell below it |
| `firstObstacle` | 288000 | 240 cells: the first obstacle's left edge |
| `lookahead` | 768000 | 640 cells: the course is laid out this far ahead of him |
| `behind` | 144000 | 120 cells: things this far behind him are forgotten |
| `gapTicks` | 64 | minimum gap: this many ticks of travel… |
| `gapBase` | 28800 | …plus 24 cells |
| `gapExtraTicks` | 48 | random extra gap: up to this many ticks of travel |
| `highGullClearance` | 30 | ticks of travel of extra room before and after a high gull |
| `catWake` | 312000 | 260 cells: the cat starts walking when she's this close |
| `catSpeed` | 300 | units/tick (30 cells/s) towards him |
| `pickupOneIn` | 3 | one placement in three may get a floating bag |
| `pickupAltitude` | 22800 | 19 cells: bottom of a floating bag |
| `distancePerMB` | 6000 | 5 cells = 1 MB of score |
| `bagMB` | 25 | a bag is worth 25 MB |
| `milestoneMB` | 1000 | a milestone every 1,000 MB (1 GB) |

What these give (derived, not constants): a tap jump (pressed and released at once) peaks at 21.2 cells and lasts 69 ticks; a press held one tick, 21.8 cells, 70 ticks; held 9 ticks, 26.3 cells, 78 ticks; held 18 ticks or more, 30.7 cells, 85 ticks (0.71 s). Full speed is reached after 11,000 cells, at tick 10,385 (86.5 s), with 2,200 MB on the clock. 1 GB comes up at 48.6 s, 2 GB at 81.1 s (with no bags).

## 3. State

| Field | Start | |
|---|---|---|
| `tick` | 0 | ticks played |
| `distance` | 0 | units |
| `speed` | `speed(0)` = 800 | units/tick, recomputed each tick |
| `y`, `vy` | 0, 0 | his feet's height, vertical speed (up positive) |
| `grounded` | true | on the road or a bin top |
| `onPlatform` | false | on a bin top, not the road |
| `ducking` | false | |
| `holding`, `holdTicks` | false, 0 | the jump is still being held on the way up |
| `bufferLeft`, `coyoteLeft` | 0, 0 | grace timers |
| `crashed` | false | once true, nothing changes again |
| `crashedInto` | none | the obstacle he hit |
| `bags`, `milestones` | 0, 0 | |
| `obstacles` | [] | in the order they were placed (this order matters, see 4.5) |
| `pickups` | [] | floating bags, in placement order |
| `rng` | `seed` | 32-bit generator state |
| `nextX` | 288000 | where the next obstacle's left edge goes |
| `spawned`, `pickupsSpawned` | 0, 0 | ids for the next obstacle and bag |

`speed(d) = min(maxSpeed, startSpeed + floor(max(0, d) / rampDistance))`.

A new run sets these and then runs the generator once (6.1), so the course already reaches 640 cells ahead before the first tick.

## 4. The tick

`step(input)` advances one tick. `input` has three booleans: `jumpPressed` (jump went down since the last tick), `jumpHeld` (jump is held at the end of the tick), `downHeld`. It returns a list of events (for sound and effects only). In this exact order:

0. If `crashed`: return, changing nothing (not even `tick`).
1. **Remember the press.** If `jumpPressed`: `bufferLeft = 12`.
2. **Jump.** If `bufferLeft > 0` and (`grounded` or `coyoteLeft > 0`): `vy = 1500`, `grounded = false`, `onPlatform = false`, `holding = true`, `holdTicks = 0`, `bufferLeft = 0`, `coyoteLeft = 0`. Event `jumped`. (Ducking doesn't stop a jump.)
3. **Along the street.** `speed = speed(distance)`; `distance += speed`. Then every obstacle of kind `cat` (in list order) with `x - distance < catWake` moves: `x -= catSpeed`. Then run the generator (6.1).
4. **Up and down.** Let `previousY = y`.
   - If `grounded` and `onPlatform` and `supportTop(y, 0) != y`: he's walked off the end. `grounded = false`, `onPlatform = false`, `vy = 0`, `coyoteLeft = 9`.
   - If not `grounded`:
     - `holding = holding && jumpHeld && vy > 0 && holdTicks < 18`.
     - If `holding`: `vy -= 22`, `holdTicks += 1`. Otherwise `vy -= 43`.
     - If `downHeld`: `vy -= 129`.
     - `y += vy`.
     - `top = supportTop(previousY, 1200)`. If `vy <= 0` and `y <= top`: land. `y = top`, `vy = 0`, `grounded = true`, `onPlatform = (top > 0)`, `holding = false`, `coyoteLeft = 0`. Event `landed`.
   - `ducking = grounded && downHeld`.
5. **A hit.** His box (5.1) against each obstacle's box (5.2), in list order; the first that overlaps: `crashed = true`, `crashedInto = it`. Event `hit(kind)`.
6. **Bags.** If not crashed: each pickup, in order, not yet collected, whose box overlaps his: `collected = true`, `bags += 1`. Event `bag`.
7. **Milestones.** `reached = floor(score / 1000)`. If `reached > milestones`: `milestones = reached`. Event `milestone(reached)`.
8. **Tidy up.** Remove obstacles whose `right < distance - behind` (`right = x + width·U`), and pickups whose `x + 7·U < distance - behind`, keeping the rest in order. If `bufferLeft > 0`, `bufferLeft -= 1`. If `coyoteLeft > 0`, `coyoteLeft -= 1`. `tick += 1`.

`supportTop(fromY, tolerance)`: the highest thing he could be standing on. Start with `best = 0` (the road). For each obstacle whose kind is a platform (bin, doubleBin, overflowBin), with box `b`: if his feet span `[distance + 6U, distance + 18U)` overlaps `[b.x0, b.x1)` (that is `feet0 < b.x1 && b.x0 < feet1`) and `fromY + tolerance >= b.y1`, then `best = max(best, b.y1)`. Return `best`.

So bins hold his weight: come down on a bin top and he runs along it, then drops off the end. Hitting a bin's side (or anything else) ends the run.

## 5. Hit boxes

Boxes are half-open, `[x0, x1) × [y0, y1)` in units. Two boxes overlap when `a.x0 < b.x1 && b.x0 < a.x1 && a.y0 < b.y1 && b.y0 < a.y1`. Touching edges don't count. Every box is smaller than its sprite: the game forgives near misses.

### 5.1 Him

His sprite is 24 × 16 cells. Boxes are in cells relative to his sprite's left edge (`distance`) and his feet (`y`):

| Pose | x0 | x1 | y0 | y1 |
|---|---|---|---|---|
| standing, running, in the air | 5 | 19 | 1 | 11 |
| ducking (`ducking` is true) | 3 | 21 | 1 | 7 |
| feet, for standing on things | 6 | 18 | | |

`box = [distance + x0·U, distance + x1·U) × [y + y0·U, y + y1·U)`.

### 5.2 Obstacles

In cells, relative to the sprite's bottom-left corner (`x`, `y`). `altitude` is where the sprite's bottom sits (so `y = altitude·U`, fixed for life). `box = [x + x0·U, x + x1·U) × [y + y0·U, y + y1·U)`.

| Kind (index) | Sprite w × h | altitude | box x0, y0, x1, y1 | platform | unlock (cells) | weight |
|---|---|---|---|---|---|---|
| `bin` (0) | 12 × 14 | 0 | 1, 0, 11, 13 | yes | 0 | 6 |
| `bag` (1) | 7 × 7 | 0 | 1, 0, 6, 5 | no | 0 | 4 |
| `cone` (2) | 7 × 11 | 0 | 1, 0, 6, 9 | no | 500 | 4 |
| `doubleBin` (3) | 25 × 14 | 0 | 1, 0, 24, 13 | yes | 1200 | 3 |
| `gullLow` (4) | 12 × 7 | 9 | 2, 1, 10, 5 | no | 2000 | 3 |
| `cat` (5) | 11 × 7 | 0 | 1, 0, 10, 5 | no | 3000 | 2 |
| `overflowBin` (6) | 12 × 18 | 0 | 1, 0, 11, 17 | yes | 4000 | 3 |
| `gullHigh` (7) | 12 × 7 | 22 | 2, 1, 10, 5 | no | 5500 | 2 |

A floating bag (pickup) is 7 × 8 with its box the whole sprite: `[x, x + 7U) × [y, y + 8U)`, `y = 22800`.

What the boxes mean in play: standing he's 11 cells tall, ducking 7. A low gull's box starts 10 cells up: duck under it (or jump it). A high gull's starts 23 cells up: he runs underneath, but any jump that gets his feet above 12 cells hits it, so leave it alone. A bin's top is 13 cells up, an overflowing bin's 17.

## 6. The course generator

### 6.1 Laying out the course

`generate()`: while `nextX < distance + lookahead`, place one obstacle (6.3). It runs once when the run is created and once per tick in step 3. (A test can hand in a fixed course instead; then nothing is ever generated.)

### 6.2 The random numbers: mulberry32

`rng` is an unsigned 32-bit integer, starting at the seed. Each call:

```
rng = (rng + 0x6D2B79F5) mod 2^32
t = rng
t = (t XOR (t >>> 15)) * (t OR 1)          mod 2^32
t = t XOR ((t + (t XOR (t >>> 7)) * (t OR 61)) mod 2^32)
return t XOR (t >>> 14)                    (as unsigned 32-bit)
```

All multiplications wrap at 32 bits (JavaScript: `Math.imul`, then `>>> 0`). `roll(n) = next() mod n`. For seed 1 the first three values are 2693262067, 11749833, 2265367787.

### 6.3 Placing one obstacle

Always draw exactly four numbers, in this order, whatever happens next:

```
kindRoll    = roll(2^30)
gapRoll     = roll(2^30)
pickupRoll  = roll(2^30)
variantRoll = roll(4)          (cosmetic: the bin's colour)
```

Then:

1. `at = nextX`, `cells = floor(at / U)`.
2. **Kind.** The very first obstacle (`spawned == 0`) is always a `bin`. Otherwise take the kinds whose `unlock <= cells`, in index order; `total` = the sum of their weights; `r = kindRoll mod total`; walk the list subtracting weights until `r < weight`: that's the kind.
3. **Placement** (`placement(kind, at, gapRoll)`), with `v = speed(at)` and `w` the kind's sprite width:
   - `x = at`; for a `gullHigh`, `x += v × 30`.
   - `start = x`; for a `cat`, `start = x + floor(catSpeed × catWake / (v + catSpeed))` (she'll walk that far by the time they meet).
   - `met = x + w × U` (the right edge of where he meets it).
   - `gap = v × 64 + 28800 + (gapRoll mod (v × 48 + 1))`; for a `gullHigh`, `gap += v × 30`.
   - `next = met + gap`; for a `cat`, `next = max(next, start + w × U + 4 × U)`.
4. Append the obstacle: `kind`, `x = start`, `y = altitude × U`, `id = spawned`, `variant = variantRoll`. `spawned += 1`.
5. **A bag?** If `pickupRoll mod 3 == 0` and `gap >= v × (64 + 12) + 28800` (the random extra made it a long gap): append a pickup at `x = met + floor((next - met) / 2) - 7 × U / 2` (that is, `- 4200`), `y = 22800`, `id = pickupsSpawned`. `pickupsSpawned += 1`.
6. `nextX = next`.

Why the gaps are fair: the speed when he reaches an obstacle is known exactly when it's placed (speed depends on distance, not time), so each gap is sized for the speed he'll be doing there. The tests prove it two ways: every pair of kinds at the tightest gap (`gapRoll = 0`) at speeds from 800 to 1900 in steps of 200 (and 1900 itself) can be cleared, and 12 whole courses of 150 seconds (past full speed) can be played without a hit, both by a player that decides only 20 times a second.

## 7. Score

`score = floor(distance / 6000) + 25 × bags` (in MB). Shown as `"N MB"` below 1,000, otherwise `"W.FF GB"` where `h = floor(score / 10)`, `W = floor(h / 100)`, `FF = h mod 100` with a leading zero (so 1049 is "1.04 GB", 12345 is "12.34 GB"; it truncates, never rounds). His best is the highest score of any finished run.

## 8. Input

Keys and clicks, as the app reads them:

| Input | Playing | Paused | Over |
|---|---|---|---|
| Space, Up arrow, mouse button | jump (held: higher) | carry on (Space) | again (Space) |
| Down arrow | duck; in the air, fall fast | | |
| P | pause | carry on | |
| Esc | pause | leave | leave |
| Return, keypad Enter | | carry on | again |

Key repeats are ignored. The window losing focus, being minimised or covered pauses the game.

**From events to ticks.** Each tick's input is built from what happened since the last tick: `jumpPressed` is true if jump went down at any point (even if it came back up in the same tick); `jumpHeld` and `downHeld` are the state at the end. Several jump sources (Space, Up, the mouse) count as one: jump is held while any of them is down, and a press only counts when none was down before. The test vectors write inputs as a timeline of `(tick, action)` where action is `jumpDown`, `jumpUp`, `downDown` or `downUp`; for each tick, apply that tick's actions in order: `jumpDown` sets pressed and held, `jumpUp` clears held, `downDown`/`downUp` set and clear down.

**Variable jump.** While jump is held on the way up, gravity is 22 instead of 43, for at most 18 ticks. Letting go (or reaching the top, or 18 ticks) ends the hold for good for that jump.

**Input buffer.** A press is honoured on any of the 12 ticks starting with the tick it came in: pressed in the air up to 10 ticks before the tick he lands, he jumps on the tick after landing (the first tick he can).

**Coyote time.** Walking off the end of a bin sets `coyoteLeft = 9` at the end of step 4; it counts down at the end of the tick. A press on any of the next 8 ticks still jumps (from wherever he's fallen to).

**Ducking** is just holding Down while on the ground (road or bin top). In the air Down adds 129 to gravity each tick.

## 9. Drawing and feel (not part of the exact match)

The simulation is the game; this is how Bin Man draws it, so a port looks the same.

**Loop.** A fixed-timestep clock (`BinRunClock`) turns elapsed time into whole ticks, keeping the remainder, and never catches up more than 0.25 s at once (a stalled window doesn't teleport him). Frames are drawn at up to 60 a second while playing (none while paused or on the card). Positions are smoothed between the last two ticks (`alpha` = remainder / tick length) for distance and height. A key press first runs the ticks owed up to that moment, so the press lands on the right tick.

**The grid.** The street's own grid: a cell is 4 pt (3 pt when the street is narrower than 700 pt), `cols = max(40, ceil(width / cell))`, `rows = floor(236 / cell)` (the scene is 236 pt tall). Rows of the street (from `StreetLayout`): `kerbRow = rows - 14`, `paveTop = kerbRow - 12`, `wallTop = kerbRow - 24`. The road line he runs on is `groundRow = rows - 3`. His sprite's left edge is at column `crabLeft = max(2, floor(cols / 4) - 12)`. A point at course position `X` is drawn at column `crabLeft + floor((X - distance) / U)`; something at height `Y` with sprite height `h` has its top row at `groundRow - floor(Y / U) - h`. His sprite is drawn with its top at `groundRow - 16 - round(y / U)`.

**Layers, back to front.** Sky; far rooftops (scrolling at a fifth of the speed: `skylineScroll = distance / U × 0.2`, none with Reduce Motion); garden wall, pavement and road (scrolling 1:1, with the wall's piers every 40 cells and paving joints every 10, the road's dashes every 14); evening dimming blended into those colours; lamp posts every 72 cells along the course (glowing after dark); the lorry at a milestone; floating bags; obstacles; dust; him; weather (rain, snow, leaves, blossom; none with Reduce Motion); the score; his opening line in the street's speech bubble (first 3 s, typed at 0.022 s a character); a white flash on a hit.

**Outlines.** Every obstacle gets a dark outline (#1C171A) half a cell wide all round each block, drawn before its colours; floating bags get a cream one (#FFF8E7) so they show against a night sky. He has his usual dark outline.

**Sky.** The run starts in the real time of day's phase (5–8 dawn, 8–17 day, 17–20 dusk, otherwise night) and moves on one phase per milestone in the order day → dusk → night → dawn → day. Each phase is drawn as the street draws these hours: day 11:00, dusk 18:40, night 22:00, dawn 6:30. Today's season, occasion and weather (the almanac) carry over.

**The lorry.** On each milestone it drives through behind him, along the far side of the road (its top row at `kerbRow - 17`), left to right, in 3.2 s, with a two-tone honk.

**Him.** Running: legs stride in two steps, one step per 10 cells covered, fists pumping, determined brows. Jumping (going up): claws in the air, mouth open. Falling: claws out. Ducking: flat, legs splayed, eyes down on the shell. Landing: squashed down a row for 0.08 s, with four specks of dust kicked out from his feet (they fly for 0.35 s). Hit: knocked back 6 cells and flipped onto his back with a little hop over 0.45 s, legs kicking, x for eyes, stars; the world stops; the card comes up 1.1 s after the hit.

**Reduce Motion.** The game still plays. No screen shake (otherwise ±1 cell for 0.25 s on a hit), no white flash, no rooftop parallax, no weather; gulls hold their wings still and the bags don't bob.

**The score.** Top right, left of the sun or moon: the score in his ink colour (#24252B by day, #FFF8E7 at dusk and night), and his best before this run (`"HI " + label`, a little lighter) six cells to its left. After dark a strip of #0B1030 at 85% sits behind them. Letters are 3 × 5 pixels, one cell each, four cells apart:

```
0 XXX X.X X.X X.X XXX    1 .X. XX. .X. .X. XXX    2 XXX ..X XXX X.. XXX    3 XXX ..X .XX ..X XXX
4 X.X X.X XXX ..X ..X    5 XXX X.. XXX ..X XXX    6 XXX X.. XXX X.X XXX    7 XXX ..X .X. .X. .X.
8 XXX X.X XXX X.X XXX    9 XXX X.X XXX ..X XXX    . ... ... ... ... .X.    space: blank
M X.X XXX XXX X.X X.X    G XXX X.. X.X X.X XXX    B XX. X.X XX. X.X XX.    H X.X X.X XXX X.X X.X
I XXX .X. .X. .X. XXX
```

(each glyph's five rows, top to bottom).

**The cards.** Paused and game over, in the street's style: cream paper (#FFF8E7), a 2 pt ink outline with nipped corners, monospaced text. Game over: a title ("New best!" or "Ouch"), his line, "Hauled X   Best Y", a trophy if one was earned, and the buttons "Again" (Space) and "Back to work" (Esc).

**Sound** (all through the app's chiptune synthesizer, quiet, none when sounds are off): `hop` (a quick upward blip), `land` (a soft tick), `grab` (two bright notes), `bump` (a thud and a sad slide), `honk` (the lorry's two-tone horn) and `best` (a little climb and a held note, for a new best or a trophy). Recipes are in `Sources/BinManCore/Chiptune.swift`.

**Trophies.** "Trainers" for a best of at least 2,000 MB; "Sticking plaster" for running into the very first thing on the course (obstacle id 0). Both are kept in his record with the date first earned.

## 10. His lines

Every variant, as in `Voice.Game` (`Sources/BinManCore/Voice.swift`). `{score}` is the score label.

- **Starting:** "Right. Twenty years of dodging bins. Watch this." / "Hold my clipboard. I've been practising." / "Stand back. Bin day reflexes, these." / "Gloves on, laces tied. Well, I've no laces. Let's go." / "Bins in the road? Leave it to me." / "One lap of the street. How hard can it be?"
- **The hint** (a look round that found nothing, once a session): "Nothing to bin. Press space if you're bored." / "Spotless. Press space if you fancy a run." / "Not a crumb. Bored? Press space."
- **Refused, the lorry's out:** "Not while the lorry's out. Work first, games after." / "Busy, sorry. Real bins first." / "Hang on, I'm on the clock. After this."
- **Refused, the welcome:** "Let's get introduced first. Games after."
- **Refused, a question's open:** "Answer the question first. Then we'll play." / "One thing at a time. That question's waiting."
- **Over, the very first thing:** "The very first bin. Twenty years, and the very first bin." / "Straight into it. Don't tell head office." / "That bin wasn't there yesterday. I'm sure of it." / "Ow. Right on the lid. Again?"
- **Over, dreadful** (under 500 MB): "{score}. The bins are winning." / "Ow. {score}. That one came out of nowhere." / "{score}. My shell's had worse. Not much worse." / "{score}. Warm-up lap, that. Doesn't count."
- **Over, decent:** "{score}. Not bad for a crab with a bad back." / "{score} hauled. The seagulls are taking notes." / "{score}. Proper effort, that." / "{score}. I'll feel that in my legs tomorrow. All ten of them."
- **Over, a new best** (beats the old best and is at least 500 MB): "{score}! New best. I'm framing that." / "{score}. Best I've ever done. Don't tell the lorry." / "{score}! Personal best. Twenty years in the making." / "New record: {score}. Somebody fetch a rosette."
- **The pause card:** "Having a breather."

He never says the same line twice in a row for the same remark (the app's `say`), picking at random among the others.

## 11. Test vectors

Each vector: a seed, a timeline of actions (section 8), and checkpoints. At a checkpoint `T`, after calling `step` for each tick `0 … T-1` with that tick's input (it does nothing once crashed), the state must have this `tick`, `score` and `stateHash`.

**`stateHash`** is FNV-1a over 32-bit words: start with `h = 2166136261`; for each integer `v` in order, `h = (h XOR (v mod 2^32)) × 16777619 mod 2^32` (JavaScript: `h = Math.imul(h ^ v, 16777619) >>> 0`, which takes `v`'s low 32 bits, negatives included). The integers, in order:

```
tick, distance, speed, y, vy, flags, holdTicks, bufferLeft, coyoteLeft, score, bags, milestones,
rng, nextX, spawned, pickupsSpawned, obstacles.length,
  for each obstacle in order: kind index, x, y, id, variant
pickups.length,
  for each pickup in order: x, y, id, collected (1 or 0)
```

where `flags = grounded·1 + ducking·2 + crashed·4 + holding·8 + onPlatform·16`.

**A: no input, seed 1.** He runs into the first bin (obstacle id 0) at tick 329.

| at | tick | score | crashed | hash |
|---|---|---|---|---|
| 120 | 120 | 16 | no | 0x0186c93d |
| 600 | 329 | 44 | yes | 0xcf7063ba |
| 1200 | 329 | 44 | yes | 0xcf7063ba |

**B: a clean half minute, seed 20261127.**

```
(318, jumpDown), (324, jumpUp), (462, jumpDown), (468, jumpUp), (594, jumpDown), (600, jumpUp),
(750, jumpDown), (756, jumpUp), (870, jumpDown), (876, jumpUp), (990, jumpDown), (996, jumpUp),
(1104, jumpDown), (1110, jumpUp), (1212, jumpDown), (1218, jumpUp), (1362, jumpDown), (1368, jumpUp),
(1470, jumpDown), (1476, jumpUp), (1572, jumpDown), (1578, jumpUp), (1692, jumpDown), (1698, jumpUp),
(1806, jumpDown), (1812, jumpUp), (1932, jumpDown), (1938, jumpUp), (2046, jumpDown), (2052, jumpUp),
(2178, jumpDown), (2184, jumpUp), (2310, jumpDown), (2316, jumpUp), (2454, jumpDown), (2460, jumpUp),
(2580, jumpDown), (2586, jumpUp), (2718, downDown), (2748, downUp), (2862, jumpDown), (2868, jumpUp),
(2964, jumpDown), (2970, jumpUp), (3108, jumpDown), (3114, jumpUp), (3216, jumpDown), (3222, jumpUp),
(3372, jumpDown), (3378, jumpUp), (3540, jumpDown), (3546, jumpUp)
```

| at | tick | score | crashed | hash |
|---|---|---|---|---|
| 600 | 600 | 81 | no | 0xf91a6f34 |
| 1200 | 1200 | 168 | no | 0x0d89139c |
| 2400 | 2400 | 354 | no | 0x442cc44b |
| 3600 | 3600 | 559 | no | 0x63b86570 |

**C: buffer, hold, fast fall and duck, seed 45477 (0xB1A5).** Ducks, taps, a held jump with a fast fall and a press in the air (buffered), clears the first bin with a held jump, then runs into the second obstacle (id 1, a bin) at tick 463.

```
(5, downDown), (40, downUp), (60, jumpDown), (66, jumpUp), (100, jumpDown), (118, downDown),
(125, jumpDown), (126, jumpUp), (130, jumpUp), (140, downUp), (200, jumpDown), (201, jumpUp),
(209, jumpDown), (230, jumpUp), (300, jumpDown), (318, jumpUp), (330, downDown), (338, downUp),
(420, downDown), (520, downUp)
```

| at | tick | score | crashed | hash |
|---|---|---|---|---|
| 150 | 150 | 20 | no | 0xf54f2056 |
| 300 | 300 | 40 | no | 0x287505e4 |
| 450 | 450 | 61 | no | 0x9665c145 |
| 900 | 463 | 62 | yes | 0x04e0be50 |

(Note in C that `(125, jumpDown)` and `(126, jumpUp)` come while the held jump from tick 100 is still in the air, and `(130, jumpUp)` arrives after jump is already up: an up with nothing held changes nothing.)

`BINRUN_VECTORS=1 swift test --filter BinRunVectorMaker` prints fresh vectors if the rules ever change on purpose; update the tests and this section together.

## 12. Porting notes

- **Integers only.** Keep every simulation value an integer. JavaScript numbers are exact integers up to 2^53; the largest values here (distance after hours of play) stay far below that. Never use `Math.random`, `Math.sin` or any float in the simulation.
- **32-bit where it says so.** The generator and the hash are 32-bit unsigned: `Math.imul` for the multiplies, `>>> 0` after XORs, `>>>` (not `>>`) for shifts. `next() mod n` on the unsigned result.
- **Order is part of the game.** Obstacles and pickups stay in placement order; removal keeps the order. The first overlapping obstacle (in that order) is what he hit. The cat moves before the generator runs, and the generator runs before the vertical step.
- **The generator runs inside a tick**, after he moves, and once at creation. A port that generates lazily (when something comes on screen) will draw the four numbers at different times and diverge.
- **Four rolls per obstacle, always,** even for the first (always a bin) and whether or not a bag is placed.
- **Speed comes from distance, not time,** and is worked out before he moves each tick (from the distance at the start of the tick).
- **Pressed and held are separate.** A press and release between two ticks is still a jump (a short one: `jumpHeld` is already false on its first tick, so it peaks at 21.2 cells).
- **The landing test uses the height before the tick** (`previousY`) with a one-cell tolerance, so coming down onto a bin lands on it even if this tick's step would have taken his feet just below the top.
- **A crashed state is frozen,** including `tick`. A port's checkpoint loop must still call `step` for every tick up to the checkpoint.
- **Drawing is free to differ** in detail, but keep the column mapping (9) so what's drawn lines up with the boxes; the boxes are what decide a hit.

## Appendix: sprites

Printed from the drawing code by `BinMan --print-game-sprites` (each obstacle as `BinRunScene.drawObstacle` draws it at variant 0 with Reduce Motion's still frames, the floating bag as `drawPickup`, his poses as `PixelCrab` draws them without the outline). One letter per cell, `.` for nothing; colours in the palette at the end (`@n%` is opacity). Bins come in four colours (variant 0–3: green #3F9A52/#2E7A3F/#55B869, orange #E09A2B/#B87A1C/#F2B550, blue #3A6FD8/#2A55A8/#6E9BF0, red #C9483F/#99302A/#E8705F for body/shade/lid); a double bin is two bins one cell apart, the second in the next colour. Animated details: gulls alternate wings up and down at 7 frames a second; the walking cat alternates its legs at 10 a second (sitting, still, while she's further off than `catWake`); an overflowing bin has two flies; floating bags bob ±1 row and twinkle. Source: `Sources/BinMan/Game/BinRunScene.swift` and `Sources/BinMan/CrabView.swift`.

```
bin (12 × 14, variant 0):
    .....aa.......
    .bbbbbbbbbb...
    bbbbbbbbbbbb..
    .cbcccccccc...
    .abaaaaaaaa...
    .ccccccccaa...
    .ccccccccaa...
    ..ccccccaa....
    ..ccccccaa....
    ..ccccccaa....
    ..ccccccaa....
    ...aaaaaa.....
    ..dd....dd....
    ..dd....dd....
bag (7 × 7, variant 0):
    .e...e...
    ..fff....
    .eeeee...
    eieegge..
    eiggeee..
    eeeeehe..
    .eeeee...
cone (7 × 11, variant 0):
    ...j.....
    ...j.....
    ..jjl....
    ..kkl....
    ..jjl....
    ..jjl....
    .jjjlj...
    .kkklk...
    .jjjlj...
    mmmmmmm..
    lllllll..
doubleBin (25 × 14, variant 0):
    .....aa...........nn.......
    .bbbbbbbbbb...oooooooooo...
    bbbbbbbbbbbb.oooooooooooo..
    .cbcccccccc...popppppppp...
    .abaaaaaaaa...nonnnnnnnn...
    .ccccccccaa...ppppppppnn...
    .ccccccccaa...ppppppppnn...
    ..ccccccaa.....ppppppnn....
    ..ccccccaa.....ppppppnn....
    ..ccccccaa.....ppppppnn....
    ..ccccccaa.....ppppppnn....
    ...aaaaaa.......nnnnnn.....
    ..dd....dd.....dd....dd....
    ..dd....dd.....dd....dd....
gullLow (12 × 7, variant 0):
    .......tt.....
    .qqq..ttt.....
    .qrq.tttt.....
    sqqqqqqqqqtt..
    ...qqqqqqqqt..
    ....qqqqq.....
    ..............
cat (11 × 7, variant 0):
    .u.u......u..
    uvuu.....uu..
    uuuuuwuwuw...
    ...uuuuuuu...
    ...uuuuuuu...
    ...u....u....
    ...u....u....
overflowBin (12 × 18, variant 0):
    .xxzx.xzx.....
    .xyxxxxyxx....
    .xyxxxxxxx....
    xxxxxxxxxxxx..
    xxxxxxxxxxxx..
    .bbbbbbbbbb...
    bbbbbbbbbbbb..
    .cbcccccccc...
    .abaaaaaaaa...
    .ccccccccaa...
    .ccccccccaa...
    ..ccccccaa....
    ..ccccccaa....
    ..ccccccaa....
    ..ccccccaa....
    ...aaaaaa.....
    ..dd....dd....
    ..dd....dd....
gullHigh (12 × 7, variant 0):
    .......tt.....
    .qqq..ttt.....
    .qrq.tttt.....
    sqqqqqqqqqtt..
    ...qqqqqqqqt..
    ....qqqqq.....
    ..............
pickup (7 × 8, plus its glint above):
    ......A.
    .....AAA
    .x...xA.
    ..zzz...
    .xxxxx..
    xyxxxxx.
    xyxxxxx.
    xxxxxxx.
    .xxxxx..
    ........
crab run (24 × 16, no outline, frame 0; the first three rows are above the sprite, for the tumble's stars):
    ........................
    ........................
    ........................
    .......HH......HH.......
    .......GGG....GGG.......
    .......GGH....GGH.......
    .......GGG....GGG.......
    .D......B......B........
    CCC.....B......B......D.
    CCC...CDDDDCCCCCCC...CCC
    .C...CDCCCHHHHCCCCC..CCC
    .B...CCCCCCCCCCCCCC...C.
    .BBBBEEEEEEEEEEEEEEBBBB.
    .....FFFFFFFFFFFFFF.....
    .....EEEEEEEEEEEEEE.....
    ......BBBBBBBBBBBB......
    .......BB..B.B..BB......
    .......B...B....B.......
    ........................
crab jump (24 × 16, no outline, frame 0; the first three rows are above the sprite, for the tumble's stars):
    ........................
    ........................
    ........................
    ........................
    .D.....GGH....GGH.....D.
    .C.....GGG....GGG.....C.
    CC.....GGG....GGG.....CC
    C.......B......B.......C
    B.......B......B.......B
    B.....CDDDDCCCCCCC.....B
    B....CDCCCCHHCCCCCC....B
    B....CCCCCCHHCCCCCC....B
    BBBBBEEEEEEEEEEEEEEBBBBB
    .....FFFFFFFFFFFFFF.....
    .....EEEEEEEEEEEEEE.....
    ......BBBBBBBBBBBB......
    ......B.B.B..B.B.B......
    ......B.B.B..B.B.B......
    ........................
crab fall (24 × 16, no outline, frame 0; the first three rows are above the sprite, for the tumble's stars):
    ........................
    ........................
    ........................
    ........................
    .......GGG....GGG.......
    .......GGG....GGG.......
    .D.....GGH....GGH.....D.
    .C......B......B......C.
    CC......B......B......CC
    C.....CDDDDCCCCCCC.....C
    B....CDCCCHHHHCCCCC....B
    B....CCCCCCCCCCCCCC....B
    BBBBBEEEEEEEEEEEEEEBBBBB
    .....FFFFFFFFFFFFFF.....
    .....EEEEEEEEEEEEEE.....
    ......BBBBBBBBBBBB......
    ......B.B.B..B.B.B......
    ......B.B.B..B.B.B......
    ........................
crab duck (24 × 16, no outline, frame 0; the first three rows are above the sprite, for the tumble's stars):
    ........................
    ........................
    ........................
    ........................
    ........................
    ........................
    ........................
    ........................
    .......HH......HH.......
    .......GGG....GGG.......
    .......GGH....GGH.......
    .......GGG....GGG.......
    ......CDDDDCCCCCCC......
    D....CDCCCHHHHCCCCC....D
    CC...CCCCCCCCCCCCCC...CC
    CCBBBEEEEEEEEEEEEEEBBBCC
    C....FFFFFFFFFFFFFF....C
    .....EEEEEEEEEEEEEE.....
    ...BB.BBBBBBBBBBBBB.BB..
crab tumble (24 × 16, no outline, frame 0; the first three rows are above the sprite, for the tumble's stars):
    ........................
    ...........I............
    ...................I....
    ...........I............
    ......B.B.B..B.B.B......
    ......B.B.B..B.B.B......
    ......BBBBBBBBBBBB......
    .....EEEEEEEEEEEEEE.....
    .....FFFFFFFFFFFFFF.....
    .BBBBEEEEEEEEEEEEEEBBBB.
    .B...CCCCCHCCHCCCCC...B.
    .C...CDCCCCHHCCCCCC...C.
    CCC...CDDDDCCCCCCC...CCC
    C.C.....B......B.....C.C
    D.D.....B......B.....D.D
    .......HGH....HGH.......
    .......GHG....GHG.......
    .......HGH....HGH.......
    ........................
palette:
    a 2E7A3F
    b 55B869
    c 3F9A52
    d 1F2024
    e D7E3EE
    f 3A6FD8
    g A9BCCF
    h 3BA55C
    i FFFFFF
    j F08A24
    k F4F4F0
    l B85E14
    m D06A1A
    n B87A1C
    o F2B550
    p E09A2B
    q F7F8FA
    r 1C171A
    s F2B43A
    t 8E959E
    u D98A3D
    v 7BD45A
    w A8601F
    x 24252B
    y 50535F
    z F2C14E
    A FFE58A
    B AD3D29
    C E36140
    D F78C66
    E CCED33
    F DBE0EB
    G FCF7ED
    H 1C1719
    I FFD14C
```
