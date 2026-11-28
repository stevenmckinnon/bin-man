// Plays the three "How it works" pieces of street (steps.js) on canvases laid exactly over their build-time stills.
// Loaded only when the cards come near the screen, and never with reduced motion (main.jsx). Each loop runs only
// while its card is on screen and the tab is showing, starts from its still (so taking over changes nothing), and
// draws 30 frames a second while something moves and 6 while he's standing about, in whole cells, as the hero does.

import { drawStep, STEP_LOOPS, STEP_COLS, STEP_ROWS } from "./steps.js";

export function playSteps(arts) {
  for (const art of arts) play(art);
}

function play(art) {
  const kind = art.dataset.step;
  const L = STEP_LOOPS[kind];
  if (!L) return;
  const box = art.parentElement;
  const canvas = document.createElement("canvas");
  canvas.className = "step-canvas";
  canvas.setAttribute("aria-hidden", "true");
  const ctx = canvas.getContext("2d", { alpha: false });
  let last = null;
  const surface = { fill(x, y, w, h, c) { if (c !== last) { ctx.fillStyle = c; last = c; } ctx.fillRect(x, y, w, h); } };

  let cell = 2, played = 0, from = 0, visible = false, timer = 0, raf = 0, shown = false;
  const fit = () => {
    const dpr = Math.max(1, window.devicePixelRatio || 1);
    // An even number of device pixels a cell, so his 1.5 scale lands on whole pixels
    cell = Math.max(2, 2 * Math.round((box.clientWidth * dpr) / STEP_COLS / 2));
    canvas.width = STEP_COLS * cell;
    canvas.height = STEP_ROWS * cell;
    last = null;
  };
  const now = () => played + (from ? (performance.now() - from) / 1000 : 0);
  const frame = () => {
    raf = 0;
    if (!visible || document.hidden) return;
    const clock = now();
    const t = (L.still + clock) % L.period;
    drawStep(surface, kind, t, { cell, clock });
    if (!shown) { shown = true; box.classList.add("is-live"); }
    timer = setTimeout(() => (raf = requestAnimationFrame(frame)), t >= L.rest ? 1000 / 30 - 4 : 1000 / 6);
  };
  const run = () => {
    const on = visible && !document.hidden;
    if (on && !from) { from = performance.now(); if (!raf) raf = requestAnimationFrame(frame); }
    if (!on && from) { played = now(); from = 0; clearTimeout(timer); cancelAnimationFrame(raf); raf = 0; }
  };

  fit();
  box.append(canvas);
  new ResizeObserver(() => { fit(); if (visible) { clearTimeout(timer); cancelAnimationFrame(raf); raf = requestAnimationFrame(frame); } }).observe(box);
  new IntersectionObserver(([e]) => { visible = e.isIntersecting; run(); }).observe(box);
  document.addEventListener("visibilitychange", run);
}
