// The web sprites against the app's: docs/GAME.md's appendix prints every obstacle, the floating bag and his five
// game poses as letter grids straight from the app's drawing code. This draws the web versions into the same grids
// and compares them cell by cell (colours within 2/255, for the app's rounding).

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, existsSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { drawObstacle, drawPickup } from "../src/game/draw.js";
import { drawCrab } from "../src/street/crab.js";
import { pose as makePose } from "../src/game/poses.js";
import { KINDS, SPECS } from "../src/game/binrun.js";

const doc = fileURLToPath(new URL("../../docs/GAME.md", import.meta.url));

function appendix() {
  const text = readFileSync(doc, "utf8");
  const block = text.slice(text.indexOf("## Appendix: sprites"));
  const code = block.slice(block.indexOf("```") + 4, block.lastIndexOf("```"));
  const sprites = {}, palette = {};
  let current = null, inPalette = false;
  for (const line of code.split("\n")) {
    if (!line.trim()) continue;
    if (line.startsWith("palette:")) { inPalette = true; continue; }
    if (inPalette) { const [k, v] = line.trim().split(/\s+/); palette[k] = v; continue; }
    if (!line.startsWith(" ")) { current = line.split(" (")[0]; sprites[current] = []; continue; }
    sprites[current].push(line.trim());
  }
  return { sprites, palette };
}

/** A grid `w` × `h` of colours (or "."), filled by a drawing function's px(x, y, w, h, colour). */
function grid(w, h, paint) {
  const rows = Array.from({ length: h }, () => Array(w).fill("."));
  paint((x, y, cw, ch, c) => {
    for (let yy = y; yy < y + ch; yy++) for (let xx = x; xx < x + cw; xx++) if (yy >= 0 && yy < h && xx >= 0 && xx < w) rows[yy][xx] = c;
  });
  return rows;
}

const rgb = (hex) => [0, 2, 4].map((i) => parseInt(hex.replace("#", "").slice(i, i + 2), 16));
function compare(name, ours, theirs, palette) {
  const problems = [];
  theirs.forEach((row, y) => [...row].forEach((ch, x) => {
    const mine = ours[y]?.[x] ?? ".";
    if (ch === ".") { if (mine !== ".") problems.push(`${x},${y}: expected nothing, drew ${mine}`); return; }
    if (mine === ".") { problems.push(`${x},${y}: expected ${palette[ch]}, drew nothing`); return; }
    const a = rgb(palette[ch]), b = rgb(mine);
    if (a.some((v, i) => Math.abs(v - b[i]) > 2)) problems.push(`${x},${y}: expected ${palette[ch]}, drew ${mine}`);
  }));
  assert.deepEqual(problems, [], name);
}

test("every obstacle, the floating bag and his game poses match the app's grids", { skip: !existsSync(doc) && "docs/GAME.md not found" }, () => {
  const { sprites, palette } = appendix();
  KINDS.forEach((kind, k) => {
    const spec = SPECS[k];
    const theirs = sprites[kind];
    assert.ok(theirs, `${kind} is in the appendix`);
    const ours = grid(spec.width + 2, spec.height, (px) => drawObstacle({ kind: k, x: 0, y: 0, id: 0, variant: 0 }, px, 0, 0, { still: true, awake: true }));
    compare(kind, ours, theirs, palette);
  });
  compare("pickup", grid(8, 10, (px) => drawPickup({ id: 0 }, px, 0, 1, { still: true })), sprites.pickup, palette);
  for (const pose of ["run", "jump", "fall", "duck", "tumble"]) {
    const ours = grid(24, 19, (px) => drawCrab({ fill: px }, { t: 0.4, mood: "idle", frozen: true, pose: makePose(pose, { frozen: true }) }, 1, 0, 3));
    compare(`crab ${pose}`, ours, sprites[`crab ${pose}`], palette);
  }
});
