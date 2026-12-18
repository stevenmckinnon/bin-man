// The demo's rules: the app's loop (look, tick, kerb, collect, put back) on pretend bins. Plain JavaScript,
// no React: the canvas reads it every frame, and the React controls subscribe for the few changes they show.
// Behaviour follows the app's BinManModel (poke escalation, the seagull on the 15th poke, nodding off).

import { BIN_WIDTH, LORRY_BUDGET, StreetLayout, Walk, bagsFor, binsThatFit, levelFor } from "./scene.js";
import * as L from "./lines.js";

// Which bins a narrow street keeps (a phone shows five: caches, downloads, Xcode, the Trash, big files); the rest
// join as it widens, in this order, and always stand in the app's order.
const PRIORITY = ["caches", "downloads", "xcode", "trash", "bigfiles", "projects", "leftovers", "aitools", "logs", "packages", "backups"];
const POKES_FOR_SEAGULL = 15;
const SLEEP_AFTER = 45;
const now = () => performance.now() / 1000;

export class Demo {
  constructor(bins, { hour, reduced = false }) {
    this.all = bins.map((b) => ({ id: b.id, short: b.short, name: b.name, nick: b.nick, safety: b.safety, bytes: b.demo, ticked: false }));
    this.hour = hour;
    this.reduced = reduced;
    this.layout = null;
    this.visible = this.all;
    this.selected = null;
    this.walk = new Walk(0, 0, now());
    this.speech = "";
    this.speechAt = now();
    this.acting = null;
    this.actingUntil = 0;
    this.pokedUntil = 0;
    this.sleeping = false;
    this.lastActivity = now();
    this.sessionPokes = 0;
    this.recentPokes = [];
    this.seagullUntil = 0;
    this.lorryStart = null;
    this.lorryBags = {};
    this.hauled = 0;
    this.lastHaul = null;
    this.lookUntil = 0;
    this.saidScroll = false;
    this.timers = new Set();
    this.listeners = new Set();
    this.version = 0;
    this.snap = null;
  }

  // ---- subscription (for React) ----
  subscribe = (fn) => { this.listeners.add(fn); return () => this.listeners.delete(fn); };
  getSnapshot = () => {
    if (!this.snap || this.snap.version !== this.version) {
      const kerb = this.all.filter((b) => b.ticked);
      this.snap = {
        version: this.version,
        speech: this.speech,
        visible: this.visible.map((b) => ({ ...b })),
        selected: this.selected,
        kerbCount: kerb.length,
        kerbBytes: kerb.reduce((s, b) => s + b.bytes, 0),
        hauled: this.hauled,
        canPutBack: !!this.lastHaul && this.lorryStart == null,
        collecting: this.lorryStart != null,
      };
    }
    return this.snap;
  };
  changed() { this.version++; for (const fn of this.listeners) fn(); }
  later(seconds, fn) {
    const id = setTimeout(() => { this.timers.delete(id); fn(); }, seconds * 1000);
    this.timers.add(id);
  }
  dispose() { for (const id of this.timers) clearTimeout(id); this.timers.clear(); }

  // ---- layout ----
  setLayout(cols, rows) {
    const count = binsThatFit(cols);
    const keep = new Set(PRIORITY.slice(0, count));
    this.visible = this.all.filter((b) => keep.has(b.id));
    this.layout = new StreetLayout(cols, rows, this.visible.length);
    if (this.selected && !keep.has(this.selected)) this.selected = null;
    const x = this.target();
    this.walk = new Walk(x, x, now());
    this.changed();
  }
  index(id) { return this.visible.findIndex((b) => b.id === id); }
  target() {
    const i = this.selected ? this.index(this.selected) : -1;
    return i >= 0 ? this.layout.stand(i).x : this.layout.middle;
  }
  retarget() {
    const t = now();
    this.walk = new Walk(this.walk.position(t, this.reduced), this.target(), t);
  }
  crabX(t = now()) { return this.walk.position(t, this.reduced); }
  arrived(t = now()) { return Math.abs(this.crabX(t) - this.walk.to) < 0.5; }

  // ---- him ----
  say(line) { this.speech = line; this.speechAt = now(); this.changed(); }
  act(mood, seconds) { this.acting = mood; this.actingUntil = now() + seconds; }
  get mood() {
    const t = now();
    if (this.actingUntil > t) return this.acting;
    if (this.pokedUntil > t) return "poked";
    if (this.sleeping) return "sleeping";
    return "idle";
  }
  /** Something happened. Returns true if he was asleep and has just woken. */
  touch() {
    this.lastActivity = now();
    if (!this.sleeping) return false;
    this.sleeping = false;
    this.say(L.wake());
    return true;
  }
  greet() { this.say(L.greeting(this.hour)); }

  choose(id) {
    if (this.lorryStart != null) return;
    const woke = this.touch();
    if (this.selected === id && !woke) return;
    this.selected = id;
    this.retarget();
    const bin = this.all.find((b) => b.id === id);
    if (woke) return this.changed();
    if (bin.bytes <= 0) this.say(L.say("nothing", ["Nothing worth binning here.", "Empty. I checked twice.", "Not a crumb. Lovely.", "Clean as a whistle."]));
    else this.say(L.lid(id, bin.bytes));
    if (bin.bytes > 5e9 && bin.id !== "trash") this.act("wincing", 1.2);
    else this.act("glancing", 1.2);
  }

  toggle(id) {
    if (this.lorryStart != null) return;
    this.touch();
    const bin = this.all.find((b) => b.id === id);
    if (this.selected !== id) { this.selected = id; this.retarget(); }
    if (bin.id === "trash") { this.act("sheepish", 1.6); return this.say(L.trashTick()); }
    if (bin.bytes <= 0) return this.say("Nothing in there to put out. Lovely and tidy.");
    bin.ticked = !bin.ticked;
    if (bin.ticked) {
      const kerb = this.all.filter((b) => b.ticked);
      const total = kerb.reduce((s, b) => s + b.bytes, 0);
      this.act(total > 20e9 ? "whistling" : "glancing", total > 20e9 ? 2.2 : 1.0);
      this.say(L.putOut(kerb.length, total));
    } else {
      this.say(L.takenBackIn());
    }
  }

  collect() {
    if (this.lorryStart != null) return;
    this.touch();
    const kerb = this.all.filter((b) => b.ticked);
    if (!kerb.length) return this.say(L.kerbEmpty());
    const total = kerb.reduce((s, b) => s + b.bytes, 0);
    this.lastHaul = kerb.map((b) => ({ id: b.id, bytes: b.bytes }));
    this.lorryBags = Object.fromEntries(kerb.map((b) => [b.id, bagsFor(b.bytes)]));
    for (const b of kerb) { b.bytes = 0; b.ticked = false; }
    const skip = this.all.find((b) => b.id === "trash");
    skip.bytes += total;
    this.hauled += total;
    const done = () => {
      this.lorryStart = null;
      this.lorryBags = {};
      this.act("happy", 2.2);
      this.say(L.collected(total, kerb.length));
    };
    if (this.reduced) return done();
    this.lorryStart = now();
    this.act("waving", LORRY_BUDGET);
    this.say(L.collecting());
    this.later(LORRY_BUDGET + 0.2, done);
  }

  putBack() {
    if (!this.lastHaul || this.lorryStart != null) return;
    this.touch();
    let total = 0;
    for (const { id, bytes } of this.lastHaul) { this.all.find((b) => b.id === id).bytes += bytes; total += bytes; }
    const skip = this.all.find((b) => b.id === "trash");
    skip.bytes = Math.max(0, skip.bytes - total);
    this.hauled = Math.max(0, this.hauled - total);
    const count = this.lastHaul.length;
    this.lastHaul = null;
    this.act("sheepish", 2.0);
    this.say(L.putBack(count));
  }

  skipLorry() {
    if (this.lorryStart == null) return;
    this.lorryStart = now() - 99;
  }

  poke() {
    const wasAsleep = this.sleeping;
    this.lastActivity = now();
    this.sleeping = false;
    const t = now();
    this.recentPokes = this.recentPokes.filter((p) => t - p < 8).concat(t);
    this.sessionPokes += 1;
    if (this.sessionPokes === POKES_FOR_SEAGULL && !wasAsleep) {
      const until = t + 9;
      this.seagullUntil = until;
      this.act("wincing", 1.2);
      this.say(L.seagull());
      this.later(9, () => { if (this.seagullUntil === until) { this.seagullUntil = 0; this.say(L.seagullLeaves()); } });
    } else if (wasAsleep) {
      this.say(L.wake());
    } else if (this.sessionPokes === 10) {
      this.say(L.runClue);
    } else if (this.recentPokes.length >= 6) {
      this.say(L.pokedTooMuch());
      this.recentPokes = [];
    } else if (this.lorryStart == null) {
      this.say(L.poke(this.hour));
    }
    this.pokedUntil = t + 0.7;
    this.changed();
  }

  download() { this.touch(); this.act("happy", 2.4); this.say(L.downloaded()); }
  shared() { this.touch(); this.act("happy", 2.0); this.say(L.shared()); }

  scrolled() {
    if (this.sleeping) return;
    this.lookUntil = now() + 1.4;
    if (!this.saidScroll && now() - this.speechAt > 5 && this.lorryStart == null) {
      this.saidScroll = true;
      this.say(L.scrolled());
    }
  }

  /** Per-frame housekeeping; returns whether something is moving (so the canvas runs at 30 fps). */
  tick() {
    const t = now();
    if (this.suspendedAt) return false; // Bin Run is up (src/game/play.js: heroRun)
    if (!this.sleeping && this.mood === "idle" && this.lorryStart == null && t - this.lastActivity > SLEEP_AFTER) {
      this.sleeping = true;
      this.say(L.asleep());
    }
    const typing = t < this.speechAt + this.speech.length * 0.022 + 0.1;
    return t < this.walk.arrival() || typing || this.lorryStart != null || this.actingUntil > t || this.seagullUntil > t || this.lookUntil > t;
  }

  typed(t = now()) { return this.reduced ? this.speech.length : Math.max(0, Math.floor((t - this.speechAt) / 0.022)); }

  /** The scene for drawStreet. */
  scene(t, hour, minute) {
    const layout = this.layout;
    const x = this.crabX(t);
    const arrived = Math.abs(x - this.walk.to) < 0.5;
    const sel = this.selected ? this.index(this.selected) : -1;
    const side = arrived && sel >= 0 ? layout.stand(sel).side : 0;
    const look = this.lookUntil > t && !this.sleeping ? { x: 0, y: 1 } : null;
    return {
      layout,
      t: this.reduced ? 0.4 : t,
      frozen: this.reduced,
      hour,
      minute,
      life: !this.reduced,
      bins: this.visible.map((b, i) => ({
        safety: b.safety,
        level: levelFor(b.bytes),
        open: i === sel && arrived,
        selected: i === sel,
        bags: b.ticked ? bagsFor(b.bytes) : 0,
        bagsAwaitingLorry: this.lorryBags[b.id] || 0,
        crabSide: i === sel && arrived ? side : 0,
      })),
      crab: { x: Math.round(x), mood: this.mood, walking: !arrived, side, look },
      lorryElapsed: this.lorryStart != null ? t - this.lorryStart : null,
      seagullOnHead: this.seagullUntil > t,
    };
  }

  /** Which bin a grid point is over, if any. */
  binAt(col, row) {
    const l = this.layout;
    for (let i = 0; i < this.visible.length; i++) {
      const x = l.binX(i);
      if (col >= x - 1 && col < x + BIN_WIDTH + 1 && row >= l.binY - 4 && row < l.kerbRow) return this.visible[i].id;
    }
    return null;
  }
}
