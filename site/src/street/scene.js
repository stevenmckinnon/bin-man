// The street, ported from the app's Sources/BinMan/StreetView.swift (StreetLayout, Walk, StreetScene) and
// Sources/BinManCore/LorryRoute.swift. Grid maths and colours are the app's; the differences are the web's:
// the grid has a fixed number of rows per breakpoint (so the page never shifts), the cell is a whole number
// of device pixels (so nothing blurs), and the number of bins follows the width (a phone shows fewer).

import { drawCrab, CRAB_COLS, CRAB_ROWS } from "./crab.js";

export const BIN_WIDTH = 12;
export const BIN_HEIGHT = 16;
export const CRAB_SCALE = 1.5;
export const LORRY_LENGTH = 46;
export const LORRY_BUDGET = 3.6;
/** Where an uninstall's crate sits: left of the first bin, against the kerb (StreetView.swift, crateX). */
export const CRATE_X = 2;

/** Cell size (CSS px) and rows for a street this wide. Mirrored in styles.css (.street-stage heights). */
export function streetMetrics(width) {
  if (width < 520) return { cell: 3, rows: 72 };
  if (width < 1600) return { cell: 4, rows: 60 };
  return { cell: 5, rows: 60 };
}

/** How many bins fit, at least 20 columns apart (the app's tightest street). */
export function binsThatFit(cols) {
  return Math.max(3, Math.min(10, Math.floor((cols - 40) / 20) + 1));
}

export class StreetLayout {
  constructor(cols, rows, binCount) {
    this.cols = cols;
    this.rows = rows;
    this.binCount = binCount;
    this.crabCols = Math.floor(CRAB_COLS * CRAB_SCALE);
    this.crabRows = Math.floor(CRAB_ROWS * CRAB_SCALE);
    this.kerbRow = rows - 14;
    this.paveTop = this.kerbRow - 12;
    this.binY = this.kerbRow - 9 - BIN_HEIGHT;
    this.wallTop = this.binY + 1;
    this.crabY = rows - 2 - this.crabRows;
    this.pitch = (cols - 14 - 14 - BIN_WIDTH) / Math.max(1, binCount - 1);
    this.crabMinX = 1;
    this.crabMaxX = cols - this.crabCols - 1;
  }
  binX(i) { return 14 + Math.round(this.pitch * i); }
  /** Beside the bin, never in front: on its right, reaching across with his left claw; on its left when there's no room. */
  stand(i) {
    const bin = this.binX(i);
    const right = bin + BIN_WIDTH + 1;
    if (right + this.crabCols <= this.cols - 1) return { x: right, side: 1 };
    return { x: Math.max(this.crabMinX, bin - this.crabCols + 1), side: -1 };
  }
  get middle() { return Math.floor((this.cols - this.crabCols) / 2); }
}

/** His journey along the kerb, worked out from the clock. */
export class Walk {
  static speed = 42; // cells per second
  constructor(from = 0, to = 0, start = 0) { this.from = from; this.to = to; this.start = start; }
  arrival() { return this.start + Math.abs(this.to - this.from) / Walk.speed + 0.05; }
  position(now, instant) {
    if (instant) return this.to;
    const travelled = Math.max(0, now - this.start) * Walk.speed;
    const distance = Math.abs(this.to - this.from);
    return travelled >= distance ? this.to : this.from + (this.to > this.from ? travelled : -travelled);
  }
}

/** The lorry's round: in from the left, a stop at each bin with bags, off the end. Always over within the budget. */
export class LorryRoute {
  constructor(stopColumns, streetCols, lorryLength = LORRY_LENGTH, budget = LORRY_BUDGET) {
    this.start = -lorryLength;
    this.end = streetCols;
    this.stops = stopColumns.filter((s) => s > -lorryLength && s < streetCols).sort((a, b) => a - b);
    const distance = Math.max(1, this.end - this.start);
    const driving = Math.min(2.2, budget * 0.6);
    this.speed = Math.max(70, distance / driving);
    const left = Math.max(0, budget - distance / this.speed);
    this.stopTime = this.stops.length ? Math.min(0.42, left / this.stops.length) : 0;
  }
  get duration() { return (this.end - this.start) / this.speed + this.stopTime * this.stops.length; }
  state(t) {
    let clock = Math.max(0, t);
    let x = this.start;
    for (let i = 0; i < this.stops.length; i++) {
      const stop = this.stops[i];
      const leg = (stop - x) / this.speed;
      if (clock < leg) return { x: x + clock * this.speed, parkedAt: null, stopProgress: 0, done: i, finished: false };
      clock -= leg;
      x = stop;
      if (clock < this.stopTime) return { x, parkedAt: i, stopProgress: this.stopTime > 0 ? clock / this.stopTime : 1, done: i, finished: false };
      clock -= this.stopTime;
    }
    const leg = (this.end - x) / this.speed;
    if (clock < leg) return { x: x + clock * this.speed, parkedAt: null, stopProgress: 0, done: this.stops.length, finished: false };
    return { x: this.end, parkedAt: null, stopProgress: 0, done: this.stops.length, finished: true };
  }
}

export function levelFor(bytes) {
  if (bytes < 1) return 0;
  if (bytes < 100e6) return 1;
  if (bytes < 1e9) return 2;
  if (bytes < 5e9) return 3;
  return 4;
}
export function bagsFor(bytes) {
  if (bytes < 1) return 0;
  if (bytes < 100e6) return 1;
  if (bytes < 1e9) return 2;
  return 3;
}

export function phaseFor(hour) {
  if (hour >= 5 && hour < 8) return "dawn";
  if (hour >= 8 && hour < 17) return "day";
  if (hour >= 17 && hour < 20) return "dusk";
  return "night";
}

const hex = (n) => "#" + n.toString(16).padStart(6, "0");
const BAG_SPOTS = [[0, 0], [6, 0], [3, -4]];
const SAFETY = {
  safe: [0x3f9a52, 0x2e7a3f, 0x55b869],
  review: [0xe09a2b, 0xb87a1c, 0xf2b550],
  caution: [0x4a4e58, 0x363941, 0xc9483f],
};

/**
 * Paints one frame.
 * @param surface { fill(x,y,w,h,colour), glow?(cx,cy,r,colour) } in device pixels
 * @param s the scene: { layout, cell (device px per grid cell), t, frozen, hour, minute, life, bins[], crab{}, lorryElapsed, seagullOnHead }
 */
export function drawStreet(surface, s) {
  const { layout, cell, t, frozen } = s;
  const phase = phaseFor(s.hour);
  const dark = phase === "night" || phase === "dusk";
  const f8 = Math.floor(t * 8);
  const px = (x, y, w, h, c) => { if (w > 0 && h > 0) surface.fill(x * cell, y * cell, w * cell, h * cell, c); };
  const happening = (period, length, offset = 0) => {
    if (frozen) return null;
    const shifted = t + offset;
    const into = shifted % period;
    if (into >= length) return null;
    return { p: into / length, round: Math.floor(shifted / period) };
  };
  const lampColumns = () => {
    const out = [];
    for (let i = 1; i < s.bins.length - 1; i += 3) out.push(Math.floor((layout.binX(i) + BIN_WIDTH + layout.binX(i + 1)) / 2));
    return out;
  };

  drawBackdrop(px, s);
  if (s.bins.length > 1) drawLamps(px, surface, s, lampColumns());

  // An uninstall waiting in its crate at the left end of the pavement is the lorry's first stop (StreetView.swift).
  const crateGoing = (s.crateAwaitingLorry || 0) > 0;
  const route = s.lorryElapsed != null && !frozen
    ? new LorryRoute((crateGoing ? [CRATE_X + 2] : []).concat(s.bins.map((b, i) => (b.bagsAwaitingLorry > 0 ? layout.binX(i) + 3 : null)).filter((v) => v != null)), layout.cols)
    : null;
  const lorry = route ? route.state(s.lorryElapsed) : null;

  if (s.life) drawCat();
  s.bins.forEach((bin, i) => drawBin(bin, layout.binX(i)));
  drawKerbBags();
  if (s.life && !lorry) drawPassersBy();

  // He's the star: drawn half as big again, outlined, anchored at his feet.
  const c = s.crab;
  const crabCell = Math.max(1, Math.round(cell * CRAB_SCALE));
  const crabLeft = Math.round((c.x + layout.crabCols / 2) * cell - (CRAB_COLS / 2) * crabCell);
  const crabTop = Math.round((layout.crabY + layout.crabRows) * cell - CRAB_ROWS * crabCell);
  drawCrab(surface, {
    t, mood: c.mood, frozen, walking: c.walking, fixedX: true, outlined: true,
    facing: -(c.side || 0),
    reach: c.side && ["idle", "glancing", "worried"].includes(c.mood) ? -c.side : 0,
    look: c.look || null,
  }, crabCell, crabLeft, crabTop);
  if (s.seagullOnHead) drawGullOnHead();

  if (lorry && !lorry.finished) drawLorry(px, layout, f8, lorry);
  if (s.life) drawBirds();

  return { lorryFinished: lorry ? lorry.finished : true };

  // ---- pieces ----

  function drawBin(bin, x) {
    const y = layout.binY;
    const [body, shade, lid] = SAFETY[bin.safety].map(hex);
    const bag = "#24252B", bagLight = "#3D3F48";
    const lidOpen = bin.open || bin.level >= 3;
    px(x + 1, y + 15, 10, 1, "rgba(0,0,0,0.18)");
    if (bin.selected) {
      const glow = "#FFF8E7";
      if (lidOpen) px(x, y - 1, 12, 11, glow);
      else { px(x - 1, y + 2, 14, 4, glow); px(x, y + 5, 12, 5, glow); }
      px(x + 1, y + 10, 10, 5, glow);
    }
    if (lidOpen) {
      px(x + 1, y, 10, 5, shade);
      px(x + 1, y, 10, 1, lid);
      if (bin.level === 0) px(x + 2, y + 4, 8, 1, "rgba(0,0,0,0.45)");
    }
    if (lidOpen && bin.level >= 1) {
      px(x + 2, y + 3, 8, 2, bag); px(x + 3, y + 2, 3, 1, bag); px(x + 7, y + 2, 2, 1, bag);
      px(x + 4, y + 3, 1, 1, bagLight);
    }
    if (lidOpen && bin.level >= 3) {
      px(x + 2, y + 1, 4, 2, bag); px(x + 6, y + 1, 3, 1, bag); px(x + 3, y, 2, 1, bag);
      px(x + 3, y + 1, 1, 1, bagLight);
    }
    if (bin.level >= 4) {
      px(x + 5, y - 1, 4, 2, bag); px(x + 6, y - 2, 2, 1, bag); px(x + 6, y - 1, 1, 1, bagLight);
      const bx = bin.crabSide > 0 ? x - 1 : x + 10;
      px(bx, y + 12, 3, 3, bag); px(bx + 1, y + 11, 1, 1, bag); px(bx, y + 12, 1, 1, bagLight);
      if (!frozen) {
        for (let i = 0; i < 2; i++) {
          const a = t * 5 + i * 2.4;
          px(x + 6 + Math.round(Math.cos(a) * 4), y - 5 + Math.round(Math.sin(a * 1.3) * 2), 1, 1, "#1B1B1F");
        }
      }
    }
    px(x + 1, y + 5, 10, 5, body);
    px(x + 2, y + 10, 8, 4, body);
    px(x + 1, y + 7, 10, 1, shade);
    px(x + 9, y + 8, 2, 2, shade); px(x + 8, y + 10, 2, 4, shade);
    px(x + 2, y + 5, 1, 2, lid);
    px(x + 2, y + 14, 2, 2, "#1F2024"); px(x + 8, y + 14, 2, 2, "#1F2024");
    if (!lidOpen) {
      const lift = bin.level === 2 ? 1 : 0;
      if (lift) { px(x + 2, y + 4, 8, 1, bag); px(x + 4, y + 4, 1, 1, bagLight); }
      px(x, y + 4 - lift, 12, 1, lid);
      px(x + 1, y + 3 - lift, 10, 1, lid);
      px(x + 5, y + 2 - lift, 2, 1, shade);
    }
  }

  function drawBag(x, bottom) {
    const bag = "#24252B", sheen = "#50535F", tie = "#F2C14E";
    const top = bottom - 6;
    px(x + 1, top, 1, 1, bag); px(x + 4, top, 1, 1, bag);
    px(x + 2, top + 1, 2, 1, tie);
    px(x + 1, top + 2, 4, 1, bag);
    px(x, top + 3, 6, 3, bag);
    px(x + 1, top + 6, 4, 1, bag);
    px(x + 1, top + 3, 1, 2, sheen);
  }

  function drawBags(count, x) {
    if (count <= 0) return;
    const ground = layout.kerbRow - 2;
    px(x, ground + 1, count > 1 ? 12 : 6, 1, "rgba(0,0,0,0.2)");
    for (const [dx, dy] of BAG_SPOTS.slice(0, Math.min(count, 3))) drawBag(x + dx, ground + dy);
  }

  function drawKerbBags() {
    const stops = s.bins.map((b, i) => (b.bagsAwaitingLorry > 0 ? i : -1)).filter((i) => i >= 0);
    const offset = crateGoing ? 1 : 0;
    if (lorry && crateGoing) {
      // Still there until the lorry has been and gone from it; lifted into the hopper at its stop.
      if (lorry.done === 0 && lorry.parkedAt == null) drawCrate(s.crateAwaitingLorry, 0);
      else if (lorry.parkedAt === 0 && lorry.stopProgress < 0.5) drawCrate(s.crateAwaitingLorry, Math.floor(lorry.stopProgress * 16));
      else if (s.crate > 0) drawCrate(s.crate, 0);
    } else if (s.crate > 0) drawCrate(s.crate, 0);
    s.bins.forEach((bin, index) => {
      const x = layout.binX(index);
      const found = stops.indexOf(index);
      const stop = found < 0 ? -1 : found + offset;
      if (!lorry || stop < 0) return drawBags(bin.bags, x);
      const count = Math.max(bin.bags, bin.bagsAwaitingLorry);
      if (stop > lorry.done || (stop === lorry.done && lorry.parkedAt == null)) drawBags(count, x);
      else if (lorry.parkedAt === stop) {
        const spots = BAG_SPOTS.slice(0, Math.min(count, 3));
        for (let k = spots.length - 1; k >= 0; k--) {
          const local = Math.min(1, Math.max(0, (lorry.stopProgress * 1.4 - k * 0.18) / 0.8));
          if (local >= 1) continue;
          const ground = layout.kerbRow - 2;
          const fromX = x + spots[k][0], fromY = ground + spots[k][1];
          const toX = route.stops[stop], toY = layout.rows - 22 + 8;
          const bx = fromX + (toX - fromX) * local;
          const by = fromY + (toY - fromY) * local - Math.sin(Math.PI * local) * 9;
          drawBag(Math.round(bx), Math.round(by));
        }
      } else drawBags(bin.bags, x);
    });
  }

  /** A wooden crate with an app's icon peeking out: an uninstall waiting for the lorry (two stacked for more). */
  function drawCrate(count, lift) {
    const x = CRATE_X, ground = layout.kerbRow - 2 - lift;
    const wood = "#B07A43", darkWood = "#7A4E25", light = "#D6A56B", ink = "#3A2414";
    const box = (bx, bottom, w, h) => {
      const top = bottom - h + 1;
      px(bx, top, w, h, ink);
      px(bx + 1, top + 1, w - 2, h - 2, wood);
      px(bx + 1, top + 1, w - 2, 1, light);
      for (let slat = top + 3; slat < bottom - 1; slat += 3) px(bx + 1, slat, w - 2, 1, darkWood);
      px(bx + 1, top + 1, 1, h - 2, darkWood); px(bx + w - 2, top + 1, 1, h - 2, darkWood);
    };
    if (lift === 0) px(x, ground + 1, 10, 1, "rgba(0,0,0,0.2)");
    box(x, ground, 10, 7);
    if (count > 1) box(x + 1, ground - 7, 8, 5);
    const top = count > 1 ? ground - 11 : ground - 6;
    const tileTop = top - 3;
    px(x + 3, tileTop, 4, 4, "#3A6FD8");
    px(x + 2, tileTop + 1, 1, 2, "#2A55AE"); px(x + 7, tileTop + 1, 1, 2, "#2A55AE");
    px(x + 4, tileTop + 1, 2, 2, "#F4F4F0");
    px(x + 1, top, 8, 1, ink);
  }

  function drawCat() {
    const h = happening(83, 16, 37);
    if (!h) return;
    const { p, round } = h;
    const ltr = round % 2 === 0;
    const span = layout.cols + 20;
    let walkP, sitting;
    if (p < 0.45) { walkP = (p / 0.45) * 0.5; sitting = false; }
    else if (p < 0.62) { walkP = 0.5; sitting = true; }
    else { walkP = 0.5 + ((p - 0.62) / 0.38) * 0.5; sitting = false; }
    const x0 = Math.floor(walkP * span) - 10;
    const x = ltr ? x0 : layout.cols - x0;
    const y = layout.wallTop - 5;
    const fur = "#D98A3D", stripe = "#A8601F", eye = "#7BD45A";
    const at = (dx, dy, w, hh, col) => px(ltr ? x + dx : x + 8 - dx - w + 1, y + dy, w, hh, col);
    if (sitting) {
      at(3, 0, 1, 1, fur); at(5, 0, 1, 1, fur);
      at(3, 1, 3, 2, fur); at(4, 1, 1, 1, eye);
      at(2, 3, 5, 2, fur); at(3, 3, 1, 1, stripe); at(5, 3, 1, 1, stripe);
      at(0, 4, 2, 1, fur); at(0, 3, 1, 1, fur);
      if (Math.floor(t * 2) % 3 === 0) at(0, 2, 1, 1, fur);
      return;
    }
    at(0, 0, 1, 1, fur); at(1, 1, 1, 1, fur);
    at(6, 0, 1, 1, fur); at(8, 0, 1, 1, fur);
    at(6, 1, 3, 2, fur); at(7, 1, 1, 1, eye);
    at(2, 2, 5, 2, fur); at(3, 2, 1, 1, stripe); at(5, 2, 1, 1, stripe);
    if (f8 % 2 === 0) { at(2, 4, 1, 1, fur); at(6, 4, 1, 1, fur); } else { at(3, 4, 1, 1, fur); at(5, 4, 1, 1, fur); }
  }

  function drawBirds() {
    const white = "#F7F8FA", grey = "#8E959E", beak = "#F2B43A";
    const h = happening(41, 9, 11);
    if (h) {
      const { p, round } = h;
      const rtl = round % 2 === 1;
      const span = layout.cols + 16;
      const x = rtl ? layout.cols + 8 - Math.floor(p * span) : Math.floor(p * span) - 8;
      const y = 9 + ((round * 7) % 8) + Math.round(Math.sin(p * 9) * 1.5);
      (round % 3 === 0 ? [0, 9] : [0]).forEach((dx, i) => {
        const up = (Math.floor(f8 / 2) + i) % 2 === 0;
        const bx = x + dx * (rtl ? 1 : -1), by = y + i * 3;
        if (up) {
          px(bx, by, 1, 1, grey); px(bx + 6, by, 1, 1, grey);
          px(bx + 1, by + 1, 2, 1, white); px(bx + 4, by + 1, 2, 1, white); px(bx + 3, by + 2, 1, 1, white);
        } else {
          px(bx, by + 1, 3, 1, white); px(bx + 4, by + 1, 3, 1, white); px(bx + 3, by + 1, 1, 2, white);
          px(bx, by + 2, 1, 1, grey); px(bx + 6, by + 2, 1, 1, grey);
        }
      });
    }
    const lamp = lampColumns()[0];
    if (lamp != null && happening(97, 24, 60)) {
      const x = lamp - 2, y = layout.wallTop - 15;
      const peck = Math.floor(t * 1.5) % 4 === 0;
      px(x + 1, y, 2, 2, white); px(x + 3, y + (peck ? 2 : 1), 1, 1, beak);
      px(x, y + 2, 4, 2, white); px(x - 1, y + 2, 2, 2, grey);
      px(x + 1, y + 4, 1, 1, beak); px(x + 2, y + 4, 1, 1, beak);
    }
  }

  function drawGullOnHead() {
    const white = "#F7F8FA", grey = "#8E959E", beak = "#F2B43A", ink = "#1C171A";
    const x = c.x + Math.floor(layout.crabCols / 2) - 4, y = layout.crabY - 3;
    const sh = frozen ? 0 : Math.floor(t * 2) % 5 === 0 ? 1 : 0;
    px(x + 3 + sh, y - 3, 3, 3, white); px(x + 5 + sh, y - 2, 1, 1, ink); px(x + 6 + sh, y - 1, 2, 1, beak);
    px(x, y, 7, 3, white); px(x - 1, y, 4, 2, grey); px(x - 2, y + 1, 2, 1, grey);
    px(x + 2, y + 3, 1, 1, beak); px(x + 4, y + 3, 1, 1, beak);
  }

  function drawPassersBy() {
    const road = layout.kerbRow + 8;
    const milk = happening(211, 14, 120);
    if (milk) {
      const x = layout.cols + 4 - Math.floor(milk.p * (layout.cols + 30));
      const y = road - 9;
      px(x, y + 2, 5, 6, "#2F6FB0");
      px(x + 1, y + 3, 3, 2, "#A9DDF2");
      px(x + 5, y + 3, 16, 5, "#F4F4F0");
      px(x + 4, y, 18, 2, "#2F6FB0");
      for (let b = x + 6; b < x + 20; b += 2) { px(b, y + 3, 1, 2, "#FFFFFF"); px(b, y + 5, 1, 1, "#C7CED6"); }
      px(x + 5, y + 6, 16, 1, "#3BA55C");
      for (const wx of [x + 2, x + 16]) px(wx, y + 8, 3, 2, "#1F2024");
      return;
    }
    const bike = happening(157, 6, 40);
    if (bike) {
      const x = Math.floor(bike.p * (layout.cols + 20)) - 10;
      const y = road - 9;
      const pedal = f8 % 2, d = "#1F2024";
      for (const wx of [x, x + 6]) { px(wx, y + 6, 3, 1, d); px(wx, y + 8, 3, 1, d); px(wx - 1, y + 7, 1, 1, d); px(wx + 3, y + 7, 1, 1, d); }
      px(x + 2, y + 5, 5, 1, "#C9483F");
      px(x + 3, y + 1, 2, 4, "#CDED33");
      px(x + 4, y - 1, 2, 2, "#E8B48C");
      px(x + 4, y - 2, 3, 1, "#3A6FD8");
      px(x + 5, y + 2, 2, 1, "#CDED33");
      px(x + 3 + pedal, y + 5, 1, 2, "#2E3138");
    }
  }
}

/** One bin on its own, for the sprite pictures (grid units, origin top-left at the lid's raised height). */
export function drawBinSprite(surface, { safety, level = 1, open = false, bags = 0 }) {
  // A small copy of the bin and bag drawing above, so a sprite doesn't need a whole street.
  const px = (x, y, w, h, c) => { if (w > 0 && h > 0) surface.fill(x, y, w, h, c); };
  const [body, shade, lid] = SAFETY[safety].map(hex);
  const bag = "#24252B", bagLight = "#3D3F48";
  const x = 1, y = 3;
  const lidOpen = open || level >= 3;
  px(x + 1, y + 15, 10, 1, "rgba(0,0,0,0.18)");
  if (lidOpen) { px(x + 1, y, 10, 5, shade); px(x + 1, y, 10, 1, lid); if (level === 0) px(x + 2, y + 4, 8, 1, "rgba(0,0,0,0.45)"); }
  if (lidOpen && level >= 1) { px(x + 2, y + 3, 8, 2, bag); px(x + 3, y + 2, 3, 1, bag); px(x + 7, y + 2, 2, 1, bag); px(x + 4, y + 3, 1, 1, bagLight); }
  if (lidOpen && level >= 3) { px(x + 2, y + 1, 4, 2, bag); px(x + 6, y + 1, 3, 1, bag); px(x + 3, y, 2, 1, bag); px(x + 3, y + 1, 1, 1, bagLight); }
  if (level >= 4) { px(x + 5, y - 1, 4, 2, bag); px(x + 6, y - 2, 2, 1, bag); px(x + 6, y - 1, 1, 1, bagLight); }
  px(x + 1, y + 5, 10, 5, body); px(x + 2, y + 10, 8, 4, body); px(x + 1, y + 7, 10, 1, shade);
  px(x + 9, y + 8, 2, 2, shade); px(x + 8, y + 10, 2, 4, shade); px(x + 2, y + 5, 1, 2, lid);
  px(x + 2, y + 14, 2, 2, "#1F2024"); px(x + 8, y + 14, 2, 2, "#1F2024");
  if (!lidOpen) {
    const lift = level === 2 ? 1 : 0;
    if (lift) { px(x + 2, y + 4, 8, 1, bag); px(x + 4, y + 4, 1, 1, bagLight); }
    px(x, y + 4 - lift, 12, 1, lid); px(x + 1, y + 3 - lift, 10, 1, lid); px(x + 5, y + 2 - lift, 2, 1, shade);
  }
  for (let i = 0; i < Math.min(bags, 2); i++) {
    const bx = x + 14 + i * 7, bottom = y + 15;
    const top = bottom - 6;
    px(bx + 1, top, 1, 1, bag); px(bx + 4, top, 1, 1, bag); px(bx + 2, top + 1, 2, 1, "#F2C14E");
    px(bx + 1, top + 2, 4, 1, bag); px(bx, top + 3, 6, 3, bag); px(bx + 1, top + 6, 4, 1, bag); px(bx + 1, top + 3, 1, 2, "#50535F");
  }
}

/**
 * Sky, rooftops, wall, pavement and road, and evening falling over them: everything behind the bins. Shared with
 * Bin Run, which scrolls it (`scroll`: the ground, in cells; `skylineScroll`: the far rooftops, slower).
 * @param px fill(x, y, w, h, colour) in grid cells
 */
export function drawBackdrop(px, s) {
  const { layout, t, frozen } = s;
  const phase = phaseFor(s.hour);
  const dark = phase === "night" || phase === "dusk";
  // Sky in four bands.
  const bands = {
    day: [0x6ec6f0, 0x86d0f3, 0xa3ddf6, 0xc4eaf9],
    dawn: [0x8fb8de, 0xf2b79a, 0xf9cfa6, 0xfce6c4],
    dusk: [0x3b2e6e, 0x7a4a8c, 0xd9737a, 0xf5a66b],
    night: [0x0b1030, 0x111942, 0x182252, 0x212c62],
  }[phase];
  const horizon = layout.wallTop;
  const bandHeight = Math.ceil(horizon / bands.length);
  bands.forEach((c, i) => px(0, i * bandHeight, layout.cols, bandHeight, hex(c)));
  if (dark) {
    for (let i = 0; i < Math.floor(layout.cols / 6); i++) {
      // The app's star positions, with a little extra scatter: on some widths its formula lines them up.
      const x = (i * 7919 + 31 + ((i * i * 37) % 23)) % layout.cols, y = (i * 104729 + 7 + ((i * 13) % 5)) % Math.max(1, horizon - 14);
      const twinkle = frozen ? true : (Math.floor(t * 2) + i) % 5 !== 0;
      if (twinkle) px(x, y, 1, 1, phase === "night" ? "rgba(255,255,255,0.9)" : "rgba(255,255,255,0.5)");
    }
  }
  // Sun or moon, top right.
  {
    const ox = layout.cols - 22, oy = 3;
    const orb = hex(phase === "night" ? 0xf3f1dc : phase === "dusk" ? 0xffc46b : 0xffe36b);
    px(ox + 1, oy, 4, 6, orb); px(ox, oy + 1, 6, 4, orb);
    if (phase === "night") { px(ox + 3, oy + 1, 1, 1, "#CFCDB6"); px(ox + 1, oy + 3, 2, 1, "#CFCDB6"); }
  }
  if (phase === "day" || phase === "dawn") {
    const cloud = "rgba(255,255,255,0.9)";
    [1.6, 1.0].forEach((speed, i) => {
      const span = layout.cols + 30;
      const x = Math.floor((t * speed + i * span * 0.55) % span) - 20;
      const y = 4 + i * 6;
      px(x + 2, y, 8, 1, cloud); px(x, y + 1, 14, 2, cloud); px(x + 3, y + 3, 9, 1, cloud);
    });
  }

  // Far-off rooftops; at dusk the windows come on one by one, at night most are lit.
  {
    const [wall, roof, glass] = {
      day: [0xa8c6da, 0x97b8ce, 0xb9d3e3],
      dawn: [0xe3b79c, 0xd4a388, 0xf1cdb2],
      dusk: [0x5f4580, 0x4f376e, 0x735893],
      night: [0x1b2452, 0x151c44, 0x263066],
    }[phase].map(hex);
    const evening = phase === "dusk" ? (s.hour - 17) * 60 + (s.minute || 0) : phase === "night" ? 999 : -1;
    const base = layout.wallTop, width = 22;
    // Scrolled (Bin Run): start from whichever house is at the left edge now.
    const scrolled = Math.floor(Math.max(0, s.skylineScroll || 0));
    for (let x = -6 - (scrolled % width), index = Math.floor(scrolled / width); x < layout.cols; x += width, index++) {
      const height = 9 + ((index * 7) % 3) * 2;
      const top = base - height;
      px(x, top, width, height, wall);
      for (let step = 0; step < 4; step++) px(x + step * 2 - 1, top - 1 - step, width + 2 - step * 4, 1, roof);
      px(x + 15, top - 6, 2, 3, roof);
      [4, 14].forEach((wx, slot) => {
        const id = index * 2 + slot;
        const comesOn = (id * 53 + 11) % 170;
        let on = evening >= comesOn && (index * 5 + slot * 3) % 4 !== 0;
        if (on && !frozen && evening - comesOn < 1 && Math.floor(t * 6) % 3 === 0) on = false;
        px(x + wx, top + 3, 4, 3, on ? "#FFD76A" : glass);
      });
    }
  }

  // Garden wall, pavement, kerb, road. `scroll` (Bin Run) moves the road's dashes; `onWall` adds to the wall.
  {
    const wall = layout.wallTop, pave = layout.paveTop, kerb = layout.kerbRow;
    const sx = Math.floor(s.scroll || 0);
    px(0, wall, layout.cols, pave - wall, "#E2DACB");
    px(0, wall, layout.cols, 1, "#F3EDE1");
    for (let row = wall + 3; row < pave; row += 3) px(0, row, layout.cols, 1, "#D8CFBF");
    s.onWall?.(px, wall, pave);
    px(0, pave, layout.cols, kerb - pave, "#C9CDD1");
    px(0, pave, layout.cols, 1, "#B4B9BE");
    px(0, kerb - 1, layout.cols, 1, "#9198A0");
    px(0, kerb, layout.cols, layout.rows - kerb + 1, "#4A4D56");
    for (let x = 2 - (sx % 14); x < layout.cols; x += 14) px(x, kerb + 5, 6, 1, "#6A6E78");
  }

  // Evening falls over the street; lights and the cast stay bright.
  const dim = { day: null, dawn: "rgba(255,179,122,0.12)", dusk: "rgba(59,46,110,0.30)", night: "rgba(11,16,48,0.50)" }[phase];
  if (dim) px(0, layout.wallTop, layout.cols, layout.rows, dim);
}

/** Street lamps at these columns; they glow once it's dark. */
export function drawLamps(px, surface, s, columns) {
  const { layout, cell } = s;
  const dark = ["night", "dusk"].includes(phaseFor(s.hour));
  for (const x of columns) {
    const top = layout.wallTop - 9;
    const pole = dark ? "#2E3138" : "#7D858E";
    px(x, top, 1, layout.paveTop - top + 1, pole);
    px(x - 1, top - 1, 3, 1, pole);
    px(x - 1, top, 3, 1, dark ? "#FFE9A0" : "#E6E9EC");
    if (dark && surface.glow) surface.glow((x + 0.5) * cell, (top + 1.5) * cell, 11.5 * cell, "255,233,160", 0.35);
  }
}

/**
 * The council lorry. `top` pins its top row (Bin Run drives it along the far side of the road); `beacon` is how
 * many times a second its amber light changes (the street's 8; the game keeps it under three flashes a second).
 */
export function drawLorry(px, layout, f8, state, top0 = layout.rows - 22, beacon = f8) {
  const x = Math.round(state.x);
  const moving = state.parkedAt == null;
  const bounce = moving ? f8 % 2 : 0;
  const top = top0 + bounce;
  const panel = "#E9EDF0", darkc = "#2E3138", green = "#2F7D5B";
  const lift = state.parkedAt != null ? Math.round(Math.sin(Math.PI * Math.min(1, state.stopProgress * 1.2)) * 3) : 0;
  px(x, top + 6, 6, 10, "#5C616B");
  px(x + 1, top + 8, 4, 5, darkc);
  px(x - 1, top + 5 - lift, 7, 1, "#7D838D");
  px(x + 6, top + 2, 24, 14, panel);
  px(x + 6, top + 2, 24, 1, "#C9CED3");
  px(x + 6, top + 11, 24, 2, "#CDED33");
  for (let stripe = x + 7; stripe < x + 29; stripe += 5) px(stripe, top + 11, 2, 2, "#F08A24");
  px(x + 15, top + 5, 6, 3, "#E36140"); px(x + 14, top + 4, 1, 2, "#E36140"); px(x + 21, top + 4, 1, 2, "#E36140");
  px(x + 31, top + 5, 13, 11, green);
  px(x + 37, top + 7, 6, 4, "#A9DDF2");
  px(x + 39, top + 8, 2, 2, "#6B4A3A"); px(x + 39, top + 10, 2, 1, "#CDED33");
  px(x + 43, top + 13, 1, 1, "#FFE36B");
  px(x + 34, top + 3, 2, 2, beacon % 2 === 0 ? "#FFB02E" : "#9A6A1C");
  px(x, top + 16, 44, 1, darkc);
  for (const wx of [x + 4, x + 11, x + 35]) {
    px(wx + 1, top + 15, 3, 1, darkc); px(wx, top + 16, 5, 3, darkc); px(wx + 1, top + 19, 3, 1, darkc);
    px(wx + 2, top + 17, 1, 1, "#9AA0A8");
  }
  if (moving && (state.done > 0 || state.x > -LORRY_LENGTH + 4)) {
    const puff = f8 % 4;
    px(x - 3 - puff, top + 14 - Math.floor(puff / 2), 2, 2, `rgba(255,255,255,${0.5 - puff * 0.1})`);
  }
}
