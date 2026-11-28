// Pixel art as SVG, for pictures that don't need to move: drawn at build time by the same code as the live
// canvas, so they're in the HTML (no JavaScript needed), crisp at any size, and cheap. Runs of fills in the
// same colour become one path, in drawing order, so layering stays right.

import { drawCrab, CRAB_COLS, CRAB_ROWS } from "./crab.js";
import { StreetLayout, drawStreet, drawBinSprite } from "./scene.js";

export class SvgSurface {
  constructor() { this.runs = []; }
  fill(x, y, w, h, colour) {
    const last = this.runs[this.runs.length - 1];
    const d = `M${x} ${y}h${w}v${h}h${-w}z`;
    if (last && last.fill === colour) last.d += d;
    else this.runs.push({ fill: colour, d });
  }
}

/**
 * A crab with room for his props: 26 × 20 of his cells, drawn at two units a cell so his outline can be
 * half a cell, as on the street. The outline keeps his eye whites visible on cream paper.
 */
export function crabRuns(mood = "idle", { t = 0.4, look = null, frozen = true } = {}) {
  const s = new SvgSurface();
  drawCrab(s, { t, mood, frozen, look, outlined: true }, 2, 2, 8);
  return { runs: s.runs, width: (CRAB_COLS + 2) * 2, height: (CRAB_ROWS + 4) * 2 };
}

export function binRuns(opts) {
  const s = new SvgSurface();
  drawBinSprite(s, opts);
  return { runs: s.runs, width: opts.bags ? 28 : 14, height: 20 };
}

/**
 * A still of the street (or a small piece of one).
 * @param {object} o { cols, rows, bins: [{safety, level, open, selected, bags, bagsAwaitingLorry, crabSide}], crab, hour, t, lorryElapsed }
 */
export function streetRuns(o) {
  const layout = new StreetLayout(o.cols, o.rows, o.bins.length);
  const s = new SvgSurface();
  const crab = typeof o.crab === "function" ? o.crab(layout) : o.crab;
  drawStreet(s, {
    layout, cell: 1, t: o.t ?? 0.4, frozen: o.frozen ?? true, hour: o.hour ?? 11, minute: 0, life: false,
    bins: o.bins, crab, lorryElapsed: o.lorryElapsed ?? null, seagullOnHead: false,
    crate: o.crate ?? 0, crateAwaitingLorry: o.crateAwaitingLorry ?? 0,
  });
  return { runs: s.runs, width: o.cols, height: o.rows, layout };
}
