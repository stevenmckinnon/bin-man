import { crabRuns, binRuns, streetRuns } from "../street/svg.js";

/** Pixel art from SVG runs (see street/svg.js). Decorative unless it has a label. */
export function PixelArt({ art, label, className = "", preserve }) {
  const a11y = label ? { role: "img", "aria-label": label } : { "aria-hidden": "true", focusable: "false" };
  return (
    <svg className={`pixel ${className}`} viewBox={`0 0 ${art.width} ${art.height}`} width={art.width} height={art.height}
      shapeRendering="crispEdges" preserveAspectRatio={preserve} {...a11y}>
      {art.runs.map((r, i) => <path key={i} fill={r.fill} d={r.d} />)}
    </svg>
  );
}

export function Crab({ mood = "idle", label, className, look }) {
  return <PixelArt art={crabRuns(mood, { look })} label={label} className={`crab ${className || ""}`} />;
}

export function Bin({ safety, level = 2, open = false, bags = 0, label, className }) {
  return <PixelArt art={binRuns({ safety, level, open, bags })} label={label} className={`bin ${className || ""}`} />;
}

const bin = (safety, extra = {}) => ({ safety, level: 2, open: false, selected: false, bags: 0, bagsAwaitingLorry: 0, crabSide: 0, ...extra });

/** The three beats of the round, as little pieces of street. */
export function StepScene({ kind }) {
  const cols = 72, rows = 60;
  let art;
  if (kind === "look") {
    art = streetRuns({
      cols, rows, hour: 10, t: 2.1, frozen: false,
      bins: [bin("safe", { level: 3, open: true, selected: true, crabSide: 1 }), bin("review", { level: 2 })],
      crab: (l) => ({ x: l.stand(0).x, mood: "idle", walking: false, side: 1, look: { x: -1, y: 0 } }),
    });
  } else if (kind === "tick") {
    art = streetRuns({
      cols, rows, hour: 15, t: 0.3, frozen: false,
      bins: [bin("safe", { level: 3, bags: 3 }), bin("review", { level: 2, bags: 1 })],
      crab: (l) => ({ x: l.cols - l.crabCols - 1, mood: "glancing", walking: false, side: 0, look: { x: -1, y: 1 } }),
    });
  } else {
    art = streetRuns({
      cols, rows, hour: 18, t: 0.5, frozen: false,
      bins: [bin("safe", { level: 1, bagsAwaitingLorry: 3 }), bin("safe", { level: 1 })],
      crab: (l) => ({ x: l.cols - l.crabCols + 4, mood: "waving", walking: false, side: 0 }),
      // Parked at the first bin, the bags mid-hop.
      lorryElapsed: 0.83,
    });
  }
  return <PixelArt art={art} className="step-scene" />;
}

/** The whole street, still: the hero's picture before (or without) JavaScript. */
export function StreetStill() {
  const safety = ["safe", "safe", "safe", "safe", "review", "review", "review", "caution"];
  const levels = [3, 2, 4, 3, 2, 3, 4, 2];
  const art = streetRuns({
    cols: 320, rows: 60, hour: 11, t: 0.4,
    bins: safety.map((s, i) => bin(s, { level: levels[i], bags: i === 0 ? 2 : i === 2 ? 3 : 0, selected: i === 2, open: i === 2, crabSide: i === 2 ? 1 : 0 })),
    crab: (l) => ({ x: l.stand(2).x, mood: "idle", walking: false, side: 1 }),
  });
  return <PixelArt art={art} className="street-still" preserve="xMidYMax slice" label="Bin Man's street: a row of wheelie bins, bags on the kerb, and the crab in his hi-vis vest beside an open bin." />;
}
