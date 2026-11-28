// The Bin Man: an 8-bit hermit crab in a hi-vis vest on a 24 × 16 grid, ported from the app's
// Sources/BinMan/CrabView.swift (PixelCrab). Same cells, same colours, same moods, same frame maths, so
// the crab on the website is the crab in the app. Drawing goes through a surface with one method,
// fill(x, y, w, h, colour), in whatever units the caller likes (device pixels for the canvas, grid cells
// for the build-time SVGs).

export const CRAB_COLS = 24;
export const CRAB_ROWS = 16;

// Colour layers, painted in this order (props held in a claw sit behind it, their details in front).
export const TONES = {
  shadow: "rgba(0,0,0,0.18)",
  board: "#9E6E3D",
  radio: "#383D45",
  shade: "#AD3D29",
  shell: "#E36140",
  light: "#F78C66",
  vest: "#CCED33",
  reflector: "#DBE0EB",
  paper: "#FAFAF5",
  metal: "#B3BDC7",
  white: "#FCF7ED",
  ink: "#1C171A",
  blush: "#FF8C9E",
  sparkle: "#FFD14D",
  sweat: "#73CCFF",
  dots: "#8E8E93",
  lamp: "#FF4D38",
};
const ORDER = Object.keys(TONES);
const OUTLINED = ["shade", "shell", "light", "vest", "reflector", "white", "ink", "blush", "board", "paper", "metal", "radio"];

export const MOODS = [
  "idle", "scanning", "thinking", "happy", "worried", "sleeping", "poked", "glancing", "whistling",
  "wincing", "waving", "sheepish", "onRadio", "clipboard", "holdingUp",
];

const PINCER_OPEN = ["X.X", "X.X", "XXX", ".X."];
const PINCER_SHUT = [".X.", "XXX", "XXX", ".X."];
const mod = (a, n) => ((a % n) + n) % n;

/**
 * @param {object} o
 * @param {number} o.t seconds (any clock)
 * @param {string} o.mood one of MOODS
 * @param {boolean} [o.frozen] a still frame
 * @param {boolean} [o.walking] legs alternate whatever the mood
 * @param {boolean} [o.fixedX] something else moves him, so no scuttling on the spot
 * @param {boolean} [o.outlined] dark outline, for busy backgrounds
 * @param {number} [o.facing] -1 left, 1 right, 0 ahead
 * @param {number} [o.reach] reaching up with the claw on this side to hold a bin
 * @param {{x:number,y:number}|null} [o.look] where his eyes go, overriding the mood (the website's scroll glance)
 * @param {object} [o.pose] a Bin Run pose (src/game/poses.js): overrides the mood's body language through these hooks
 */
export function drawCrab(surface, o, cell, ox, oy) {
  const t = o.t, mood = o.mood, frozen = !!o.frozen;
  const f8 = Math.floor(t * 8), f4 = Math.floor(t * 4);
  const facing = o.facing || 0, reach = o.reach || 0, P = o.pose;

  let dx = 0;
  if (mood === "scanning") dx = o.fixedX ? 0 : Math.round(Math.sin(t * 2.4) * 3);
  else if (mood === "worried") dx = f8 % 6 === 0 ? 1 : 0;
  else if (mood === "wincing") dx = -1;

  let dy = 0;
  if (P) dy = P.dy;
  else if (!frozen) {
    switch (mood) {
      case "happy": dy = [0, -1, -3, -4, -3, -1, 0, 0][Math.floor(t * 10) % 8]; break;
      case "poked": dy = -2; break;
      case "scanning": dy = f8 % 2 === 0 ? 0 : -1; break;
      case "worried": case "sleeping": case "wincing": case "sheepish": dy = 0; break;
      case "whistling": case "waving": dy = f4 % 2 === 0 ? 0 : -1; break;
      case "holdingUp": dy = -1; break;
      default: dy = Math.floor(t * 1.6) % 2 === 0 ? 0 : -1;
    }
  }

  const blocks = {};
  const px = (x, y, w, h, tone) => {
    if (w <= 0 || h <= 0) return;
    (blocks[tone] ||= []).push([x, P?.flipped && tone !== "shadow" ? CRAB_ROWS - 1 - y - (h - 1) : y, w, h]);
  };

  // Shadow, shrinking while he's in the air.
  const shrink = dy < -1 ? 2 : 0;
  if (!P) px(6 + dx + shrink, 15, 12 - shrink * 2, 1, "shadow");

  // Legs: three a side, alternating while he scuttles.
  const bodyBottom = 12 + dy;
  const airborne = dy < -1 || P?.airborne;
  [6, 8, 10, 13, 15, 17].forEach((x, i) => {
    if (P?.leg?.(px, x, i, dx, bodyBottom, f8)) return;
    let length = airborne ? 2 : 14 - bodyBottom;
    if ((mood === "scanning" || o.walking) && (i + f8) % 2 === 0) length -= 1;
    px(x + dx, bodyBottom + 1, 1, length, "shade");
  });

  for (let side = 0; side < 2; side++) drawClaw(side);
  drawStalksAndEyes();

  // Shell: a rounded block (corners nipped off), with a highlight.
  px(6 + dx, 6 + dy, 12, 1, "shell");
  px(5 + dx, 7 + dy, 14, 5, "shell");
  px(6 + dx, 12 + dy, 12, 1, "shade");
  px(7 + dx, 6 + dy, 4, 1, "light");
  px(6 + dx, 7 + dy, 1, 1, "light");

  // Hi-vis vest: yellow with a reflective band.
  px(5 + dx, 9 + dy, 14, 3, "vest");
  px(5 + dx, 10 + dy, 14, 1, "reflector");
  px(11 + dx, 9 + dy, 2, 1, "shell"); // V-neck

  if (P) P.mouth(px, dx, 7 + dy), P.extra?.(px, f4);
  else drawMouth();

  switch (P ? "" : mood) {
    case "thinking":
      for (let i = 0; i < Math.floor(t * 3) % 4; i++) px(19 + i * 2, 1 + dy, 1, 1, "dots");
      break;
    case "happy":
      [[5, 2], [19, 1], [1, 12], [22, 11]].forEach(([x, y], i) => {
        px(x, y, 1, 1, "sparkle");
        if ((f8 + i) % 3 !== 0) {
          px(x - 1, y, 1, 1, "sparkle"); px(x + 1, y, 1, 1, "sparkle");
          px(x, y - 1, 1, 1, "sparkle"); px(x, y + 1, 1, 1, "sparkle");
        }
      });
      break;
    case "worried": case "wincing":
      px(19, 2 + (f4 % 3), 1, 2, "sweat");
      break;
    case "sheepish":
      px(4, 2 + (f4 % 2), 1, 2, "sweat");
      break;
    case "whistling": {
      const rise = frozen ? 1 : Math.floor(t * 3) % 4;
      const note = (x, y) => {
        px(x, y + 3, 2, 2, "white"); px(x + 1, y, 1, 3, "white"); px(x + 2, y, 1, 1, "white"); px(x + 3, y + 1, 1, 1, "white");
      };
      note(18, -1 - Math.floor(rise / 2));
      if (rise >= 2) note(22, -5 + Math.floor(rise / 2));
      break;
    }
    case "onRadio": {
      const x = 18 + dx, y = 1 + dy;
      px(x, y, 3, 6, "radio");
      px(x + 2, y - 3, 1, 3, "radio");
      px(x, y + 1, 3, 1, "metal"); px(x, y + 3, 3, 1, "metal");
      if (frozen || f4 % 2 === 0) px(x + 2, y - 4, 1, 1, "lamp");
      if (!frozen && Math.floor(t * 2) % 2 === 0) { px(x + 4, y - 4, 1, 1, "white"); px(x + 5, y - 3, 1, 2, "white"); }
      break;
    }
    case "clipboard": {
      const x = -1 + dx, y = dy;
      px(x, y, 6, 7, "board");
      px(x + 1, y + 1, 4, 5, "paper");
      px(x + 2, y - 1, 2, 2, "metal");
      for (const row of [2, 4]) px(x + 2, y + row, 3, 1, "dots");
      px(x + 1, y + 2, 1, 1, "sweat"); px(x + 1, y + 4, 1, 1, "sweat");
      break;
    }
    case "holdingUp": {
      const on = frozen || f4 % 2 === 0;
      px(21, -2, 1, 1, "sparkle");
      if (on) { px(20, -2, 1, 1, "sparkle"); px(22, -2, 1, 1, "sparkle"); px(21, -3, 1, 1, "sparkle"); px(21, -1, 1, 1, "sparkle"); }
      px(17, 0, 1, 1, on ? "white" : "sparkle");
      break;
    }
    case "sleeping": {
      const rise = Math.floor(t * 2) % 4;
      const z = (x, y) => { px(x, y, 3, 1, "white"); px(x + 1, y + 1, 1, 1, "white"); px(x, y + 2, 3, 1, "white"); };
      z(18, 4 - Math.floor(rise / 2));
      if (rise >= 2) z(21, 1);
      break;
    }
  }

  const at = (b) => [ox + b[0] * cell, oy + b[1] * cell, b[2] * cell, b[3] * cell];
  if (o.outlined) {
    const out = Math.max(1, Math.round(cell / 2));
    for (const tone of OUTLINED) {
      for (const b of blocks[tone] || []) {
        const [x, y, w, h] = at(b);
        surface.fill(x - out, y - out, w + out * 2, h + out * 2, TONES.ink);
      }
    }
  }
  for (const tone of ORDER) {
    const colour = TONES[tone];
    for (const b of blocks[tone] || []) surface.fill(...at(b), colour);
  }

  function drawClaw(side) {
    let top = 4, open = true, shift = 0;
    switch (mood) {
      case "idle": top = 4; open = (f4 + side * 5) % 12 !== 0; break;
      case "scanning": top = 4 + ((f8 + side) % 2); open = (f8 + side) % 2 === 0; break;
      case "happy": top = frozen ? 2 : 2 + ((f8 + side) % 2); open = true; break;
      case "poked": top = 2; open = true; break;
      case "thinking": top = side === 1 ? 5 : 4; open = false; break;
      case "worried": case "sleeping": top = 6; open = false; break;
      case "glancing": top = 4; open = true; break;
      case "whistling": top = side === 0 ? 4 + (f4 % 2) : 4; open = side === 1; break;
      case "wincing": top = 5; open = false; shift = 1; break;
      case "waving":
        if (side === 1) { top = frozen ? 0 : f4 % 2; shift = frozen ? 0 : (f4 % 2 === 0 ? 0 : -1); open = true; }
        else { top = 4; open = false; }
        break;
      case "sheepish": top = side === 0 ? 2 + (frozen ? 0 : f4 % 2) : 6; shift = side === 0 ? 2 : 0; open = false; break;
      case "onRadio": top = side === 1 ? 4 : 5; open = side === 0; break;
      case "clipboard": top = side === 0 ? 6 : 5; open = false; break;
      case "holdingUp": top = side === 1 ? 0 : 4; open = side === 0; break;
    }
    if (P) [top, open, shift] = P.claw(side);
    const reaching = !P && reach !== 0 && (reach < 0 ? side === 0 : side === 1);
    if (reaching) { top = -3; open = false; shift = -1; }

    // Left-hand coordinates; the right side is mirrored across the grid.
    const c = (x, y, w, tone) => {
      const mx = side === 0 ? x + shift : CRAB_COLS - x - w - shift;
      px(mx + dx, y + dy, w, 1, tone);
    };
    const pincer = open ? PINCER_OPEN : PINCER_SHUT;
    pincer.forEach((line, row) => {
      [...line].forEach((ch, col) => { if (ch === "X") c(col, top + row, 1, row === 0 ? "light" : "shell"); });
    });
    if (top + 4 <= 9) for (let y = top + 4; y <= 9; y++) c(1, y, 1, "shade");
    if (reaching) { c(0, 3, 1, "shade"); c(2, 3, 1, "shade"); }
    c(2, 9, 3 - shift, "shade");
  }

  function drawStalksAndEyes() {
    if (P) return P.eyes(px, dx, dy);
    const droop = mood === "worried" || mood === "sleeping" || mood === "sheepish" ? 1 : 0;
    const sway = mood === "idle" && !frozen ? [0, 0, 1, 0, 0, -1][Math.floor(t * 1.2) % 6] : 0;
    const eyeY = 1 + dy + droop;
    const eyeX = [7 + dx + sway, 14 + dx + sway];
    for (const x of eyeX) px(x + 1, eyeY + 3, 1, 6 - (eyeY + 3 - dy), "shade");

    if (mood === "wincing") {
      px(eyeX[0], eyeY, 3, 3, "light"); px(eyeX[1], eyeY, 3, 3, "light");
      px(eyeX[0], eyeY, 1, 1, "ink"); px(eyeX[0] + 1, eyeY + 1, 2, 1, "ink"); px(eyeX[0], eyeY + 2, 1, 1, "ink");
      px(eyeX[1] + 2, eyeY, 1, 1, "ink"); px(eyeX[1], eyeY + 1, 2, 1, "ink"); px(eyeX[1] + 2, eyeY + 2, 1, 1, "ink");
      return;
    }
    if (mood === "happy" || (mood === "waving" && frozen)) {
      for (const x of eyeX) {
        px(x, eyeY, 3, 3, "light");
        px(x, eyeY + 2, 1, 1, "ink"); px(x + 1, eyeY + 1, 1, 1, "ink"); px(x + 2, eyeY + 2, 1, 1, "ink");
      }
      return;
    }
    const blinking = mood !== "poked" && !frozen && mod(t, 4.3) < 0.22;
    if (mood === "sleeping" || blinking) {
      for (const x of eyeX) { px(x, eyeY, 3, 3, "light"); px(x, eyeY + 2, 3, 1, "ink"); }
      return;
    }

    let look = { x: 0, y: 0 };
    switch (mood) {
      case "thinking": look = { x: 1, y: -1 }; break;
      case "onRadio": look = { x: 1, y: 0 }; break;
      case "clipboard": look = { x: -1, y: 0 }; break;
      case "holdingUp": look = { x: 1, y: -1 }; break;
      case "whistling": look = { x: 0, y: -1 }; break;
      case "sheepish": look = { x: -1, y: 1 }; break;
      case "glancing": look = { x: facing === 0 ? 1 : facing, y: 1 }; break;
      case "waving": look = { x: 1, y: 0 }; break;
      case "scanning": look = { x: Math.cos(t * 2.4) >= 0 ? 1 : -1, y: 0 }; break;
      case "worried": look = { x: 0, y: 1 }; break;
      case "poked": look = { x: 0, y: 0 }; break;
      default:
        look = { x: [0, 1, 0, 0, -1, 0][Math.floor(t * 0.7) % 6], y: [0, 0, 0, 1][Math.floor(t * 0.3) % 4] };
        if (facing !== 0 && mood === "idle") look.x = Math.floor(t * 0.5) % 5 === 0 ? 0 : facing;
    }
    if (o.look) look = o.look;

    for (const x of eyeX) {
      px(x, eyeY, 3, 3, "white");
      px(x + 1 + look.x, eyeY + 1 + look.y, 1, 1, "ink");
    }
    if (mood === "worried") { px(eyeX[0], eyeY - 1, 2, 1, "ink"); px(eyeX[1] + 1, eyeY - 1, 2, 1, "ink"); }
    if (mood === "sheepish") { px(eyeX[0] + 1, eyeY - 1, 2, 1, "ink"); px(eyeX[1], eyeY - 1, 2, 1, "ink"); }
  }

  function drawMouth() {
    const y = 7 + dy;
    switch (mood) {
      case "happy":
        px(10 + dx, y, 4, 1, "ink"); px(11 + dx, y + 1, 2, 1, "blush");
        px(6 + dx, y, 2, 1, "blush"); px(16 + dx, y, 2, 1, "blush");
        break;
      case "poked": px(11 + dx, y, 2, 2, "ink"); break;
      case "worried": px(10 + dx, y + 1, 1, 1, "ink"); px(11 + dx, y, 2, 1, "ink"); px(13 + dx, y + 1, 1, 1, "ink"); break;
      case "thinking": px(13 + dx, y, 1, 1, "ink"); break;
      case "sleeping": px(11 + dx, y + 1, 2, 1, "ink"); break;
      case "whistling": px(12 + dx, y, 1, 2, "ink"); px(13 + dx, y, 1, 1, "ink"); break;
      case "wincing": px(10 + dx, y, 4, 2, "ink"); px(10 + dx, y, 4, 1, "white"); break;
      case "waving": case "holdingUp":
        px(10 + dx, y, 1, 1, "ink"); px(11 + dx, y + 1, 2, 1, "ink"); px(13 + dx, y, 1, 1, "ink");
        px(7 + dx, y, 2, 1, "blush"); px(15 + dx, y, 2, 1, "blush");
        break;
      case "sheepish":
        px(10 + dx, y + 1, 1, 1, "ink"); px(11 + dx, y, 1, 1, "ink"); px(12 + dx, y + 1, 1, 1, "ink"); px(13 + dx, y, 1, 1, "ink");
        px(6 + dx, y, 2, 1, "blush"); px(16 + dx, y, 2, 1, "blush");
        break;
      case "onRadio":
        if (!frozen && f4 % 3 === 0) px(11 + dx, y, 2, 1, "ink"); else px(11 + dx, y, 2, 2, "ink");
        break;
      default:
        px(10 + dx, y, 1, 1, "ink"); px(11 + dx, y + 1, 2, 1, "ink"); px(13 + dx, y, 1, 1, "ink");
    }
  }
}
