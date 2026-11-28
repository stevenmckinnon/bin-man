// Bin Run in the browser: the clock, the keys and touches, the sounds, the cards, and the hand-off to and from the
// page. A port of the app's BinRunController.swift and BinRunView.swift around the simulation (./binrun.js), which
// it feeds whole ticks at 120 a second from the frame clock (a fixed timestep, decoupled from requestAnimationFrame,
// never more than a quarter of a second caught up at once), drawing at up to 60 frames a second while playing and
// not at all while paused or over. A key press first runs the ticks owed up to that moment, so it lands on the
// right tick. No React: plain DOM and one canvas. Loaded on demand (the home page's trigger, the 404 page).

import "./game.css";
import { BinRun, Clock, EVENT, RULES, scoreLabel, skyPhase, verdict } from "./binrun.js";
import { drawGame, gameLayout, gameMetrics } from "./draw.js";
import { Sounds } from "./sound.js";
import * as G from "./lines.js";

const U = RULES.U;
const OVER_DELAY = 1.1; // the tumble and the freeze before the card
const LINE_TIME = 3; // his opening line stays up this long
const BEST_KEY = "binrun.best";
const SHARE_URL = "thebinman.app/#run";
const now = () => performance.now() / 1000;

// ---- his best, in one small key (and nowhere else) ----
function loadBest() {
  try { return Math.max(0, parseInt(localStorage.getItem(BEST_KEY) || "0", 10) || 0); } catch { return 0; }
}
function saveBest(score) {
  try { localStorage.setItem(BEST_KEY, String(score)); } catch { /* storage off: the best lasts the visit */ }
}

// ---- a little DOM ----
const SVG = "http://www.w3.org/2000/svg";
function h(tag, props = {}, ...children) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(props)) {
    if (v == null || v === false) continue;
    if (k === "class") el.className = v;
    else if (k === "text") el.textContent = v;
    else if (k.startsWith("on")) el.addEventListener(k.slice(2), v);
    else el.setAttribute(k, v === true ? "" : v);
  }
  for (const c of children) if (c) el.append(c);
  return el;
}
/** A pixel icon from rectangles ([x, y, w, h] on a small grid), in the button's own colour. */
function icon(size, rects) {
  const svg = document.createElementNS(SVG, "svg");
  svg.setAttribute("viewBox", `0 0 ${size} ${size}`);
  svg.setAttribute("width", "16");
  svg.setAttribute("height", "16");
  svg.setAttribute("aria-hidden", "true");
  svg.setAttribute("focusable", "false");
  svg.setAttribute("shape-rendering", "crispEdges");
  const path = document.createElementNS(SVG, "path");
  path.setAttribute("fill", "currentColor");
  path.setAttribute("d", rects.map(([x, y, w, hh]) => `M${x} ${y}h${w}v${hh}h-${w}z`).join(""));
  svg.append(path);
  return svg;
}
const ICONS = {
  pause: [[2, 1, 2, 6], [5, 1, 2, 6]],
  play: [[2, 1, 1, 6], [3, 2, 1, 4], [4, 2, 1, 4], [5, 3, 1, 2]],
  speaker: [[1, 3, 2, 2], [3, 2, 1, 4], [4, 1, 1, 6]],
  waves: [[6, 2, 1, 1], [6, 5, 1, 1], [7, 3, 1, 2]],
  mute: [[6, 2, 1, 1], [7, 3, 1, 1], [6, 4, 1, 1], [7, 5, 1, 1], [6.5, 3.5, 0, 0]],
  duck: [[1, 2, 6, 1], [2, 3, 4, 1], [3, 4, 2, 1], [1, 6, 6, 1]],
};

// Draws in whole device pixels; colours are cached because setting fillStyle parses the string.
function canvasSurface(ctx) {
  let last = null;
  return {
    fill(x, y, w, hh, c) {
      if (c !== last) { ctx.fillStyle = c; last = c; }
      ctx.fillRect(x, y, w, hh);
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

function forcedHour() {
  const forced = Number(new URLSearchParams(location.search).get("hour"));
  return Number.isInteger(forced) && forced >= 0 && forced < 24 && new URLSearchParams(location.search).has("hour") ? forced : new Date().getHours();
}
function randomSeed() {
  const a = new Uint32Array(1);
  crypto.getRandomValues(a);
  return a[0] || 1;
}
const coarse = () => matchMedia("(pointer: coarse)").matches;

/**
 * Puts Bin Run into `host`.
 * @param {HTMLElement} host where it goes: the hero street (`mode: "hero"`, laid over the street and its controls)
 *   or the 404 page's slot (`mode: "page"`, waiting for space or a tap)
 * @param {object} o
 * @param {"hero"|"page"} o.mode
 * @param {boolean} [o.start] start a run at once (otherwise: the hero shows a "Ready" card; the page waits)
 * @param {HTMLElement|null} [o.returnFocus] where focus goes back to when the game goes away
 * @param {() => void} [o.onLeave] the game's gone (hero: the demo comes back)
 */
export function mountBinRun(host, o) {
  const game = new BinRunGame(host, o);
  return { leave: () => game.leave(), destroy: () => game.destroy(), game };
}

/**
 * The home page's hidden run: lays the game over the hero street (`streetEl`) in place, with the demo (`demo`,
 * src/street/demo.js) paused behind it, and hands the street back exactly as it was. Not while the lorry's out.
 * `entry`: "link" for /#run (which, with reduced motion, waits for a press rather than starting by itself).
 */
export function heroRun(streetEl, demo, entry, done) {
  if (demo.lorryStart != null) { demo.say(G.busy()); done(); return; }
  const back = document.activeElement !== document.body ? document.activeElement : null;
  const pausedAt = now();
  demo.suspendedAt = pausedAt; // his clock stops: no nodding off behind the game
  streetEl.classList.add("is-game");
  for (const n of streetEl.children) n.inert = !n.classList.contains("street-note");
  return mountBinRun(streetEl, {
    mode: "hero", returnFocus: back,
    start: !(entry === "link" && matchMedia("(prefers-reduced-motion: reduce)").matches),
    onLeave() {
      for (const n of streetEl.children) n.inert = false;
      streetEl.classList.remove("is-game");
      // Every clock of his starts again where it stopped.
      const gap = now() - pausedAt;
      for (const k of ["lastActivity", "speechAt", "actingUntil", "pokedUntil", "lookUntil"]) demo[k] += gap;
      demo.walk.start += gap;
      demo.suspendedAt = null;
      if (location.hash === "#run") history.replaceState(null, "", location.pathname + location.search);
      done();
    },
  });
}

class BinRunGame {
  constructor(host, o) {
    this.host = host;
    this.mode = o.mode;
    this.onLeave = o.onLeave || (() => {});
    this.returnFocus = o.returnFocus || null;
    this.reduced = matchMedia("(prefers-reduced-motion: reduce)").matches;
    this.debug = !!window.__binRunDebug;
    this.phase = "off";
    this.run = new BinRun(1, { course: [] });
    this.clock = new Clock();
    this.previous = { distance: 0, y: 0 };
    this.actions = [];
    this.jumpPending = false;
    this.jumpHolders = new Set();
    this.downHolders = new Set();
    this.dust = [];
    this.lorryStart = null;
    this.crashTime = null;
    this.landedAt = -10;
    this.line = "";
    this.lineStart = 0;
    this.best = loadBest();
    this.bestAtStart = this.best;
    this.startPhase = skyPhase(forcedHour());
    this.sounds = new Sounds();
    this.raf = 0;
    this.lastDraw = 0;
    this.framesDrawn = 0;
    this.listeners = [];
    this.build();
    this.fit();
    if (this.debug) window.__binRun = this;
    if (o.start) this.start();
    else if (this.mode === "hero") { this.setPhase("ready"); this.focusPrimary(); }
    else this.setPhase("off");
  }

  // ---- the DOM ----

  build() {
    const hero = this.mode === "hero";
    const id = `binrun-${Math.random().toString(36).slice(2, 8)}`;
    this.canvas = h("canvas", { "aria-hidden": "true" });
    this.ctx = this.canvas.getContext("2d", { alpha: false });
    this.surface = canvasSurface(this.ctx);
    this.sizer = h("span", { class: "bubble-size", "aria-hidden": "true" });
    this.typedEl = h("span", { class: "bubble-typed", "aria-hidden": "true" });
    this.bubble = h("div", { class: "bubble binrun-bubble", hidden: true }, this.sizer, this.typedEl);
    this.card = h("div", { class: "binrun-card", hidden: true, role: "group" });
    this.help = h("p", { class: "sr-only", id: `${id}-help` },
      "Bin Run. Space, up arrow, or a tap: jump; hold it for a higher jump. Down arrow, swipe down, or the Duck button: duck, and fall faster in the air. P: pause. Escape: stop.");
    this.stage = h("div", {
      class: "binrun-stage", tabindex: "0", role: "application", "aria-roledescription": "game", "aria-label": "Bin Run",
      "aria-describedby": `${id}-help`,
    }, this.canvas, this.bubble, this.card);
    this.live = h("p", { class: "sr-only", "aria-live": "polite" });

    const button = (cls, label, ic, onclick, extra = {}) => {
      const b = h("button", { type: "button", class: `binrun-btn ${cls}`, onclick, ...extra });
      if (ic) b.append(ic);
      b.append(h("span", { class: "binrun-btn-label", text: label }));
      return b;
    };
    this.startBtn = button("binrun-start", "Have a run", icon(8, ICONS.play), () => this.start());
    this.pauseBtn = button("binrun-pause", "Pause", icon(8, ICONS.pause), () => (this.phase === "paused" ? this.resume() : this.pause()));
    this.soundBtn = button("binrun-sound", "Sound", icon(8, [...ICONS.speaker, ...ICONS.mute]), () => this.toggleSound(), { "aria-pressed": "false" });
    this.duckBtn = button("binrun-duck", "Duck", icon(8, ICONS.duck), null, { "aria-label": "Duck (hold)" });
    this.leaveBtn = button("binrun-leave", hero ? "Back to work" : "Stop", null, () => this.leave());
    const bar = h("div", { class: "binrun-bar" },
      h("div", { class: "binrun-bar-start" }, this.startBtn, this.pauseBtn, this.soundBtn),
      h("div", { class: "binrun-bar-end" }, this.duckBtn, this.leaveBtn));

    this.root = h("div", { class: `binrun binrun-${this.mode}` }, this.stage, bar, this.help, this.live);
    if (hero) {
      this.root.append(h("div", { class: "binrun-info" },
        h("p", { class: "binrun-title", text: "Bin Run" }),
        h("p", { class: "binrun-how binrun-how-keys", text: "Space or ↑ to jump (hold it to go higher), ↓ to duck. P pauses, Esc stops." }),
        h("p", { class: "binrun-how binrun-how-touch", text: "Tap to jump (hold to go higher). Swipe down or hold Duck to duck." })));
    }
    if (hero) this.host.append(this.root);
    else this.host.replaceChildren(this.root);

    // Keys: on the game itself (so Space only stops scrolling while it has focus), and releases anywhere.
    this.on(this.root, "keydown", (e) => this.keyDown(e));
    this.on(window, "keyup", (e) => this.keyUp(e));
    if (!hero) this.on(document, "keydown", (e) => this.pageKey(e));
    // Touch and the mouse on the picture; the Duck button.
    this.on(this.stage, "pointerdown", (e) => this.pointerDown(e));
    this.on(this.stage, "pointermove", (e) => this.pointerMove(e));
    this.on(this.stage, "pointerup", (e) => this.pointerUp(e));
    this.on(this.stage, "pointercancel", (e) => this.pointerUp(e));
    this.on(this.stage, "contextmenu", (e) => e.preventDefault());
    const duckDown = (e) => { e.preventDefault(); this.duckBtn.setPointerCapture?.(e.pointerId); this.holdDown("button", true); };
    const duckUp = () => this.holdDown("button", false);
    this.on(this.duckBtn, "pointerdown", duckDown);
    this.on(this.duckBtn, "pointerup", duckUp);
    this.on(this.duckBtn, "pointercancel", duckUp);
    this.on(this.duckBtn, "lostpointercapture", duckUp);
    this.on(this.duckBtn, "contextmenu", (e) => e.preventDefault());
    this.on(this.duckBtn, "keydown", (e) => { if ((e.key === " " || e.key === "Enter") && !e.repeat) { e.preventDefault(); e.stopPropagation(); this.holdDown("button", true); } });
    this.on(this.duckBtn, "keyup", (e) => { if (e.key === " " || e.key === "Enter") this.holdDown("button", false); });
    // Looking away pauses: another tab, another window, the game scrolled out of view.
    this.on(document, "visibilitychange", () => { if (document.hidden) { this.pause(); this.sounds.suspend(); } });
    this.on(window, "blur", () => this.pause());
    this.io = new IntersectionObserver(([e]) => { if (e.intersectionRatio < 0.5) this.pause(); }, { threshold: [0, 0.5, 1] });
    this.io.observe(this.stage);
    this.ro = new ResizeObserver(() => { this.fit(); this.drawOnce(); });
    this.ro.observe(this.stage);
    if (hero) this.ro.observe(this.host);
    this.reducedQuery = matchMedia("(prefers-reduced-motion: reduce)");
    this.on(this.reducedQuery, "change", () => { this.reduced = this.reducedQuery.matches; this.drawOnce(); });
  }

  on(target, type, fn, opts) {
    target.addEventListener(type, fn, opts);
    this.listeners.push(() => target.removeEventListener(type, fn, opts));
  }

  fit() {
    const width = this.stage.clientWidth || 360, height = this.stage.clientHeight || 216;
    const { cell } = gameMetrics(width, height);
    const dpr = Math.max(1, window.devicePixelRatio || 1);
    this.cellDev = Math.max(1, Math.round(cell * dpr));
    this.ecell = this.cellDev / dpr;
    this.cols = Math.max(40, Math.ceil(width / this.ecell));
    this.rows = Math.ceil(height / this.ecell);
    this.canvas.width = this.cols * this.cellDev;
    this.canvas.height = this.rows * this.cellDev;
    this.canvas.style.width = `${this.cols * this.ecell}px`;
    this.canvas.style.height = `${this.rows * this.ecell}px`;
    this.bubbleText = null;
    if (this.mode === "hero") {
      // Laid over the street, its labels and its controls, exactly: nothing on the page moves.
      const controls = this.host.querySelector(".street-controls");
      if (controls) this.root.style.height = `${controls.offsetTop + controls.offsetHeight}px`;
    }
  }

  setPhase(phase) {
    this.phase = phase;
    this.root.dataset.phase = phase;
    const playing = phase === "playing" || phase === "crashed";
    const up = phase !== "off";
    // While a run is up: no pull-to-refresh, no text selection; all of it back the moment it ends.
    document.documentElement.classList.toggle("binrun-on", up && phase !== "ready");
    this.startBtn.hidden = up;
    this.pauseBtn.hidden = !up || phase === "ready" || phase === "over";
    this.pauseBtn.disabled = phase === "crashed";
    this.soundBtn.hidden = false;
    this.duckBtn.hidden = !playing;
    this.leaveBtn.hidden = !up && this.mode === "page";
    const paused = phase === "paused";
    this.pauseBtn.querySelector(".binrun-btn-label").textContent = paused ? "Carry on" : "Pause";
    this.pauseBtn.replaceChild(icon(8, paused ? ICONS.play : ICONS.pause), this.pauseBtn.querySelector("svg"));
    this.renderCard();
    if (playing) this.loop(); else this.drawOnce();
  }

  renderCard() {
    const card = this.card;
    const show = (title, line, detail, primary, secondary, extra) => {
      const titleId = `${this.help.id}-card`;
      card.replaceChildren(
        h("p", { class: "binrun-card-title", id: titleId, text: title }),
        h("p", { class: "binrun-card-line", text: line }),
        detail ? h("p", { class: "binrun-card-detail", text: detail }) : null,
        h("div", { class: "binrun-card-buttons" },
          this.cardButton(primary[0], primary[1], primary[2], "is-primary"),
          this.cardButton(secondary[0], secondary[1], secondary[2]),
          extra || null));
      card.setAttribute("aria-labelledby", titleId);
      card.hidden = false;
    };
    switch (this.phase) {
      case "ready":
        show("Bin Run", "Ready when you are. Jump the bins, duck the gulls.", null, ["Start", "Space", () => this.start()], ["Back to work", "Esc", () => this.leave()]);
        break;
      case "paused":
        show("Paused", G.PAUSED, null, ["Carry on", "Space", () => this.resume()], ["Back to work", "Esc", () => this.leave()]);
        break;
      case "over": {
        const s = this.summary;
        this.shareBtn = h("button", { type: "button", class: "binrun-btn binrun-share", onclick: () => this.share() }, h("span", { class: "binrun-btn-label", text: "Share" }));
        show(s.verdict === "newBest" ? "New best!" : "Ouch", s.line, `Hauled ${scoreLabel(s.score)}   Best ${scoreLabel(s.best)}`,
          ["Again", "Space", () => this.again()], [this.mode === "hero" ? "Back to work" : "Stop", "Esc", () => this.leave()], this.shareBtn);
        break;
      }
      default:
        card.hidden = true;
        card.replaceChildren();
    }
  }

  cardButton(label, key, onclick, cls = "") {
    return h("button", { type: "button", class: `binrun-btn binrun-card-btn ${cls}`, onclick, "aria-keyshortcuts": key === "Space" ? "Space" : "Escape" },
      h("kbd", { class: "binrun-key", "aria-hidden": "true", text: key }), h("span", { text: label }));
  }

  focusPrimary() {
    const b = this.card.querySelector(".is-primary");
    if (b) b.focus({ preventScroll: true });
  }

  // ---- starting and stopping ----

  start() {
    if (this.phase === "playing") return;
    if (this.phase === "off" && document.activeElement && !this.root.contains(document.activeElement) && document.activeElement !== document.body) {
      this.returnFocus ||= document.activeElement;
    }
    const seed = this.debug && Number.isInteger(window.__binRunSeed) ? window.__binRunSeed >>> 0 : randomSeed();
    this.run = new BinRun(seed);
    this.clock = new Clock();
    const t = now();
    this.clock.resume(t);
    this.startedAt = t;
    this.previous = { distance: this.run.distance, y: this.run.y };
    this.actions = [];
    this.jumpPending = false;
    this.jumpHolders.clear();
    this.downHolders.clear();
    this.dust = [];
    this.lorryStart = null;
    this.crashTime = null;
    this.landedAt = -10;
    this.line = G.start();
    this.lineStart = t;
    this.bubbleText = null;
    this.best = loadBest();
    this.bestAtStart = this.best;
    this.startPhase = skyPhase(forcedHour());
    this.summary = null;
    this.setPhase("playing");
    this.stage.focus({ preventScroll: true });
    const r = this.stage.getBoundingClientRect();
    // All of it on screen, clear of the sticky header (the page's scroll-padding), at once: never scrolling mid-run.
    const top = parseFloat(getComputedStyle(document.documentElement).scrollPaddingTop) || 0;
    if (r.top < top || r.bottom > innerHeight) this.stage.scrollIntoView({ block: r.height + top > innerHeight ? "start" : "nearest", behavior: "instant" });
    this.announce("Bin Run started. " + this.line);
  }

  again() { this.start(); }

  pause(t = now()) {
    if (this.phase !== "playing") return;
    this.advance(t);
    if (this.phase !== "playing") return; // that last tick was a crash
    this.releaseAll();
    this.clock.pause();
    this.pausedAt = t;
    this.setPhase("paused");
    if (this.root.contains(document.activeElement) || document.activeElement === document.body) this.focusPrimary();
    this.announce("Paused.");
  }

  resume(t = now()) {
    if (this.phase !== "paused") return;
    this.clock.resume(t);
    // The paused time never happened, for his opening line and the lorry too.
    const gap = t - (this.pausedAt ?? t);
    this.lineStart += gap;
    if (this.lorryStart != null) this.lorryStart += gap;
    this.setPhase("playing");
    this.stage.focus({ preventScroll: true });
  }

  /** "Back to work": the page exactly as it was. */
  leave() {
    if (this.phase === "off" && this.mode === "page") return;
    if (this.phase === "crashed") this.finish();
    this.releaseAll();
    this.clock.pause();
    cancelAnimationFrame(this.raf);
    this.raf = 0;
    this.sounds.suspend();
    const focus = this.returnFocus;
    this.returnFocus = null;
    if (this.mode === "hero") {
      this.setPhase("off");
      this.destroy();
      this.onLeave();
    } else {
      this.run = new BinRun(1, { course: [] });
      this.setPhase("off");
      this.onLeave();
    }
    if (focus && focus.isConnected) focus.focus({ preventScroll: true });
    else if (this.mode === "page") this.startBtn.focus({ preventScroll: true });
  }

  destroy() {
    cancelAnimationFrame(this.raf);
    this.raf = 0;
    for (const off of this.listeners) off();
    this.listeners = [];
    this.io.disconnect();
    this.ro.disconnect();
    document.documentElement.classList.remove("binrun-on");
    this.root.remove();
    if (window.__binRun === this) delete window.__binRun;
  }

  toggleSound() {
    if (this.sounds.on) this.sounds.disable();
    else this.sounds.enable();
    this.soundBtn.setAttribute("aria-pressed", String(this.sounds.on));
    this.soundBtn.replaceChild(icon(8, [...ICONS.speaker, ...(this.sounds.on ? ICONS.waves : ICONS.mute)]), this.soundBtn.querySelector("svg"));
    if (this.phase === "playing") this.stage.focus({ preventScroll: true });
  }

  announce(text) { this.live.textContent = text; }

  // ---- input ----

  pressJump(source, t = now()) {
    if (this.phase !== "playing") return;
    this.advance(t);
    if (this.phase !== "playing") return;
    if (this.jumpHolders.size === 0) { this.jumpPending = true; this.actions.push([this.run.tick, "jumpDown"]); }
    this.jumpHolders.add(source);
  }

  releaseJump(source, t = now()) {
    if (!this.jumpHolders.has(source)) return;
    if (this.phase === "playing") this.advance(t);
    this.jumpHolders.delete(source);
    if (this.jumpHolders.size === 0) this.actions.push([this.run.tick, "jumpUp"]);
  }

  holdDown(source, down, t = now()) {
    if (down) {
      if (this.phase !== "playing" || this.downHolders.has(source)) return;
      this.advance(t);
      if (this.phase !== "playing") return;
      if (this.downHolders.size === 0) this.actions.push([this.run.tick, "downDown"]);
      this.downHolders.add(source);
    } else {
      if (!this.downHolders.has(source)) return;
      if (this.phase === "playing") this.advance(t);
      this.downHolders.delete(source);
      if (this.downHolders.size === 0) this.actions.push([this.run.tick, "downUp"]);
    }
  }

  releaseAll() {
    if (this.jumpHolders.size) this.actions.push([this.run.tick, "jumpUp"]);
    if (this.downHolders.size) this.actions.push([this.run.tick, "downUp"]);
    this.jumpHolders.clear();
    this.downHolders.clear();
    this.jumpPending = false;
    this.touch = null;
  }

  keyDown(e) {
    if (e.metaKey || e.ctrlKey || e.altKey) return;
    const key = e.key, t = now();
    const onButton = e.target instanceof HTMLButtonElement;
    const activate = key === " " || key === "Enter";
    // Buttons answer Space and Return themselves.
    if (onButton && activate) return;
    const jumpKey = key === " " || key === "ArrowUp" || key === "Spacebar";
    switch (this.phase) {
      case "playing":
        if (jumpKey) { e.preventDefault(); if (!e.repeat) this.pressJump(key === "ArrowUp" ? "up" : "space", t); }
        else if (key === "ArrowDown") { e.preventDefault(); if (!e.repeat) this.holdDown("down", true, t); }
        else if (key === "p" || key === "P" || key === "Escape") { e.preventDefault(); this.pause(t); }
        break;
      case "paused":
        if (key === "p" || key === "P" || key === " " || key === "Enter") { e.preventDefault(); this.resume(); }
        else if (key === "Escape") { e.preventDefault(); this.leave(); }
        else if (jumpKey || key === "ArrowDown") e.preventDefault();
        break;
      case "over": case "ready":
        if ((key === " " || key === "Enter") && !e.repeat) { e.preventDefault(); this.start(); }
        else if (key === "Escape") { e.preventDefault(); this.leave(); }
        else if (jumpKey || key === "ArrowDown") e.preventDefault();
        break;
      case "crashed":
        if (key === "Escape") { e.preventDefault(); this.leave(); }
        else if (jumpKey || key === "ArrowDown") e.preventDefault();
        break;
      case "off":
        if ((key === " " || key === "ArrowUp") && !e.repeat && !onButton) { e.preventDefault(); this.start(); }
        break;
    }
  }

  keyUp(e) {
    const t = now();
    if (e.key === " " || e.key === "Spacebar") this.releaseJump("space", t);
    else if (e.key === "ArrowUp") this.releaseJump("up", t);
    else if (e.key === "ArrowDown") this.holdDown("down", false, t);
  }

  /** The 404 page: Space anywhere (not on a link or a button) has a run, the way the dinosaur does. */
  pageKey(e) {
    if (this.phase !== "off" || e.defaultPrevented || e.metaKey || e.ctrlKey || e.altKey || e.repeat) return;
    if (e.key !== " " && e.key !== "Spacebar") return;
    const t = e.target;
    if (t !== document.body && t !== document.documentElement && !this.root.contains(t)) return;
    if (t instanceof HTMLButtonElement) return;
    e.preventDefault();
    this.start();
  }

  // Touch: a tap or a press-and-hold jumps (hold for higher); a swipe down ducks (and falls fast in the air). The
  // first 40 ms of a touch decide which, so a swipe meant as a duck never jumps first; a tap jumps as it lifts.
  // The mouse jumps at once, like the app's click.
  pointerDown(e) {
    if (e.button > 0) return;
    if (this.phase === "off" || this.phase === "ready") { e.preventDefault(); this.start(); return; }
    if (this.phase !== "playing") return;
    e.preventDefault();
    this.stage.setPointerCapture?.(e.pointerId);
    if (document.activeElement !== this.stage) this.stage.focus({ preventScroll: true });
    if (e.pointerType === "mouse") { this.pressJump("mouse"); return; }
    const touch = { id: e.pointerId, x: e.clientX, y: e.clientY, mode: "deciding" };
    this.touch = touch;
    touch.timer = setTimeout(() => { if (this.touch === touch && touch.mode === "deciding") { touch.mode = "jump"; this.pressJump("touch"); } }, 40);
  }

  pointerMove(e) {
    const touch = this.touch;
    if (!touch || touch.id !== e.pointerId || this.phase !== "playing") return;
    const dy = e.clientY - touch.y, dx = Math.abs(e.clientX - touch.x);
    if (touch.mode !== "duck" && dy > (touch.mode === "deciding" ? 12 : 24) && dy > dx) {
      clearTimeout(touch.timer);
      if (touch.mode === "jump") this.releaseJump("touch");
      touch.mode = "duck";
      this.holdDown("swipe", true);
    }
  }

  pointerUp(e) {
    if (e.pointerType === "mouse") { this.releaseJump("mouse"); return; }
    const touch = this.touch;
    if (!touch || touch.id !== e.pointerId) return;
    clearTimeout(touch.timer);
    this.touch = null;
    if (touch.mode === "deciding" && e.type === "pointerup" && this.phase === "playing") {
      // A quick tap: pressed and let go before the next tick, a short jump.
      this.pressJump("touch");
      this.releaseJump("touch");
    } else if (touch.mode === "jump") this.releaseJump("touch");
    else if (touch.mode === "duck") this.holdDown("swipe", false);
  }

  // ---- the loop ----

  /** Runs the ticks owed up to `t`. */
  advance(t) {
    if (this.phase !== "playing") return;
    const n = this.clock.ticks(t);
    for (let i = 0; i < n; i++) {
      this.previous = { distance: this.run.distance, y: this.run.y };
      const input = { jumpPressed: this.jumpPending, jumpHeld: this.jumpHolders.size > 0, downHeld: this.downHolders.size > 0 };
      this.jumpPending = false;
      for (const ev of this.run.step(input)) this.handle(ev, t);
      if (this.run.crashed) {
        this.crashTime = t;
        this.releaseAll();
        this.setPhase("crashed");
        break;
      }
    }
  }

  handle(ev, t) {
    switch (ev.type) {
      case EVENT.jumped: this.sounds.play("hop"); break;
      case EVENT.landed: {
        this.landedAt = t;
        this.sounds.play("land");
        this.dust = this.dust.filter((d) => t - d.born <= 0.4);
        const x = this.run.distance / U, base = Math.floor(this.run.y / U);
        for (const [dx, vx, vy] of [[6, -9, 9], [8, -14, 5], [16, 6, 8], [18, 11, 4]]) this.dust.push({ x: x + dx, y: base, vx, vy, born: t });
        break;
      }
      case EVENT.bag: this.sounds.play("grab"); break;
      case EVENT.hit: this.sounds.play("bump"); break;
      case EVENT.milestone:
        this.lorryStart = t;
        this.sounds.play("honk");
        this.announce(`${scoreLabel(this.run.score)}. The lorry's going by.`);
        break;
    }
  }

  /** The run's over: note it, work out his line, show the card. */
  finish() {
    const score = this.run.score;
    const previous = loadBest();
    const v = verdict(score, previous, this.run.crashedInto?.id === 0);
    if (score > previous) saveBest(score);
    this.best = Math.max(previous, score);
    this.summary = { score, best: this.best, verdict: v, line: G.over(v, scoreLabel(score)) };
    if (v === "newBest") this.sounds.play("best");
    this.setPhase("over");
    this.focusPrimary();
    this.announce(`${this.summary.verdict === "newBest" ? "New best!" : "Ouch."} ${this.summary.line} Hauled ${scoreLabel(score)}, best ${scoreLabel(this.best)}.`);
  }

  loop() {
    if (this.raf) return;
    const frame = () => {
      this.raf = 0;
      if (this.phase !== "playing" && this.phase !== "crashed") return;
      const t = now();
      this.advance(t);
      if (this.phase === "crashed" && t - this.crashTime >= OVER_DELAY) { this.finish(); return; }
      // Up to 60 frames a second (a 120 Hz screen draws every other refresh).
      if (t - this.lastDraw >= 1 / 60 - 0.004) { this.draw(t); this.lastDraw = t; }
      this.raf = requestAnimationFrame(frame);
    };
    this.raf = requestAnimationFrame(frame);
  }

  drawOnce() { this.draw(now()); }

  draw(t) {
    this.framesDrawn++;
    const playing = this.phase === "playing";
    const alpha = playing ? this.clock.alpha : 1;
    const run = this.run;
    const distance = this.previous.distance + (run.distance - this.previous.distance) * alpha;
    const height = this.previous.y + (run.y - this.previous.y) * alpha;
    const over = this.phase === "over";
    const out = drawGame(this.surface, {
      cols: this.cols, rows: this.rows, cell: this.cellDev, run, distance, height,
      skyPhase: this.startPhase + run.milestones, t, landedAgo: t - this.landedAt,
      crashAgo: over ? 9 : this.crashTime != null ? t - this.crashTime : null,
      lorryElapsed: this.lorryStart != null && t - this.lorryStart < 3.4 ? t - this.lorryStart : null,
      dust: this.dust, reduced: this.reduced, best: this.bestAtStart, resting: this.phase === "paused" || over || this.phase === "ready",
      idle: this.phase === "off" || this.phase === "ready",
    });
    this.drawLine(t, out.crabCentre);
  }

  /** His opening line in the street's speech bubble, typed out, for the first three seconds. */
  drawLine(t, crabCentre) {
    const since = t - this.lineStart;
    const show = (this.phase === "playing" || this.phase === "paused") && since < LINE_TIME && this.line;
    const b = this.bubble;
    if (!show) { if (!b.hidden) b.hidden = true; this.bubbleText = null; return; }
    if (this.bubbleText !== this.line) {
      this.bubbleText = this.line;
      b.hidden = false;
      this.sizer.textContent = this.line;
      this.lastTyped = -1;
      this.bubbleW = b.offsetWidth;
    }
    const typed = this.reduced ? this.line.length : Math.min(this.line.length, Math.floor(since / 0.022));
    if (typed !== this.lastTyped) { this.typedEl.textContent = this.line.slice(0, typed); this.lastTyped = typed; }
    const stageW = this.stage.clientWidth;
    const centre = crabCentre * this.ecell;
    const left = Math.round(Math.min(Math.max(6, centre - this.bubbleW / 2), stageW - this.bubbleW - 6));
    b.style.transform = `translateX(${left}px)`;
    b.style.setProperty("--tail", `${Math.round(Math.min(Math.max(12, centre - left - 6), this.bubbleW - 24))}px`);
  }

  // ---- sharing ----

  async share() {
    const text = `I hauled ${scoreLabel(this.summary.score)} on Bin Run. ${SHARE_URL}`;
    const label = this.shareBtn.querySelector(".binrun-btn-label");
    try {
      if (navigator.share && coarse()) { await navigator.share({ text }); return; }
      await navigator.clipboard.writeText(text);
      label.textContent = "Copied";
      this.announce("Copied to the clipboard.");
    } catch (err) {
      if (err && err.name === "AbortError") return;
      label.textContent = "Couldn't copy";
    }
  }
}

export { gameLayout };
