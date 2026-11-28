// Bin Run: the street as an endless runner. A faithful port of the app's simulation
// (Sources/BinManCore/BinRun.swift), to the letter of docs/GAME.md: integer maths only, 120 ticks a second,
// 1,200 units to a grid cell, the course from its own 32-bit generator (mulberry32). The same seed and the
// same inputs give the same game as the Mac app, tick for tick; the test vectors in test/binrun.test.js prove
// it. Pure: no DOM, no clock, no Math.random. Drawing and the loop live in ./play.js.

export const RULES = Object.freeze({
  ticksPerSecond: 120,
  U: 1200,
  startSpeed: 800,
  maxSpeed: 1900,
  rampDistance: 12000,
  jumpVelocity: 1500,
  gravity: 43,
  holdGravity: 22,
  maxHoldTicks: 18,
  fastFallGravity: 129,
  bufferTicks: 12,
  coyoteTicks: 9,
  landTolerance: 1200,
  firstObstacle: 240 * 1200,
  lookahead: 640 * 1200,
  behind: 120 * 1200,
  gapTicks: 64,
  gapBase: 24 * 1200,
  gapExtraTicks: 48,
  highGullClearance: 30,
  catWake: 260 * 1200,
  catSpeed: 300,
  pickupOneIn: 3,
  pickupAltitude: 19 * 1200,
  distancePerMB: 6000,
  bagMB: 25,
  milestoneMB: 1000,
});
const R = RULES;
const U = R.U;

/** Kinds in index order (the index is what the state hash uses). */
export const KINDS = ["bin", "bag", "cone", "doubleBin", "gullLow", "cat", "overflowBin", "gullHigh"];
export const KIND = Object.freeze(Object.fromEntries(KINDS.map((k, i) => [k, i])));

/** Per kind, in cells: sprite size, altitude, hit box (x0, y0, x1, y1), platform, unlock and weight. */
export const SPECS = Object.freeze([
  { width: 12, height: 14, altitude: 0, box: [1, 0, 11, 13], platform: true, unlock: 0, weight: 6 },
  { width: 7, height: 7, altitude: 0, box: [1, 0, 6, 5], platform: false, unlock: 0, weight: 4 },
  { width: 7, height: 11, altitude: 0, box: [1, 0, 6, 9], platform: false, unlock: 500, weight: 4 },
  { width: 25, height: 14, altitude: 0, box: [1, 0, 24, 13], platform: true, unlock: 1200, weight: 3 },
  { width: 12, height: 7, altitude: 9, box: [2, 1, 10, 5], platform: false, unlock: 2000, weight: 3 },
  { width: 11, height: 7, altitude: 0, box: [1, 0, 10, 5], platform: false, unlock: 3000, weight: 2 },
  { width: 12, height: 18, altitude: 0, box: [1, 0, 11, 17], platform: true, unlock: 4000, weight: 3 },
  { width: 12, height: 7, altitude: 22, box: [2, 1, 10, 5], platform: false, unlock: 5500, weight: 2 },
]);

export const PICKUP = Object.freeze({ width: 7, height: 8 });
/** His sprite is 24 × 16 cells; boxes relative to its left edge and his feet. */
export const CRAB = Object.freeze({ width: 24, stand: [5, 1, 19, 11], duck: [3, 1, 21, 7], feet: [6, 18] });

/** Speed in units per tick once he's covered `d` units. */
export const speedAt = (d) => Math.min(R.maxSpeed, R.startSpeed + Math.floor(Math.max(0, d) / R.rampDistance));

/** A box overlaps another (half-open on every side: touching edges don't count). */
const overlaps = (a, b) => a[0] < b[2] && b[0] < a[2] && a[1] < b[3] && b[1] < a[3];

/** An obstacle's box: [x0, y0, x1, y1] in units. */
export function obstacleBox(o) {
  const b = SPECS[o.kind].box;
  return [o.x + b[0] * U, o.y + b[1] * U, o.x + b[2] * U, o.y + b[3] * U];
}
const pickupBox = (p) => [p.x, p.y, p.x + PICKUP.width * U, p.y + PICKUP.height * U];

/** Mulberry32: one step of the 32-bit generator. Returns [nextState, value], both unsigned. */
export function mulberry32(state) {
  const s = (state + 0x6d2b79f5) >>> 0;
  let t = s;
  t = Math.imul(t ^ (t >>> 15), t | 1) >>> 0;
  t = (t ^ ((t + Math.imul(t ^ (t >>> 7), t | 61)) >>> 0)) >>> 0;
  return [s, (t ^ (t >>> 14)) >>> 0];
}

/** Where an obstacle of `kind` goes when the course has reached `at`, and where the next one starts. */
export function placement(kind, at, gapRoll) {
  const v = speedAt(at);
  const w = SPECS[kind].width;
  let x = at;
  if (kind === KIND.gullHigh) x += v * R.highGullClearance;
  let start = x;
  if (kind === KIND.cat) start = x + Math.floor((R.catSpeed * R.catWake) / (v + R.catSpeed));
  const met = x + w * U;
  let gap = v * R.gapTicks + R.gapBase + (gapRoll % (v * R.gapExtraTicks + 1));
  if (kind === KIND.gullHigh) gap += v * R.highGullClearance;
  let next = met + gap;
  if (kind === KIND.cat) next = Math.max(next, start + w * U + 4 * U);
  return { start, met, gap, next };
}

/** Events, for sound and the little touches. */
export const EVENT = Object.freeze({ jumped: "jumped", landed: "landed", bag: "bag", hit: "hit", milestone: "milestone" });

export class BinRun {
  /**
   * A new run. `course` (and `pickups`) replace the generator with a fixed list (tests, renders).
   * @param {number} seed unsigned 32-bit
   */
  constructor(seed, { startDistance = 0, course = null, pickups = [] } = {}) {
    this.seed = seed >>> 0;
    this.rng = this.seed;
    this.tick = 0;
    this.distance = startDistance;
    this.speed = speedAt(startDistance);
    this.y = 0;
    this.vy = 0;
    this.grounded = true;
    this.ducking = false;
    this.holding = false;
    this.holdTicks = 0;
    this.bufferLeft = 0;
    this.coyoteLeft = 0;
    this.onPlatform = false;
    this.crashed = false;
    this.crashedInto = null;
    this.bags = 0;
    this.milestones = 0;
    this.obstacles = [];
    this.pickups = pickups.map((p) => ({ x: p.x, y: p.y, id: p.id, collected: !!p.collected }));
    this.nextX = startDistance + R.firstObstacle;
    this.spawned = 0;
    this.pickupsSpawned = this.pickups.length;
    this.generating = course == null;
    if (course) {
      this.obstacles = course.map((o) => makeObstacle(o.kind, o.x, o.id, o.variant || 0));
      this.spawned = course.length;
    }
    this.generate();
  }

  /** An independent copy (for searching ahead, in the tests). */
  clone() {
    const c = Object.create(BinRun.prototype);
    Object.assign(c, this);
    c.obstacles = this.obstacles.map((o) => ({ ...o }));
    c.pickups = this.pickups.map((p) => ({ ...p }));
    return c;
  }

  /** What he's hauled so far, in MB. */
  get score() { return Math.floor(this.distance / R.distancePerMB) + this.bags * R.bagMB; }

  /** His hit box now. */
  get crabBox() {
    const b = this.ducking ? CRAB.duck : CRAB.stand;
    return [this.distance + b[0] * U, this.y + b[1] * U, this.distance + b[2] * U, this.y + b[3] * U];
  }

  /**
   * Advances one tick. Returns what happened (a list of events). Does nothing once he's crashed.
   * @param {{jumpPressed?: boolean, jumpHeld?: boolean, downHeld?: boolean}} input
   */
  step(input = {}) {
    if (this.crashed) return [];
    const events = [];
    const jumpPressed = !!input.jumpPressed, jumpHeld = !!input.jumpHeld, downHeld = !!input.downHeld;

    // 1. Remember the press.
    if (jumpPressed) this.bufferLeft = R.bufferTicks;

    // 2. Jump: from the ground, a bin top, or just after walking off one.
    if (this.bufferLeft > 0 && (this.grounded || this.coyoteLeft > 0)) {
      this.vy = R.jumpVelocity;
      this.grounded = false;
      this.onPlatform = false;
      this.holding = true;
      this.holdTicks = 0;
      this.bufferLeft = 0;
      this.coyoteLeft = 0;
      events.push({ type: EVENT.jumped });
    }

    // 3. Along the street; the cat walks towards him once she's close; the course is laid out ahead.
    this.speed = speedAt(this.distance);
    this.distance += this.speed;
    for (const o of this.obstacles) {
      if (o.kind === KIND.cat && o.x - this.distance < R.catWake) o.x -= R.catSpeed;
    }
    this.generate();

    // 4. Up and down.
    const previousY = this.y;
    if (this.grounded && this.onPlatform && this.supportTop(this.y, 0) !== this.y) {
      this.grounded = false;
      this.onPlatform = false;
      this.vy = 0;
      this.coyoteLeft = R.coyoteTicks;
    }
    if (!this.grounded) {
      this.holding = this.holding && jumpHeld && this.vy > 0 && this.holdTicks < R.maxHoldTicks;
      if (this.holding) { this.vy -= R.holdGravity; this.holdTicks += 1; } else this.vy -= R.gravity;
      if (downHeld) this.vy -= R.fastFallGravity;
      this.y += this.vy;
      const top = this.supportTop(previousY, R.landTolerance);
      if (this.vy <= 0 && this.y <= top) {
        this.y = top;
        this.vy = 0;
        this.grounded = true;
        this.onPlatform = top > 0;
        this.holding = false;
        this.coyoteLeft = 0;
        events.push({ type: EVENT.landed });
      }
    }
    this.ducking = this.grounded && downHeld;

    // 5. Anything in the way? The first overlap, in placement order.
    const me = this.crabBox;
    for (const o of this.obstacles) {
      if (overlaps(obstacleBox(o), me)) {
        this.crashed = true;
        this.crashedInto = { ...o };
        events.push({ type: EVENT.hit, kind: o.kind });
        break;
      }
    }

    // 6. Bags.
    if (!this.crashed) {
      for (const p of this.pickups) {
        if (!p.collected && overlaps(pickupBox(p), me)) {
          p.collected = true;
          this.bags += 1;
          events.push({ type: EVENT.bag });
        }
      }
    }

    // 7. Milestones.
    const reached = Math.floor(this.score / R.milestoneMB);
    if (reached > this.milestones) {
      this.milestones = reached;
      events.push({ type: EVENT.milestone, reached });
    }

    // 8. Forget what's well behind him; count down the grace timers.
    const limit = this.distance - R.behind;
    this.obstacles = this.obstacles.filter((o) => o.x + SPECS[o.kind].width * U >= limit);
    this.pickups = this.pickups.filter((p) => p.x + PICKUP.width * U >= limit);
    if (this.bufferLeft > 0) this.bufferLeft -= 1;
    if (this.coyoteLeft > 0) this.coyoteLeft -= 1;
    this.tick += 1;
    return events;
  }

  /** The highest thing he could be standing on: the road (0) or a bin top under his feet. */
  supportTop(fromY, tolerance) {
    const feet0 = this.distance + CRAB.feet[0] * U, feet1 = this.distance + CRAB.feet[1] * U;
    let best = 0;
    for (const o of this.obstacles) {
      if (!SPECS[o.kind].platform) continue;
      const b = obstacleBox(o);
      if (feet0 < b[2] && b[0] < feet1 && fromY + tolerance >= b[3]) best = Math.max(best, b[3]);
    }
    return best;
  }

  /** Lays out the course so it always reaches `lookahead` past him. */
  generate() {
    if (!this.generating) return;
    while (this.nextX < this.distance + R.lookahead) this.placeNext();
  }

  roll(n) {
    const [s, v] = mulberry32(this.rng);
    this.rng = s;
    return v % n;
  }

  /** One obstacle (and perhaps a bag after it). Always draws exactly four numbers. */
  placeNext() {
    const kindRoll = this.roll(2 ** 30), gapRoll = this.roll(2 ** 30), pickupRoll = this.roll(2 ** 30), variantRoll = this.roll(4);
    const at = this.nextX;
    const cells = Math.floor(at / U);
    let kind = KIND.bin;
    if (this.spawned !== 0) {
      const unlocked = [];
      let total = 0;
      for (let k = 0; k < SPECS.length; k++) if (SPECS[k].unlock <= cells) { unlocked.push(k); total += SPECS[k].weight; }
      let r = kindRoll % total;
      for (const k of unlocked) {
        const w = SPECS[k].weight;
        if (r < w) { kind = k; break; }
        r -= w;
      }
    }
    const place = placement(kind, at, gapRoll);
    this.obstacles.push(makeObstacle(kind, place.start, this.spawned, variantRoll));
    this.spawned += 1;
    const v = speedAt(at);
    if (pickupRoll % R.pickupOneIn === 0 && place.gap >= v * (R.gapTicks + R.gapExtraTicks / 4) + R.gapBase) {
      const middle = place.met + Math.floor((place.next - place.met) / 2) - (PICKUP.width * U) / 2;
      this.pickups.push({ x: middle, y: R.pickupAltitude, id: this.pickupsSpawned, collected: false });
      this.pickupsSpawned += 1;
    }
    this.nextX = place.next;
  }

  /** A 32-bit fingerprint of the whole state (FNV-1a over 32-bit words), as docs/GAME.md lays out. */
  get stateHash() {
    let h = 2166136261;
    const add = (v) => { h = Math.imul(h ^ v, 16777619) >>> 0; };
    const flags = (this.grounded ? 1 : 0) | (this.ducking ? 2 : 0) | (this.crashed ? 4 : 0) | (this.holding ? 8 : 0) | (this.onPlatform ? 16 : 0);
    for (const v of [this.tick, this.distance, this.speed, this.y, this.vy, flags, this.holdTicks, this.bufferLeft, this.coyoteLeft,
      this.score, this.bags, this.milestones, this.rng, this.nextX, this.spawned, this.pickupsSpawned, this.obstacles.length]) add(v);
    for (const o of this.obstacles) { add(o.kind); add(o.x); add(o.y); add(o.id); add(o.variant); }
    add(this.pickups.length);
    for (const p of this.pickups) { add(p.x); add(p.y); add(p.id); add(p.collected ? 1 : 0); }
    return h;
  }
}

function makeObstacle(kind, x, id, variant) {
  return { kind, x, y: SPECS[kind].altitude * U, id, variant };
}

/**
 * Turns a timeline of actions ([tick, "jumpDown" | "jumpUp" | "downDown" | "downUp"]) into each tick's input,
 * the way the app does: a press at a tick counts for that tick even if it's let go in the same tick.
 */
export class InputTimeline {
  constructor(actions) {
    this.byTick = new Map();
    for (const [tick, action] of actions) {
      if (!this.byTick.has(tick)) this.byTick.set(tick, []);
      this.byTick.get(tick).push(action);
    }
    this.jumpHeld = false;
    this.downHeld = false;
  }
  input(tick) {
    let pressed = false;
    for (const a of this.byTick.get(tick) || []) {
      if (a === "jumpDown") { pressed = true; this.jumpHeld = true; }
      else if (a === "jumpUp") this.jumpHeld = false;
      else if (a === "downDown") this.downHeld = true;
      else if (a === "downUp") this.downHeld = false;
    }
    return { jumpPressed: pressed, jumpHeld: this.jumpHeld, downHeld: this.downHeld };
  }
}

/** Plays `ticks` ticks from `seed` with `actions`, the way a test vector is checked. */
export function replay(seed, actions, ticks) {
  const run = new BinRun(seed);
  const timeline = new InputTimeline(actions);
  for (let t = 0; t < ticks; t++) run.step(timeline.input(t));
  return run;
}

/** "312 MB", "1.24 GB": decimal, truncated, never rounded. */
export function scoreLabel(mb) {
  if (mb < 1000) return `${mb} MB`;
  const h = Math.floor(mb / 10);
  const frac = h % 100;
  return `${Math.floor(h / 100)}.${frac < 10 ? "0" : ""}${frac} GB`;
}

/**
 * The fixed-timestep clock: seconds in, whole ticks out, the remainder kept, never more than 0.25 s caught up
 * at once (a background tab or a stall doesn't fast-forward him). BinRunClock in the app.
 */
export class Clock {
  static TICK = 1 / R.ticksPerSecond;
  static MAX_CATCH_UP = 0.25;
  constructor() { this.last = null; this.accumulator = 0; this.paused = false; }
  ticks(now) {
    if (this.paused) return 0;
    if (this.last == null) { this.last = now; return 0; }
    this.accumulator += Math.min(Clock.MAX_CATCH_UP, Math.max(0, now - this.last));
    this.last = now;
    const n = Math.floor((this.accumulator + 1e-9) / Clock.TICK);
    this.accumulator -= n * Clock.TICK;
    return n;
  }
  get alpha() { return Math.min(1, Math.max(0, this.accumulator / Clock.TICK)); }
  pause() { this.paused = true; this.last = null; this.accumulator = 0; }
  resume(now) { this.paused = false; this.last = now; this.accumulator = 0; }
}

/** How a finished run went, for his line (BinRunRecord.record, minus the trophies). */
export const DECENT_MB = 500;
export function verdict(score, previousBest, hitFirst) {
  if (hitFirst) return "faceplant";
  if (score > previousBest && score >= DECENT_MB) return "newBest";
  return score >= DECENT_MB ? "decent" : "dreadful";
}

/** Day, dusk, night or dawn (0…3) for the real hour: where a run's sky starts. */
export function skyPhase(hour) {
  if (hour >= 5 && hour < 8) return 3;
  if (hour >= 8 && hour < 17) return 0;
  if (hour >= 17 && hour < 20) return 1;
  return 2;
}
