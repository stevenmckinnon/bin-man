// One frame of Bin Run, drawn on the street's own grid with the street's own pieces (src/street/scene.js): the
// sky, rooftops, wall, pavement and road scroll past (the rooftops slower), he runs a quarter of the way in, and
// everything coming at him is drawn block by block. A port of the app's BinRunScene.swift; the sprites match the
// grids printed in docs/GAME.md (test/sprites.test.js checks them). Pure drawing: play.js decides what's where.

import { drawBackdrop, drawLamps, drawLorry, LorryRoute, StreetLayout } from "../street/scene.js";
import { drawCrab, CRAB_ROWS } from "../street/crab.js";
import { pose as makePose } from "./poses.js";
import { KIND, PICKUP, RULES, SPECS, scoreLabel } from "./binrun.js";

const U = RULES.U;
export const INK = "#1C171A";
const CREAM = "#FFF8E7";
/** The hour each sky phase is drawn at (day, dusk, night, dawn). */
const PHASE_CLOCK = [[11, 0], [18, 40], [22, 0], [6, 30]];
const BINS = [["#3F9A52", "#2E7A3F", "#55B869"], ["#E09A2B", "#B87A1C", "#F2B550"], ["#3A6FD8", "#2A55A8", "#6E9BF0"], ["#C9483F", "#99302A", "#E8705F"]];
const mod = (a, n) => ((a % n) + n) % n;

/** The grid for a game this many CSS pixels wide and tall. Phones get a finer grid, so there's room to see what's coming. */
export function gameMetrics(width, height) {
  const cell = width < 520 ? 2 : width < 1600 ? 4 : 5;
  return { cell, rows: Math.floor(height / cell) };
}

/** Where things go on a grid of `cols` × `rows`. */
export function gameLayout(cols, rows) {
  const layout = new StreetLayout(cols, rows, 0);
  return { layout, groundRow: rows - 3, crabLeft: Math.max(2, Math.floor(cols / 4) - 12) };
}

// ---- the sprites (each drawn at its bottom-left, with `at(dx, dy, w, h, colour)` from its top-left) ----

function drawBin(variant, at) {
  const [body, shade, lid] = BINS[mod(variant, 4)];
  at(5, 0, 2, 1, shade); // handle
  at(1, 1, 10, 1, lid); at(0, 2, 12, 1, lid);
  at(1, 3, 10, 4, body);
  at(2, 7, 8, 4, body);
  at(1, 4, 10, 1, shade);
  at(9, 5, 2, 2, shade); at(8, 7, 2, 4, shade);
  at(2, 3, 1, 2, lid);
  at(2, 12, 2, 2, "#1F2024"); at(8, 12, 2, 2, "#1F2024");
  at(3, 11, 6, 1, shade);
}

/** Bags piled up out of an overflowing bin, lid propped on top (and flies). */
function drawHeap(at, t, still) {
  const bag = "#24252B", sheen = "#50535F", tie = "#F2C14E";
  at(1, 0, 4, 1, bag); at(6, 0, 3, 1, bag);
  at(1, 1, 9, 3, bag); at(0, 3, 12, 2, bag);
  at(2, 1, 1, 2, sheen); at(7, 1, 1, 1, sheen);
  at(3, 0, 1, 1, tie); at(7, 0, 1, 1, tie);
  if (!still) {
    for (let i = 0; i < 2; i++) {
      const a = t * 6 + i * 2.6;
      at(5 + Math.round(Math.cos(a) * 4), -3 + Math.round(Math.sin(a * 1.4) * 1.5), 1, 1, "#1B1B1F");
    }
  }
}

/** A recycling sack sat in the road (a clear one, so it shows on the tarmac). */
function drawSack(at) {
  const sack = "#D7E3EE", shade = "#A9BCCF", tie = "#3A6FD8";
  at(1, 0, 1, 1, sack); at(5, 0, 1, 1, sack);
  at(2, 1, 3, 1, tie);
  at(1, 2, 5, 1, sack);
  at(0, 3, 7, 3, sack);
  at(1, 6, 5, 1, sack);
  at(4, 3, 2, 1, shade); at(2, 4, 2, 1, shade); at(5, 5, 1, 1, "#3BA55C");
  at(1, 3, 1, 2, "#FFFFFF");
}

function drawCone(at) {
  const orange = "#F08A24", dark = "#B85E14", white = "#F4F4F0";
  at(3, 0, 1, 2, orange);
  at(2, 2, 3, 2, orange); at(2, 3, 3, 1, white);
  at(2, 4, 3, 2, orange);
  at(1, 6, 5, 3, orange); at(1, 7, 5, 1, white);
  at(4, 2, 1, 7, dark);
  at(0, 9, 7, 2, dark); at(0, 9, 7, 1, "#D06A1A");
}

/** The ginger cat from the wall, down on the road: sat (not budging) until he's close, then strolling his way. */
function drawCat(awake, at, t, still) {
  const fur = "#D98A3D", stripe = "#A8601F", eye = "#7BD45A";
  if (!awake) {
    at(4, 1, 1, 1, fur); at(6, 1, 1, 1, fur);
    at(4, 2, 3, 2, fur); at(5, 2, 1, 1, eye);
    at(3, 4, 5, 3, fur); at(4, 4, 1, 1, stripe); at(6, 4, 1, 1, stripe);
    at(8, 6, 3, 1, fur); at(10, 5, 1, 1, fur);
    return;
  }
  const step = still ? 0 : Math.floor(t * 10) % 2;
  at(1, 0, 1, 1, fur); at(3, 0, 1, 1, fur);
  at(0, 1, 4, 2, fur); at(1, 1, 1, 1, eye);
  at(3, 2, 7, 3, fur);
  at(5, 2, 1, 1, stripe); at(7, 2, 1, 1, stripe); at(9, 2, 1, 1, stripe);
  at(10, 0, 1, 2, fur); at(9, 1, 1, 1, fur);
  if (step === 0) { at(3, 5, 1, 2, fur); at(8, 5, 1, 2, fur); } else { at(4, 5, 1, 2, fur); at(7, 5, 1, 2, fur); }
}

function drawGull(seed, at, t, still) {
  const white = "#F7F8FA", grey = "#8E959E";
  const up = still ? true : (Math.floor(t * 7) + seed) % 2 === 0;
  at(1, 1, 3, 3, white); at(2, 2, 1, 1, INK); at(0, 3, 1, 1, "#F2B43A");
  at(3, 3, 8, 2, white); at(4, 5, 5, 1, white);
  at(10, 3, 2, 1, grey); at(11, 4, 1, 1, grey);
  if (up) { at(5, 2, 4, 1, grey); at(6, 1, 3, 1, grey); at(7, 0, 2, 1, grey); } else { at(5, 5, 4, 1, grey); at(6, 6, 3, 1, grey); }
}

/** An obstacle in its colours, with its left edge at `left` and its top row at `top`. */
export function drawObstacle(o, px, left, top, { t = 0, still = false, awake = true } = {}) {
  const at = (dx, dy, w, h, c) => px(left + dx, top + dy, w, h, c);
  switch (o.kind) {
    case KIND.bin: drawBin(o.variant, at); break;
    case KIND.doubleBin:
      drawBin(o.variant, at);
      drawBin(o.variant + 1, (dx, dy, w, h, c) => at(dx + 13, dy, w, h, c));
      break;
    case KIND.overflowBin:
      drawBin(o.variant, (dx, dy, w, h, c) => at(dx, dy + 4, w, h, c));
      drawHeap(at, t, still);
      break;
    case KIND.bag: drawSack(at); break;
    case KIND.cone: drawCone(at); break;
    case KIND.cat: drawCat(awake, at, t, still); break;
    default: drawGull(o.id, at, t, still);
  }
}

/** A bin bag floating at jump height, glinting: grab it. `top` is the bag's top row (the glint sits a row above). */
export function drawPickup(p, px, left, top, { t = 0, still = false } = {}) {
  const at = (dx, dy, w, h, c) => px(left + dx, top + dy, w, h, c);
  const bag = "#24252B", glint = "#FFE58A";
  at(1, 1, 1, 1, bag); at(5, 1, 1, 1, bag);
  at(2, 2, 3, 1, "#F2C14E");
  at(1, 3, 5, 1, bag);
  at(0, 4, 7, 3, bag);
  at(1, 7, 5, 1, bag);
  at(1, 4, 1, 2, "#50535F");
  at(6, 0, 1, 1, glint);
  // The twinkle: on and off at two a second (well under three flashes a second); steady with reduced motion.
  if (still || Math.floor(t * 4 + p.id) % 2 === 0) { at(5, 0, 1, 1, glint); at(7, 0, 1, 1, glint); at(6, -1, 1, 1, glint); at(6, 1, 1, 1, glint); }
}

// ---- the score, in little 3 × 5 pixel letters ----

const GLYPHS = {
  0: "XXXX.XX.XX.XXXX", 1: ".X.XX..X..X.XXX", 2: "XXX..XXXXX..XXX", 3: "XXX..X.XX..XXXX", 4: "X.XX.XXXX..X..X",
  5: "XXXX..XXX..XXXX", 6: "XXXX..XXXX.XXXX", 7: "XXX..X.X..X..X.", 8: "XXXX.XXXXX.XXXX", 9: "XXXX.XXXX..XXXX",
  ".": "............X..", " ": "...............", M: "X.XXXXXXXX.XX.X", G: "XXXX..X.XX.XXXX", B: "XX.X.XXX.X.XXX.",
  H: "X.XX.XXXXX.XX.X", I: "XXX.X..X..X.XXX",
};
export const fontWidth = (text) => Math.max(0, text.length * 4 - 1);
export function drawText(text, x, y, colour, px) {
  [...text].forEach((ch, i) => {
    const g = GLYPHS[ch];
    if (!g) return;
    for (let k = 0; k < 15; k++) if (g[k] === "X") px(x + i * 4 + (k % 3), y + Math.floor(k / 3), 1, 1, colour);
  });
}

// ---- the whole frame ----

/**
 * @param surface { fill(x, y, w, h, colour), glow? } in device pixels
 * @param f the frame: { cols, rows, cell (device px), run, distance, height (smoothed), skyPhase, t, line?, landedAgo,
 *   crashAgo, lorryElapsed, dust[], reduced, best, resting, idle (not started: stood waiting) }
 */
export function drawGame(surface, f) {
  const { cols, rows, cell, run, reduced } = f;
  const { layout, groundRow, crabLeft } = gameLayout(cols, rows);
  const t = reduced ? 0.4 : f.t;
  const still = reduced;
  const shake = f.crashAgo != null && f.crashAgo < 0.25 && !reduced ? (Math.floor(f.crashAgo * 30) % 2 === 0 ? 1 : -1) : 0;
  const fill = (x, y, w, h, c) => { if (w > 0 && h > 0) surface.fill(x * cell, y * cell, w * cell, h * cell, c); };
  const px = (x, y, w, h, c) => fill(x + shake, y, w, h, c);
  const half = Math.max(1, Math.round(cell / 2));
  const ring = (colour) => (x, y, w, h) => { if (w > 0 && h > 0) surface.fill((x + shake) * cell - half, y * cell - half, w * cell + half * 2, h * cell + half * 2, colour); };
  const outline = ring(INK), rim = ring(CREAM);
  const dist = f.distance / U;
  const column = (x) => crabLeft + Math.floor((x - f.distance) / U);
  const [hour, minute] = PHASE_CLOCK[mod(f.skyPhase, 4)];
  const dark = mod(f.skyPhase, 4) === 1 || mod(f.skyPhase, 4) === 2;

  // The street behind it all, scrolled to where he's got to; the far rooftops at a fifth of the speed (still with reduced motion).
  const sx = Math.floor(dist);
  const scene = {
    layout, cell, t, frozen: still, hour, minute, scroll: dist, skylineScroll: reduced ? 0 : dist * 0.2,
    // On the move, the wall's piers show it going by. (The app's paving joints are drawn under the pavement, so unseen.)
    onWall: (p, wall, pave) => {
      for (let pier = -(sx % 40); pier < cols; pier += 40) { p(pier, wall, 3, pave - wall, "#D3C9B8"); p(pier, wall, 3, 1, "#F3EDE1"); }
    },
  };
  drawBackdrop(fill, scene);
  // Lamp posts at the back of the pavement, every 72 cells along the course.
  const first = Math.floor(Math.floor(dist) / 72) - 2, lamps = [];
  for (let k = first; k < first + Math.floor(cols / 72) + 4; k++) lamps.push(crabLeft + Math.floor((k * 72 * U - f.distance) / U) + 40);
  drawLamps(fill, surface, scene, lamps);
  if (f.lorryElapsed != null) {
    const route = new LorryRoute([], cols, 46, 3.2);
    const state = route.state(f.lorryElapsed);
    const f8 = Math.floor(t * 8);
    if (!state.finished) drawLorry(fill, layout, f8, state, layout.kerbRow - 17, Math.floor(t * 4));
  }

  // Floating bags (a cream rim, so they show against a night sky), then everything in his way (an ink outline first).
  for (const p of run.pickups) {
    if (p.collected) continue;
    const left = column(p.x);
    if (left >= cols + 2 || left + PICKUP.width <= -2) continue;
    const bob = still ? 0 : Math.round(Math.sin(t * 5 + p.id) * 1.2);
    const top = groundRow - Math.floor(p.y / U) - PICKUP.height + bob;
    drawPickup(p, rim, left, top, { t, still });
    drawPickup(p, px, left, top, { t, still });
  }
  for (const o of run.obstacles) {
    const spec = SPECS[o.kind];
    const left = column(o.x);
    if (left >= cols + 2 || left + spec.width <= -2) continue;
    const top = groundRow - Math.floor(o.y / U) - spec.height;
    const opts = { t, still, awake: o.x - Math.floor(f.distance) < RULES.catWake };
    drawObstacle(o, outline, left, top, opts);
    if (o.y === 0) px(left + 1, groundRow, spec.width - 2, 1, "rgba(0,0,0,0.18)");
    drawObstacle(o, px, left, top, opts);
  }

  // Dust kicked up on landing.
  for (const d of f.dust || []) {
    const age = f.t - d.born;
    if (age < 0 || age >= 0.35) continue;
    const x = d.x + d.vx * age - dist;
    const y = d.y + d.vy * age - 40 * age * age;
    px(crabLeft + Math.round(x), groundRow - 1 - Math.round(Math.max(0, y)), 1, 1, `rgba(201,205,209,${(1 - age / 0.35).toFixed(2)})`);
  }

  // Him.
  let x = crabLeft, lift = f.height / U, pose, runFrame = 0, squash = false;
  // As in the app, only a still frame while running with reduced motion: the tumble's legs and stars still move.
  const o = { t: f.t, mood: "idle", frozen: reduced && f.crashAgo == null, fixedX: true, outlined: true };
  if (f.idle) {
    // Not playing yet: stood on the road, waiting.
    o.frozen = true;
    o.t = 0.4;
  } else if (f.crashAgo != null) {
    // Knocked back and over, a little hop, then flat on his back.
    pose = "tumble";
    const k = Math.min(1, f.crashAgo / 0.45);
    x -= 6 * k;
    lift = Math.max(lift * (1 - k), 0) + (reduced ? 0 : Math.sin(Math.PI * k) * 6);
  } else if (run.ducking) pose = "duck";
  else if (!run.grounded) pose = run.vy > 0 ? "jump" : "fall";
  else {
    pose = "run";
    runFrame = Math.floor(f.distance / (U * 10));
    squash = f.landedAgo < 0.08;
  }
  if (pose) o.pose = makePose(pose, { runFrame, squash, frozen: o.frozen });
  const liftCells = Math.round(lift);
  const shrink = Math.min(4, Math.floor(liftCells / 6));
  fill(Math.round(x) + 6 + shrink + shake, groundRow, 12 - shrink * 2, 1, "rgba(0,0,0,0.2)");
  drawCrab(surface, o, cell, (Math.round(x) + shake) * cell, (groundRow - CRAB_ROWS - liftCells) * cell);

  // The score, top right, left of the sun or moon; his best before this run six cells to its left.
  {
    const ink = dark ? CREAM : "#24252B";
    const soft = dark ? "rgba(255,248,231,0.6)" : "rgba(36,37,43,0.6)";
    const now = scoreLabel(run.score);
    const right = cols - 25;
    const nowWidth = fontWidth(now);
    const hi = f.best > 0 ? "HI " + scoreLabel(f.best) : "";
    const hiWidth = fontWidth(hi);
    if (dark) {
      const left = right - nowWidth - (hi ? hiWidth + 6 : 0) - 2;
      fill(left, 1, right - left + 2, 7, "rgba(11,16,48,0.85)");
    }
    drawText(now, right - nowWidth, 2, ink, fill);
    if (hi) drawText(hi, right - nowWidth - 6 - hiWidth, 2, soft, fill);
  }

  // A white flash on a hit (once; never with reduced motion), and the picture sitting back behind a card.
  if (f.crashAgo != null && f.crashAgo < 0.07 && !reduced) fill(0, 0, cols, rows, "rgba(255,255,255,0.45)");
  if (f.resting) fill(0, 0, cols, rows, "rgba(0,0,0,0.18)");
  return { crabCentre: crabLeft + 12, groundRow };
}
