// Bin Run's six sounds, synthesized exactly as the app does it (Sources/BinManCore/Chiptune.swift): square,
// triangle and 15-bit LFSR noise voices with short envelopes, softened, faded at both ends and scaled to each
// effect's peak. Rendered into Web Audio buffers on first use; no audio files. Off by default: the AudioContext is
// only made when someone turns the sound on (a user gesture), and nothing plays while it's off.

const RATE = 44100;

class Synth {
  constructor() { this.buffer = new Float32Array(0); this.length = 0; this.lfsr = 0x7fff; }
  ensure(n) {
    if (this.buffer.length >= n) { this.length = Math.max(this.length, n); return; }
    const b = new Float32Array(Math.max(n, this.buffer.length * 2));
    b.set(this.buffer);
    this.buffer = b;
    this.length = Math.max(this.length, n);
  }
  static envelope(t, length, attack, release, decay) {
    const a = attack > 0 ? Math.min(1, t / attack) : 1;
    const r = release > 0 ? Math.min(1, Math.max(0, (length - t) / release)) : 1;
    return a * r * (decay != null ? Math.exp(-decay * t) : 1);
  }
  tone(start, length, f0, f1, gain, { attack = 0.003, release = 0.012, decay = null, wobble = null }, wave) {
    const first = Math.floor(start * RATE), count = Math.floor(length * RATE);
    this.ensure(first + count);
    let phase = 0;
    for (let i = 0; i < count; i++) {
      const t = i / RATE;
      let f = f0 + (f1 - f0) * (t / length);
      if (wobble) f *= 1 + wobble[1] * Math.sin(2 * Math.PI * wobble[0] * t);
      phase = (phase + f / RATE) % 1;
      this.buffer[first + i] += wave(phase) * gain * Synth.envelope(t, length, attack, release, decay);
    }
  }
  square(start, length, f0, f1, gain, duty, o = {}) { this.tone(start, length, f0, f1, gain, o, (p) => (p < duty ? 1 : -1)); }
  triangle(start, length, f0, f1, gain, o = {}) { this.tone(start, length, f0, f1, gain, o, (p) => (p < 0.5 ? 4 * p - 1 : 3 - 4 * p)); }
  noise(start, length, gain, { attack = 0.002, release = 0.01, decay = null, lowpass = 1 } = {}) {
    const first = Math.floor(start * RATE), count = Math.floor(length * RATE);
    this.ensure(first + count);
    let smooth = 0;
    const makeUp = lowpass < 1 ? Math.min(4, 1 / Math.sqrt(lowpass)) : 1;
    for (let i = 0; i < count; i++) {
      const bit = (this.lfsr ^ (this.lfsr >> 1)) & 1;
      this.lfsr = (this.lfsr >> 1) | (bit << 14);
      const raw = (this.lfsr & 1) === 1 ? 1 : -1;
      smooth += (raw - smooth) * lowpass;
      const t = i / RATE;
      this.buffer[first + i] += smooth * gain * Synth.envelope(t, length, attack, release, decay) * makeUp;
    }
  }
  finish(peak) {
    const pad = Math.floor(0.004 * RATE);
    const out = new Float32Array(pad + this.length + pad * 3);
    let y = 0;
    for (let i = 0; i < this.length; i++) { y += (this.buffer[i] - y) * 0.45; out[pad + i] = y; }
    const fade = Math.floor(0.003 * RATE);
    for (let i = 0; i < Math.min(fade, out.length); i++) { const g = i / fade; out[i] *= g; out[out.length - 1 - i] *= g; }
    let loudest = 0;
    for (const v of out) loudest = Math.max(loudest, Math.abs(v));
    if (loudest > 0) { const k = peak / loudest; for (let i = 0; i < out.length; i++) out[i] *= k; }
    return out;
  }
}

const RECIPES = {
  // A quick upward blip.
  hop: [0.16, (s) => s.square(0, 0.07, 380, 760, 0.5, 0.25, { attack: 0.002, release: 0.02 })],
  // A soft tick, like a claw on a paving slab.
  land: [0.11, (s) => { s.noise(0, 0.04, 0.5, { decay: 90, lowpass: 0.25 }); s.triangle(0, 0.05, 180, 120, 0.5, { decay: 60 }); }],
  // Two bright notes: got it.
  grab: [0.2, (s) => { s.square(0, 0.05, 988, 988, 0.4, 0.25, { decay: 20 }); s.square(0.05, 0.09, 1319, 1319, 0.4, 0.25, { decay: 14 }); }],
  // A thud and a sad slide down.
  bump: [0.26, (s) => {
    s.noise(0, 0.08, 0.7, { decay: 35, lowpass: 0.12 });
    s.triangle(0, 0.1, 140, 70, 0.8, { decay: 18 });
    s.square(0.08, 0.32, 520, 180, 0.3, 0.5, { attack: 0.01, release: 0.08 });
  }],
  // The lorry's two-tone horn, short and polite.
  honk: [0.2, (s) => {
    for (const [at, len] of [[0, 0.14], [0.2, 0.22]]) {
      s.square(at, len, 311, 311, 0.35, 0.4, { attack: 0.01, release: 0.04 });
      s.square(at, len, 392, 392, 0.3, 0.4, { attack: 0.01, release: 0.04 });
    }
  }],
  // A little climb and a held note.
  best: [0.28, (s) => {
    for (const [f, at, len] of [[523.25, 0, 0.08], [659.25, 0.09, 0.08], [783.99, 0.18, 0.08], [1046.5, 0.27, 0.36]]) {
      s.square(at, len, f, f, 0.3, 0.25, { decay: len > 0.2 ? 3 : 9 });
      s.triangle(at, len, f / 2, f / 2, 0.5, { decay: 4 });
    }
  }],
};

/** One effect as samples at 44.1 kHz (exported for the tests). */
export function render(name) {
  const [peak, recipe] = RECIPES[name];
  const s = new Synth();
  recipe(s);
  return s.finish(peak);
}

export const EFFECTS = Object.keys(RECIPES);

/** The sound board: silent until `enable()` (from a click or key press), then plays effects by name. */
export class Sounds {
  constructor() { this.on = false; this.ctx = null; this.buffers = new Map(); this.volume = 0.8; }
  enable() {
    if (!this.ctx) {
      const AC = window.AudioContext || window.webkitAudioContext;
      if (!AC) return false;
      this.ctx = new AC();
      this.gain = this.ctx.createGain();
      this.gain.gain.value = this.volume;
      this.gain.connect(this.ctx.destination);
    }
    if (this.ctx.state === "suspended") this.ctx.resume().catch(() => {});
    this.on = true;
    return true;
  }
  disable() { this.on = false; }
  suspend() { if (this.ctx && this.ctx.state === "running") this.ctx.suspend().catch(() => {}); }
  play(name) {
    if (!this.on || !this.ctx || !RECIPES[name]) return;
    if (this.ctx.state === "suspended") this.ctx.resume().catch(() => {});
    let buffer = this.buffers.get(name);
    if (!buffer) {
      const data = render(name);
      buffer = this.ctx.createBuffer(1, data.length, RATE);
      buffer.copyToChannel(data, 0);
      this.buffers.set(name, buffer);
    }
    const src = this.ctx.createBufferSource();
    src.buffer = buffer;
    src.connect(this.gain);
    src.start();
  }
}
