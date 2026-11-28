// "How it works": the three small pieces of street (he looks, you tick, the lorry comes), each a short loop with
// one idea. One function draws any moment of any of them, so the build-time still (svg.js) and the live canvas
// (steps-play.js) are the same picture. Same street, crab and lorry code as the hero, at the hero's scale: the
// crab one and a half times a grid cell, so these are drawn at two units a cell (the crab at three).
//
// Each card is one bin and one subject. The crab stands beside the bin, never in front of it; the lorry parks
// clear of him. A timeline is a rest (the still) and then under four seconds of motion that ends where the rest
// began, so a loop needs no pause button (WCAG 2.2.2: under five seconds of motion, then a rest).

import { StreetLayout, drawStreet, drawLorry, LORRY_LENGTH } from "./scene.js";

export const STEP_COLS = 100;
export const STEP_ROWS = 50;

/**
 * For each card: the bin's column, the loop's length, when its motion starts (`rest`, the end of the quiet part),
 * where its still is (the frame the page shows without JavaScript, and where a loop starts), the hour, and what
 * it shows. The stills sit at different distances from their motion, so the three never move in step.
 */
export const STEP_LOOPS = {
  look: {
    bin: 26, period: 7.2, rest: 3.4, still: 1.2, hour: 10,
    label: "Bin Man beside a green bin, its lid up, peering in. He steps away, scuttles back, lifts the lid and looks in, eyes wide.",
  },
  tick: {
    bin: 26, period: 7.6, rest: 3.2, still: 0.2, hour: 15,
    label: "Two bin bags on the kerb by a green bin, Bin Man glancing down at them. They hop back into the bin, then out again, one after the other.",
  },
  collect: {
    bin: 46, period: 6.4, rest: 2.5, still: 3.48, hour: 18,
    label: "The council lorry parked at a green bin at dusk, the bags hopping on. It drives off while Bin Man waves it away, and two more bags hop out of the bin.",
  },
};

const BAG_SPOTS = [[0, 0], [6, 0]];
const clamp01 = (v) => Math.min(1, Math.max(0, v));
// Whole cells only: pixel art moves a cell at a time.
const lerp = (a, b, p) => Math.round(a + (b - a) * clamp01(p));
const walking = (from, to, t0, t) => {
  const d = Math.abs(to - from) / 42; // the street's own walking speed, cells a second
  return { x: lerp(from, to, (t - t0) / d), moving: t > t0 && t < t0 + d };
};

/** A kerb bag, as the street draws it (scene.js), anywhere: `bottom` is the row under it. */
function bag(px, x, bottom) {
  const ink = "#24252B", top = bottom - 6;
  px(x + 1, top, 1, 1, ink); px(x + 4, top, 1, 1, ink);
  px(x + 2, top + 1, 2, 1, "#F2C14E");
  px(x + 1, top + 2, 4, 1, ink); px(x, top + 3, 6, 3, ink); px(x + 1, top + 6, 4, 1, ink);
  px(x + 1, top + 3, 1, 2, "#50535F");
}

/** A bag in flight from one spot to another, on an arc `high` cells over the straight line. */
function hop(px, from, to, p, high) {
  const q = clamp01(p);
  bag(px, Math.round(from[0] + (to[0] - from[0]) * q), Math.round(from[1] + (to[1] - from[1]) * q - Math.sin(Math.PI * q) * high));
}

/**
 * Paints card `kind` at loop time `t` (seconds) on `surface` (fill(x, y, w, h, colour), in units of `cell` per grid
 * cell; `cell` even, so his 1.5 scale lands on whole units). `clock` drives his own little movements (blinks,
 * legs); `frozen` holds them, for the still.
 */
export function drawStep(surface, kind, t, { cell = 2, clock = t, frozen = false } = {}) {
  const L = STEP_LOOPS[kind];
  const layout = new StreetLayout(STEP_COLS, STEP_ROWS, 1);
  layout.binX = () => L.bin;
  const px = (x, y, w, h, c) => { if (w > 0 && h > 0) surface.fill(x * cell, y * cell, w * cell, h * cell, c); };
  const ground = layout.kerbRow - 2;
  const binTop = [L.bin + 3, layout.binY + 4];
  const kerb = BAG_SPOTS.map(([dx, dy]) => [L.bin + dx, ground + dy]);
  const stand = L.bin + 13; // beside the bin, on its right (StreetLayout.stand)
  const scene = (bin, crab) => drawStreet(surface, {
    layout, cell, t: clock, frozen, hour: L.hour, minute: 0, life: false,
    bins: [{ safety: "safe", level: 2, open: false, selected: false, bags: 0, bagsAwaitingLorry: 0, crabSide: 0, ...bin }],
    crab: { walking: false, side: 0, ...crab }, lorryElapsed: null, seagullOnHead: false,
  });

  if (kind === "look") {
    // Rest: at the bin, lid up, peering in. Then he steps away, spots it again, scuttles back, lifts the lid, and
    // his eyes go wide at what's in there.
    const m = t - 3.4, away = stand + 22;
    if (m < 0) return scene({ open: true, selected: true, crabSide: 1 }, { x: stand, side: 1, mood: "idle", look: { x: -1, y: -1 } });
    if (m < 0.3) return scene({ open: true, selected: true, crabSide: 1 }, { x: stand, mood: "idle" });
    if (m < 1.3) {
      const w = walking(stand, away, 0.3, m);
      return scene({}, { x: w.x, walking: w.moving, mood: "idle", look: w.moving ? null : { x: -1, y: 0 } });
    }
    if (m < 1.8) {
      const w = walking(away, stand, 1.3, m);
      return scene({}, { x: w.x, walking: w.moving, mood: w.moving ? "idle" : "glancing", look: { x: -1, y: 0 } });
    }
    const open = m >= 2.05;
    const mood = m >= 2.3 && m < 3.1 ? "poked" : "idle";
    return scene({ open, selected: open, crabSide: 1 }, { x: stand, side: 1, mood, look: { x: -1, y: -1 } });
  }

  if (kind === "tick") {
    // Rest: two bags out on the kerb, and he's looking at them. Then they hop back in (unticked), and out again,
    // one, then the other (ticked).
    const m = t - 3.2;
    const look = { x: -1, y: 1 };
    let out = 2;
    const flying = [];
    if (m >= 0 && m < 0.8) {
      out = 0;
      for (let k = 1; k >= 0; k--) {
        const p = (m - (1 - k) * 0.18) / 0.45;
        if (p < 0) out = Math.max(out, k + 1);
        else if (p < 1) flying.push([kerb[k], binTop, p]);
      }
    } else if (m >= 0.8 && m < 1.6) out = 0;
    else if (m >= 1.6 && m < 2.6) { out = m < 2.05 ? 0 : 1; if (m < 2.05) flying.push([binTop, kerb[0], (m - 1.6) / 0.45]); }
    else if (m >= 2.6 && m < 3.2) { out = m < 3.05 ? 1 : 2; if (m < 3.05) flying.push([binTop, kerb[1], (m - 2.6) / 0.45]); }
    const watching = m < 0 || m >= 2.05;
    scene({ level: 3, bags: out }, { x: stand, mood: watching ? "glancing" : "idle", look: watching ? look : null });
    for (const [a, b, p] of flying) hop(px, a, b, p, 7);
    return;
  }

  // collect. Rest: two bags on the kerb. The lorry pulls in (past him), the bags hop on, it drives off, he waves
  // it away, and two more bags hop out of the bin for next time.
  const stop = L.bin + 3, top = layout.rows - 22;
  const crab = { x: 6, mood: t >= 2.4 && t < 5.5 ? "waving" : "idle", look: t < 2.4 || t >= 5.5 ? { x: 1, y: 1 } : null };
  let lorry = null, bags = 2;
  const flying = [];
  if (t >= 2.5 && t < 3.3) lorry = { x: lerp(-LORRY_LENGTH, stop, (t - 2.5) / 0.8), parkedAt: null, stopProgress: 0, done: 0 };
  else if (t >= 3.3 && t < 3.9) {
    const p = (t - 3.3) / 0.6;
    lorry = { x: stop, parkedAt: 0, stopProgress: p, done: 0 };
    bags = 0;
    for (let k = 1; k >= 0; k--) {
      const q = (p * 1.4 - (1 - k) * 0.25) / 0.8;
      if (q < 0) bags = Math.max(bags, k + 1);
      else if (q < 1) flying.push([kerb[k], [stop, top + 8], q]);
    }
  } else if (t >= 3.9 && t < 4.6) { lorry = { x: lerp(stop, STEP_COLS, (t - 3.9) / 0.7), parkedAt: null, stopProgress: 0, done: 1 }; bags = 0; }
  else if (t >= 4.6 && t < 5.5) bags = 0;
  else if (t >= 5.5) {
    bags = t < 5.85 ? 0 : 1;
    if (t < 5.85) flying.push([binTop, kerb[0], (t - 5.5) / 0.35]);
    else if (t < 6.2) flying.push([binTop, kerb[1], (t - 5.85) / 0.35]);
    else bags = 2;
  }
  scene({ level: 3, bags, bagsAwaitingLorry: 0 }, crab);
  if (lorry) drawLorry(px, layout, Math.floor(clock * 8), lorry, top);
  for (const [a, b, p] of flying) hop(px, a, b, p, 9);
}
