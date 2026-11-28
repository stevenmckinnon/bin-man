// The web port of Bin Run against the app: the three recorded test vectors from docs/GAME.md (score and state
// hash at every listed tick), determinism, the clock, and a perfect player getting through long generated
// courses across many seeds (the app's own fairness proof, IdealPlayer, ported). `npm test`.

import { test } from "node:test";
import assert from "node:assert/strict";
import { BinRun, Clock, KIND, RULES, mulberry32, placement, replay, scoreLabel, speedAt, verdict } from "../src/game/binrun.js";

import { VECTORS } from "./vectors.js";

const hex = (n) => `0x${n.toString(16).padStart(8, "0")}`;



for (const v of VECTORS) {
  test(`vector ${v.name}`, () => {
    for (const [at, tick, score, crashed, hash] of v.checks) {
      const run = replay(v.seed, v.actions, at);
      assert.equal(run.tick, tick, `tick at ${at}`);
      assert.equal(run.score, score, `score at ${at}`);
      assert.equal(run.crashed, crashed, `crashed at ${at}`);
      assert.equal(hex(run.stateHash), hex(hash), `hash at ${at}`);
    }
  });
}

test("vector A runs into the very first bin at tick 329, vector C into the second obstacle (a bin) at 463", () => {
  const a = replay(1, [], 600);
  assert.equal(a.crashedInto.id, 0);
  assert.equal(a.crashedInto.kind, KIND.bin);
  const c = replay(VECTORS[2].seed, VECTORS[2].actions, 900);
  assert.equal(c.crashedInto.id, 1);
  assert.equal(c.crashedInto.kind, KIND.bin);
});

test("mulberry32 from seed 1 gives the documented first three numbers", () => {
  let s = 1;
  const out = [];
  for (let i = 0; i < 3; i++) { const [n, v] = mulberry32(s); s = n; out.push(v); }
  assert.deepEqual(out, [2693262067, 11749833, 2265367787]);
});

test("the same seed and inputs give the same game; another seed another course", () => {
  const inputs = (t) => ({ jumpPressed: t % 97 === 0, jumpHeld: t % 97 < 5, downHeld: t % 211 > 190 });
  const play = (seed) => {
    const r = new BinRun(seed);
    const hashes = [];
    for (let t = 0; t < 3000; t++) { r.step(inputs(t)); if (t % 100 === 0) hashes.push(r.stateHash); }
    return hashes;
  };
  assert.deepEqual(play(987654321), play(987654321));
  assert.notDeepEqual(play(987654321), play(123456789));
  // A clone plays on independently.
  const r = new BinRun(5);
  for (let t = 0; t < 200; t++) r.step(inputs(t));
  const copy = r.clone();
  for (let t = 200; t < 400; t++) { r.step(inputs(t)); copy.step(inputs(t)); }
  assert.equal(r.stateHash, copy.stateHash);
});

test("once crashed nothing changes, not even the tick", () => {
  const r = replay(1, [], 400);
  const before = r.stateHash;
  assert.deepEqual(r.step({ jumpPressed: true, jumpHeld: true }), []);
  assert.equal(r.stateHash, before);
  assert.equal(r.tick, 329);
});

test("the derived jump heights in the spec", () => {
  const peak = (hold) => {
    const r = new BinRun(0, { course: [] });
    let top = 0, t = 0;
    do { r.step({ jumpPressed: t === 0, jumpHeld: t < hold }); top = Math.max(top, r.y); t++; } while (!r.grounded);
    return [Math.round((top / RULES.U) * 10) / 10, t];
  };
  assert.deepEqual(peak(0), [21.2, 69]);
  assert.deepEqual(peak(1), [21.8, 70]);
  assert.deepEqual(peak(9), [26.3, 78]);
  assert.deepEqual(peak(18), [30.7, 85]);
  assert.deepEqual(peak(40), [30.7, 85]);
});

test("speed, score labels and verdicts", () => {
  assert.equal(speedAt(0), 800);
  assert.equal(speedAt(-5), 800);
  assert.equal(speedAt(11000 * RULES.U), 1900);
  assert.equal(speedAt(1e12), 1900);
  assert.equal(scoreLabel(0), "0 MB");
  assert.equal(scoreLabel(999), "999 MB");
  assert.equal(scoreLabel(1000), "1.00 GB");
  assert.equal(scoreLabel(1049), "1.04 GB");
  assert.equal(scoreLabel(2134), "2.13 GB");
  assert.equal(scoreLabel(12345), "12.34 GB");
  assert.equal(verdict(4, 0, true), "faceplant");
  assert.equal(verdict(120, 4, false), "dreadful");
  assert.equal(verdict(900, 120, false), "newBest");
  assert.equal(verdict(700, 900, false), "decent");
});

test("the clock: whole ticks, nothing while paused, a stall never caught up at once", () => {
  const c = new Clock();
  assert.equal(c.ticks(10.0), 0);
  assert.equal(c.ticks(10.1), 12);
  c.pause();
  assert.equal(c.ticks(60), 0);
  c.resume(60);
  assert.equal(c.ticks(60.05), 6);
  const s = new Clock();
  s.ticks(0);
  assert.equal(s.ticks(30), 30, "at most a quarter of a second's ticks");
  assert.ok(s.alpha >= 0 && s.alpha <= 1);
});

// ---- the perfect player (the app's IdealPlayer) ----

/** Searches nothing / jump held / down held, decided every `every` ticks, depth first, never the same state twice. */
export function idealPlay(start, until, every = 6, maxNodes = 3_000_000) {
  const stack = [{ run: start, held: false, down: false, choice: 0, before: 0 }];
  const actions = [];
  const visited = new Set();
  let nodes = 0;
  while (stack.length) {
    const f = stack[stack.length - 1];
    if (f.run.tick >= until) return { actions, nodes };
    const choice = f.choice++;
    if (choice > 2) { stack.pop(); actions.length = f.before; continue; }
    if (++nodes > maxNodes) return { actions: null, nodes, exhausted: true };
    const jump = choice === 1, down = choice === 2;
    const run = f.run.clone();
    const fresh = [];
    if (jump !== f.held) fresh.push([run.tick, jump ? "jumpDown" : "jumpUp"]);
    if (down !== f.down) fresh.push([run.tick, down ? "downDown" : "downUp"]);
    let dead = false;
    for (let k = 0; k < every; k++) {
      run.step({ jumpPressed: k === 0 && jump && !f.held, jumpHeld: jump, downHeld: down });
      if (run.crashed) { dead = true; break; }
    }
    if (dead) continue;
    const flags = (run.grounded ? 1 : 0) | (run.holding ? 2 : 0) | (run.onPlatform ? 4 : 0);
    const key = `${run.tick},${run.y},${run.vy},${flags},${run.holdTicks},${run.bufferLeft},${run.coyoteLeft},${jump ? 1 : 0}${down ? 1 : 0}`;
    if (visited.has(key)) continue;
    visited.add(key);
    const before = actions.length;
    actions.push(...fresh);
    stack.push({ run, held: jump, down, choice: 0, before });
  }
  return { actions: null, nodes };
}

test("a perfect player deciding 20 times a second survives long courses across many seeds", () => {
  // The app's twelve seeds, plus more: each course is 150 s, past full speed (tick 10,385).
  const seeds = Array.from({ length: 24 }, (_, i) => Math.imul(i + 1, 2654435761) >>> 0);
  const failures = [];
  for (const seed of seeds) {
    const result = idealPlay(new BinRun(seed), 18_000, 6);
    if (!result.actions) { failures.push(seed); continue; }
    // And the path it found replays exactly through the input timeline.
    const run = replay(seed, result.actions, 18_000);
    assert.equal(run.crashed, false, `seed ${seed} replays clean`);
    assert.ok(run.score > 3000, `seed ${seed} scored ${run.score}`);
  }
  assert.deepEqual(failures, [], "seeds with an unavoidable hit");
});

test("every pair of kinds at the tightest gap can be cleared, at speeds right along the curve", () => {
  const U = RULES.U, failures = [];
  const speeds = [];
  for (let v = RULES.startSpeed; v < RULES.maxSpeed; v += 200) speeds.push(v);
  speeds.push(RULES.maxSpeed);
  for (const v of speeds) {
    const d0 = (v - RULES.startSpeed) * RULES.rampDistance;
    for (let a = 0; a < 8; a++) {
      for (let b = 0; b < 8; b++) {
        const pa = placement(a, d0 + 120 * U, 0);
        const pb = placement(b, pa.next, 0);
        const start = new BinRun(0, { startDistance: d0, course: [{ kind: a, x: pa.start, id: 0 }, { kind: b, x: pb.start, id: 1 }] });
        let d = start.distance, until = 0;
        while (d < pb.met + 40 * U) { d += speedAt(d); until++; }
        if (!idealPlay(start, until, 6).actions) failures.push(`v=${v} ${a}->${b}`);
      }
    }
  }
  assert.deepEqual(failures, []);
});
