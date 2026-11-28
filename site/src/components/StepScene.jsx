// The three beats of the round ("How it works"), as little pieces of street: the still of each card's loop
// (street/steps.js), drawn at build time. Only the prerendered page imports this, so the loops' drawing code stays
// out of the first load; main.jsx plays them over these stills (street/steps-play.js) when they're on screen.
import { SvgSurface } from "../street/svg.js";
import { drawStep, STEP_LOOPS, STEP_COLS, STEP_ROWS } from "../street/steps.js";

export function StepScene({ kind }) {
  const s = new SvgSurface();
  drawStep(s, kind, STEP_LOOPS[kind].still, { frozen: true });
  return (
    <svg className="pixel step-scene" data-step={kind} viewBox={`0 0 ${STEP_COLS * 2} ${STEP_ROWS * 2}`} width={STEP_COLS * 2} height={STEP_ROWS * 2}
      shapeRendering="crispEdges" role="img" aria-label={STEP_LOOPS[kind].label}>
      {s.runs.map((r, i) => <path key={i} fill={r.fill} d={r.d} />)}
    </svg>
  );
}
