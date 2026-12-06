import { useEffect, useRef, useState } from "react";
import { BINS, SAFETY_LABEL } from "../content.js";
import { StreetStill } from "../components/Pixel.jsx";
import { Demo } from "../street/demo.js";
import { drawStreet, streetMetrics } from "../street/scene.js";
import { bytes } from "../street/lines.js";

const BY_ID = Object.fromEntries(BINS.map((b) => [b.id, b]));

// Draws in whole device pixels. Fill colours are cached because setting fillStyle parses the string.
function canvasSurface(ctx) {
  let last = null;
  return {
    fill(x, y, w, h, c) {
      if (c !== last) { ctx.fillStyle = c; last = c; }
      ctx.fillRect(x, y, w, h);
    },
    glow(cx, cy, r, rgb, alpha) {
      const g = ctx.createRadialGradient(cx, cy, 0, cx, cy, r);
      g.addColorStop(0, `rgba(${rgb},${alpha})`);
      g.addColorStop(1, `rgba(${rgb},0)`);
      ctx.fillStyle = g; last = null;
      ctx.beginPath(); ctx.arc(cx, cy, r, 0, Math.PI * 2); ctx.fill();
    },
  };
}

function clock() {
  // ?hour=21 shows another time of day (handy for checking the sky); otherwise the visitor's own.
  const forced = Number(new URLSearchParams(location.search).get("hour"));
  const d = new Date();
  return Number.isInteger(forced) && forced >= 0 && forced < 24 ? { hour: forced, minute: 30 } : { hour: d.getHours(), minute: d.getMinutes() };
}

export default function StreetDemo() {
  const stage = useRef(null), canvas = useRef(null), bubble = useRef(null), typedRef = useRef(null), sizeRef = useRef(null), poke = useRef(null), labels = useRef([]);
  const demoRef = useRef(null), swiped = useRef(0);
  const [snap, setSnap] = useState(null);

  useEffect(() => {
    const reducedQuery = matchMedia("(prefers-reduced-motion: reduce)");
    const { hour } = clock();
    const demo = new Demo(BINS, { hour, reduced: reducedQuery.matches });
    demoRef.current = demo;
    const el = stage.current, cv = canvas.current, ctx = cv.getContext("2d", { alpha: false });
    const surface = canvasSurface(ctx);
    let ecell = 4, cellDev = 4, visible = true, raf = 0, timer = 0, lastTyped = -1, bubbleW = 0, bubbleSpeech = null, gameUp = false;

    const fit = () => {
      const width = el.clientWidth;
      const { cell, rows } = streetMetrics(width);
      const dpr = Math.max(1, window.devicePixelRatio || 1);
      cellDev = Math.max(1, Math.round(cell * dpr));
      ecell = cellDev / dpr;
      const cols = Math.ceil(width / ecell);
      cv.width = cols * cellDev;
      cv.height = rows * cellDev;
      cv.style.width = `${(cols * cellDev) / dpr}px`;
      cv.style.height = `${(rows * cellDev) / dpr}px`;
      demo.setLayout(cols, rows);
      bubbleSpeech = null;
    };

    const placeLabels = () => {
      const l = demo.layout;
      if (!l) return;
      const w = Math.min(132, Math.floor(l.pitch * ecell) - 4);
      labels.current.forEach((b, i) => {
        if (!b) return;
        const x = (l.binX(i) + 6) * ecell;
        b.style.width = `${w}px`;
        b.style.left = `${Math.round(x - w / 2)}px`;
      });
    };

    const draw = () => {
      const t = performance.now() / 1000;
      const { hour: h, minute } = clock();
      const scene = demo.scene(t, h, minute);
      scene.cell = cellDev;
      drawStreet(surface, scene);

      // His speech: the bubble is sized for the whole line and fills in as it "types".
      const b = bubble.current;
      if (demo.speech !== bubbleSpeech) {
        bubbleSpeech = demo.speech;
        b.hidden = !demo.speech;
        sizeRef.current.textContent = demo.speech;
        lastTyped = -1;
        bubbleW = b.offsetWidth;
      }
      const typed = Math.min(demo.speech.length, demo.typed(t));
      if (typed !== lastTyped) { typedRef.current.textContent = demo.speech.slice(0, typed); lastTyped = typed; }
      const l = demo.layout;
      const centre = (demo.crabX(t) + l.crabCols / 2) * ecell;
      const stageW = el.clientWidth;
      // Kept inside the page's own margins (the .wrap gutter), so it lines up with the text above and below.
      const gutter = stageW <= 520 ? 16 : 24;
      const left = Math.round(Math.min(Math.max(gutter, centre - bubbleW / 2), stageW - bubbleW - gutter));
      b.style.transform = `translateX(${left}px)`;
      b.style.setProperty("--tail", `${Math.round(Math.min(Math.max(12, centre - left - 6), bubbleW - 24))}px`);

      // The poke target follows him about.
      const p = poke.current;
      p.style.transform = `translate(${Math.round((demo.crabX(t) + 6) * ecell)}px, ${Math.round(l.crabY * ecell)}px)`;
      p.style.width = `${Math.round((l.crabCols - 12) * ecell)}px`;
      p.style.height = `${Math.round(l.crabRows * ecell)}px`;
    };

    const loop = () => {
      raf = 0;
      if (!visible || document.hidden || gameUp) return;
      const busy = demo.tick();
      draw();
      if (demo.reduced) return;
      // 30 frames a second while something moves, 5 while he's just standing about.
      if (busy) timer = setTimeout(() => (raf = requestAnimationFrame(loop)), 1000 / 30 - 4);
      else timer = setTimeout(() => (raf = requestAnimationFrame(loop)), 200);
    };
    const kick = () => {
      clearTimeout(timer);
      if (!raf) raf = requestAnimationFrame(loop);
    };

    const unsubscribe = demo.subscribe(() => { setSnap(demo.getSnapshot()); kick(); });
    fit();
    setSnap(demo.getSnapshot());
    el.closest(".street").classList.add("is-live");
    demo.greet();

    const ro = new ResizeObserver(() => { fit(); placeLabels(); kick(); });
    ro.observe(el);
    const io = new IntersectionObserver(([e]) => { visible = e.isIntersecting; if (visible) kick(); });
    io.observe(el);
    const onVisibility = () => { if (!document.hidden) kick(); };
    document.addEventListener("visibilitychange", onVisibility);
    const onReduced = () => { demo.reduced = reducedQuery.matches; kick(); };
    reducedQuery.addEventListener("change", onReduced);
    let lastScroll = 0;
    const onScroll = () => {
      const t = performance.now();
      if (t - lastScroll < 250 || gameUp) return;
      lastScroll = t;
      if (visible && window.scrollY > 120) { demo.scrolled(); kick(); }
    };
    window.addEventListener("scroll", onScroll, { passive: true });
    const onDownload = () => { demo.download(); kick(); };
    const onShared = () => { demo.shared(); kick(); };
    window.addEventListener("binman:download", onDownload);
    window.addEventListener("binman:shared", onShared);
    // A minute on, the sky may have changed.
    const skyTimer = setInterval(kick, 60_000);

    // Clicking the street: a bin is picked, the lorry is skipped. Hovering a bin a moment does the same.
    let hoverTimer = 0, hoverId = null;
    const gridAt = (e) => {
      const r = cv.getBoundingClientRect();
      return [Math.floor((e.clientX - r.left) / ecell), Math.floor((e.clientY - r.top) / ecell)];
    };
    const onClick = (e) => {
      if (demo.lorryStart != null) { demo.skipLorry(); kick(); return; }
      const id = demo.binAt(...gridAt(e));
      if (id) demo.choose(id);
    };
    const onMove = (e) => {
      if (e.pointerType !== "mouse") return;
      const id = demo.binAt(...gridAt(e));
      cv.style.cursor = id ? "pointer" : "";
      if (id === hoverId) return;
      hoverId = id;
      clearTimeout(hoverTimer);
      if (id) hoverTimer = setTimeout(() => demo.choose(id), 280);
    };
    const onLeave = () => { hoverId = null; clearTimeout(hoverTimer); };
    cv.addEventListener("click", onClick);

    // Bin Run, hidden in the street: with the street focused, type "run" or press up three times; on a touch screen,
    // flick him up twice; or come in on /#run. The game's code loads only then (src/game/play.js: heroRun).
    const streetEl = el.closest(".street");
    const startGame = (entry) => {
      if (gameUp) return;
      gameUp = true;
      import("../game/play.js").then((m) => m.heroRun(streetEl, demo, entry, () => { gameUp = false; kick(); }))
        .catch(() => { gameUp = false; });
    };
    let typed = "", ups = 0, lastKey = 0;
    const onKey = (e) => {
      if (gameUp || e.metaKey || e.ctrlKey || e.altKey) return;
      const t = performance.now();
      if (t - lastKey > 1500) { typed = ""; ups = 0; }
      lastKey = t;
      if (e.key === "ArrowUp") { typed = ""; if (++ups > 2) { ups = 0; e.preventDefault(); startGame(); } return; }
      ups = 0;
      typed = (typed + e.key.toLowerCase()).slice(-3);
      if (typed === "run") { typed = ""; startGame(); }
    };
    streetEl.addEventListener("keydown", onKey);
    let swipeFrom = null, swipes = [];
    const onSwipeStart = (e) => {
      if (e.pointerType === "mouse") return;
      swipeFrom = { x: e.clientX, y: e.clientY, id: e.pointerId };
      poke.current.setPointerCapture?.(e.pointerId);
    };
    const onSwipeEnd = (e) => {
      const from = swipeFrom;
      swipeFrom = null;
      if (!from || from.id !== e.pointerId) return;
      const dy = e.clientY - from.y, dx = e.clientX - from.x;
      if (dy > -24 || Math.abs(dy) < Math.abs(dx)) return;
      const t = (swiped.current = performance.now());
      swipes = swipes.filter((s) => t - s < 900).concat(t);
      if (swipes.length > 1) { swipes = []; startGame(); }
    };
    const pk = poke.current;
    pk.addEventListener("pointerdown", onSwipeStart);
    pk.addEventListener("pointerup", onSwipeEnd);
    const onHash = () => { if (location.hash === "#run") startGame("link"); };
    window.addEventListener("hashchange", onHash);
    onHash();
    cv.addEventListener("pointermove", onMove);
    cv.addEventListener("pointerleave", onLeave);

    return () => {
      unsubscribe(); ro.disconnect(); io.disconnect(); demo.dispose();
      clearTimeout(timer); cancelAnimationFrame(raf); clearInterval(skyTimer); clearTimeout(hoverTimer);
      document.removeEventListener("visibilitychange", onVisibility);
      reducedQuery.removeEventListener("change", onReduced);
      window.removeEventListener("scroll", onScroll);
      window.removeEventListener("binman:download", onDownload);
      window.removeEventListener("binman:shared", onShared);
      cv.removeEventListener("click", onClick);
      cv.removeEventListener("pointermove", onMove);
      cv.removeEventListener("pointerleave", onLeave);
      streetEl.removeEventListener("keydown", onKey);
      pk.removeEventListener("pointerdown", onSwipeStart);
      pk.removeEventListener("pointerup", onSwipeEnd);
      window.removeEventListener("hashchange", onHash);
    };
  }, []);

  // Labels are placed once their buttons exist for the current set of bins.
  useEffect(() => {
    const demo = demoRef.current;
    if (!demo?.layout) return;
    const ecell = canvas.current.clientWidth / demo.layout.cols;
    const w = Math.min(132, Math.floor(demo.layout.pitch * ecell) - 4);
    labels.current.forEach((b, i) => {
      if (!b) return;
      b.style.width = `${w}px`;
      b.style.left = `${Math.round((demo.layout.binX(i) + 6) * ecell - w / 2)}px`;
    });
  }, [snap?.visible.length]);

  const demo = demoRef.current;
  const shown = snap ? snap.visible : BINS.map((b) => ({ ...b, bytes: b.demo, ticked: false }));
  const selected = snap?.selected ? snap.visible.find((b) => b.id === snap.selected) : null;
  const info = selected ? BY_ID[selected.id] : null;

  return (
    <div className="street">
      <div className="street-stage" ref={stage}>
        <StreetStill />
        <canvas ref={canvas} className="street-canvas" aria-hidden="true" />
        <div className="bubble" ref={bubble} hidden>
          <span className="bubble-size" ref={sizeRef} aria-hidden="true" />
          <span className="bubble-typed" ref={typedRef} aria-hidden="true" />
        </div>
        <button type="button" ref={poke} className="poke" onClick={() => { if (performance.now() - swiped.current > 400) demo?.poke(); }} aria-label="Poke Bin Man" />
        <p className="sr-only" aria-live="polite">{snap?.speech}</p>
      </div>
      <div className="street-labels" role="group" aria-label="Bins">
        {shown.map((b, i) => (
          <button key={b.id} type="button" ref={(n) => (labels.current[i] = n)}
            className={`label${snap?.selected === b.id ? " is-selected" : ""}${b.ticked ? " is-out" : ""}`}
            aria-pressed={snap?.selected === b.id}
            onClick={() => demo?.choose(b.id)}>
            <span className="label-name">{b.short}</span>
            <span className="label-size">{bytes(b.bytes)}</span>
          </button>
        ))}
      </div>
      <div className="street-controls">
        <div className="lid">
          {info ? (
            <>
              <p className="lid-title"><span className="lid-nick">{info.nick}</span> <span className="lid-name">{info.name}</span></p>
              <p className="lid-meta">
                <span className={`pill pill-${info.safety}`}>{SAFETY_LABEL[info.safety]}</span>
                <span className="lid-size">{bytes(selected.bytes)}</span>
              </p>
              <label className={`tick${info.id === "trash" || selected.bytes <= 0 ? " is-disabled" : ""}`}>
                <input type="checkbox" checked={selected.ticked} disabled={snap.collecting}
                  onChange={() => demo?.toggle(info.id)} />
                <span className="tick-box" aria-hidden="true">
                  <svg viewBox="0 0 8 7" width="16" height="14" shapeRendering="crispEdges"><path fill="currentColor" d="M7 0h1v2H7zM6 2h1v1H6zM5 3h1v1H5zM4 4h1v1H4zM3 5h1v2H3zM2 4h1v2H2zM1 3h1v2H1zM0 2h1v2H0z" /></svg>
                </span>
                <span>{info.id === "trash" ? "Already in the Trash" : "Put it on the kerb"}</span>
              </label>
            </>
          ) : (
            <p className="lid-hint">Pick a bin and he'll lift the lid. Poke him if you like.</p>
          )}
        </div>
        <div className="kerb" aria-live="off">
          <p className="kerb-line">
            {snap?.kerbCount
              ? <>On the kerb: <strong>{snap.kerbCount} {snap.kerbCount === 1 ? "bin" : "bins"}, {bytes(snap.kerbBytes)}</strong></>
              : snap?.hauled ? <>Hauled to the Trash: <strong>{bytes(snap.hauled)}</strong></> : <>Kerb's empty</>}
          </p>
          <div className="kerb-buttons">
            {snap?.canPutBack && (
              <button type="button" className="btn btn-small btn-ghost" onClick={() => demo?.putBack()}>Put it back</button>
            )}
            <button type="button" className="btn btn-small btn-download" onClick={() => demo?.collect()}
              disabled={!!snap?.collecting} aria-describedby="collect-note">
              {snap?.collecting ? "Collecting…" : "Collect"}
            </button>
          </div>
        </div>
      </div>
      <p className="street-note" id="collect-note">
        This is a demo with pretend sizes. The real one looks at your Mac, and collecting moves things to your Trash.
      </p>
    </div>
  );
}
