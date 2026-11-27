import { useEffect, useRef, useState } from "react";
import { Crab } from "../components/Pixel.jsx";
import { drawCrab, CRAB_COLS, CRAB_ROWS } from "../street/crab.js";
import * as L from "../street/lines.js";

/** The crab on his own, having a look round (the 404 page). Poke him and he answers back. */
export default function CrabBadge({ line }) {
  const canvas = useRef(null);
  const [speech, setSpeech] = useState(line);
  const [live, setLive] = useState(false);
  const state = useRef({ mood: "scanning", until: 0, pokes: 0 });

  useEffect(() => {
    setLive(true);
    const cv = canvas.current, ctx = cv.getContext("2d");
    const reduced = matchMedia("(prefers-reduced-motion: reduce)").matches;
    const dpr = Math.max(1, window.devicePixelRatio || 1);
    const cell = Math.max(1, Math.round(6 * dpr));
    cv.width = (CRAB_COLS + 2) * cell;
    cv.height = (CRAB_ROWS + 4) * cell;
    cv.style.width = `${cv.width / dpr}px`;
    cv.style.height = `${cv.height / dpr}px`;
    let timer = 0, visible = true;
    const surface = { fill: (x, y, w, h, c) => { ctx.fillStyle = c; ctx.fillRect(x, y, w, h); } };
    const frame = () => {
      const t = performance.now() / 1000, s = state.current;
      const mood = s.until > t ? s.mood : "scanning";
      ctx.clearRect(0, 0, cv.width, cv.height);
      drawCrab(surface, { t: reduced ? 0.4 : t, mood: reduced && mood === "scanning" ? "idle" : mood, frozen: reduced, outlined: true }, cell, cell, cell * 4);
      if (!reduced && visible && !document.hidden) timer = setTimeout(() => requestAnimationFrame(frame), 1000 / 12);
    };
    state.current.kick = () => { clearTimeout(timer); requestAnimationFrame(frame); };
    const onVis = () => { visible = !document.hidden; if (visible) state.current.kick(); };
    document.addEventListener("visibilitychange", onVis);
    frame();
    return () => { clearTimeout(timer); document.removeEventListener("visibilitychange", onVis); };
  }, []);

  const poke = () => {
    const s = state.current;
    s.pokes += 1;
    s.mood = "poked";
    s.until = performance.now() / 1000 + 0.7;
    setSpeech(s.pokes % 6 === 0 ? L.pokedTooMuch() : L.poke(new Date().getHours()));
    s.kick?.();
  };

  return (
    <div className={`badge${live ? " is-live" : ""}`}>
      <p className="badge-bubble" aria-live="polite">{speech}</p>
      <button type="button" className="badge-crab" onClick={poke} aria-label="Poke Bin Man">
        <Crab mood="scanning" />
        <canvas ref={canvas} aria-hidden="true" />
      </button>
    </div>
  );
}
