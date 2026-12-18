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

/** The whole street, still: the hero's picture before (or without) JavaScript. */
export function StreetStill() {
  // The eleven bins in the app's order: caches, logs, Xcode, packages, AI tools (green); old projects, moved out, downloads, big files,
  // backups (amber); the Trash.
  const safety = ["safe", "safe", "safe", "safe", "safe", "review", "review", "review", "review", "review", "caution"];
  const levels = [3, 2, 4, 3, 2, 3, 3, 2, 3, 4, 2];
  const art = streetRuns({
    cols: 320, rows: 60, hour: 11, t: 0.4,
    bins: safety.map((s, i) => bin(s, { level: levels[i], bags: i === 0 ? 2 : i === 2 ? 3 : 0, selected: i === 2, open: i === 2, crabSide: i === 2 ? 1 : 0 })),
    crab: (l) => ({ x: l.stand(2).x, mood: "idle", walking: false, side: 1 }),
  });
  return <PixelArt art={art} className="street-still" preserve="xMidYMax slice" label="Bin Man's street: a row of wheelie bins, bags on the kerb, and the crab in his hi-vis vest beside an open bin." />;
}
