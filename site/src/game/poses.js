// His Bin Run poses, from the app's PixelCrab (Sources/BinMan/CrabView.swift: run, jump, fall, duck, tumble). They
// plug into the site's crab (src/street/crab.js) through its `pose` hooks, so the hero street's first load doesn't
// carry them: they arrive with the game. test/sprites.test.js checks each against the app's printed grid.

/**
 * @param {"run"|"jump"|"fall"|"duck"|"tumble"} name
 * @param {{runFrame?: number, squash?: boolean, frozen?: boolean}} o
 */
export function pose(name, { runFrame = 0, squash = false, frozen = false } = {}) {
  const run = name === "run", duck = name === "duck", tumble = name === "tumble";
  return {
    // On his back (a tumble), everything but the shadow is drawn upside down.
    flipped: tumble,
    dy: run ? (squash ? 1 : runFrame % 2 === 0 ? 0 : -1) : duck ? 3 : 0,
    airborne: name === "jump" || name === "fall",
    leg(px, x, i, dx, bodyBottom, f8) {
      if (duck) px(i < 3 ? x - 1 - (2 - i) : x + 1 + (i - 3), 15, 2, 1, "shade"); // splayed out flat
      else if (tumble) px(x + dx, bodyBottom + 1, 1, 2 + (frozen ? 0 : (i + f8) % 2), "shade"); // kicking at the sky
      else if (run) { // a proper stride: legs reach forward and back in turn
        const stride = (i + runFrame) % 2;
        px(x + dx + (stride === 0 ? 1 : 0), bodyBottom + 1, 1, Math.max(1, 14 - bodyBottom - stride), "shade");
      } else return false;
      return true;
    },
    // [top, open, shift] for each claw: fists pumping, claws in the air, out for balance, tucked, flung out.
    claw: (side) => (run ? [4 + ((runFrame + side) % 2), false, 0] : name === "jump" ? [1, true, -1] : name === "fall" ? [3, true, -1]
      : duck ? [7, false, -1] : [4, true, 0]),
    // Eyes on the job, looking where he's going. Ducking, the stalks fold away and the eyes sit on the shell.
    eyes(px, dx, dy) {
      const eyeY = duck ? 3 + dy : 1 + dy;
      const eyeX = [7 + dx, 14 + dx];
      if (!duck) for (const x of eyeX) px(x + 1, eyeY + 3, 1, 6 - (eyeY + 3 - dy), "shade");
      for (const x of eyeX) px(x, eyeY, 3, 3, "white");
      if (tumble) { // seeing stars: an x for each eye
        for (const x of eyeX) {
          px(x, eyeY, 1, 1, "ink"); px(x + 2, eyeY, 1, 1, "ink"); px(x + 1, eyeY + 1, 1, 1, "ink");
          px(x, eyeY + 2, 1, 1, "ink"); px(x + 2, eyeY + 2, 1, 1, "ink");
        }
        return;
      }
      const ly = name === "jump" ? -1 : name === "fall" ? 1 : 0;
      for (const x of eyeX) px(x + 2, eyeY + 1 + ly, 1, 1, "ink");
      if (run || duck) { px(eyeX[0], eyeY - 1, 2, 1, "ink"); px(eyeX[1] + 1, eyeY - 1, 2, 1, "ink"); } // determined brows
    },
    mouth(px, dx, y) {
      if (name === "jump") px(11 + dx, y, 2, 2, "ink"); // "Whee."
      else if (tumble) { px(10 + dx, y + 1, 1, 1, "ink"); px(11 + dx, y, 2, 1, "ink"); px(13 + dx, y + 1, 1, 1, "ink"); }
      else px(10 + dx, y, 4, 1, "ink");
    },
    // Stars going round above him (rows past the bottom, which the flip puts up top).
    extra(px, f4) {
      if (!tumble) return;
      const turn = frozen ? 0 : f4 % 4;
      [[4, 16], [11, 17], [19, 16], [11, 15]].forEach(([x, y], k) => { if (k !== turn) px(x, y, 1, 1, "sparkle"); });
    },
  };
}
