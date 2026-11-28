// The three recorded test vectors from docs/GAME.md section 11: a seed, a timeline of [tick, action], and
// checkpoints [at, tick, score, crashed, stateHash]. Shared by the tests and the browser checks.

export const VECTORS = [
  {
    name: "A: no input, seed 1",
    seed: 1,
    actions: [],
    checks: [[120, 120, 16, false, 0x0186c93d], [600, 329, 44, true, 0xcf7063ba], [1200, 329, 44, true, 0xcf7063ba]],
  },
  {
    name: "B: a clean half minute, seed 20261127",
    seed: 20261127,
    actions: [
      [318, "jumpDown"], [324, "jumpUp"], [462, "jumpDown"], [468, "jumpUp"], [594, "jumpDown"], [600, "jumpUp"],
      [750, "jumpDown"], [756, "jumpUp"], [870, "jumpDown"], [876, "jumpUp"], [990, "jumpDown"], [996, "jumpUp"],
      [1104, "jumpDown"], [1110, "jumpUp"], [1212, "jumpDown"], [1218, "jumpUp"], [1362, "jumpDown"], [1368, "jumpUp"],
      [1470, "jumpDown"], [1476, "jumpUp"], [1572, "jumpDown"], [1578, "jumpUp"], [1692, "jumpDown"], [1698, "jumpUp"],
      [1806, "jumpDown"], [1812, "jumpUp"], [1932, "jumpDown"], [1938, "jumpUp"], [2046, "jumpDown"], [2052, "jumpUp"],
      [2178, "jumpDown"], [2184, "jumpUp"], [2310, "jumpDown"], [2316, "jumpUp"], [2454, "jumpDown"], [2460, "jumpUp"],
      [2580, "jumpDown"], [2586, "jumpUp"], [2718, "downDown"], [2748, "downUp"], [2862, "jumpDown"], [2868, "jumpUp"],
      [2964, "jumpDown"], [2970, "jumpUp"], [3108, "jumpDown"], [3114, "jumpUp"], [3216, "jumpDown"], [3222, "jumpUp"],
      [3372, "jumpDown"], [3378, "jumpUp"], [3540, "jumpDown"], [3546, "jumpUp"],
    ],
    checks: [[600, 600, 81, false, 0xf91a6f34], [1200, 1200, 168, false, 0x0d89139c], [2400, 2400, 354, false, 0x442cc44b],
      [3600, 3600, 559, false, 0x63b86570]],
  },
  {
    name: "C: buffer, hold, fast fall and duck, seed 45477",
    seed: 0xb1a5,
    actions: [
      [5, "downDown"], [40, "downUp"], [60, "jumpDown"], [66, "jumpUp"], [100, "jumpDown"], [118, "downDown"],
      [125, "jumpDown"], [126, "jumpUp"], [130, "jumpUp"], [140, "downUp"], [200, "jumpDown"], [201, "jumpUp"],
      [209, "jumpDown"], [230, "jumpUp"], [300, "jumpDown"], [318, "jumpUp"], [330, "downDown"], [338, "downUp"],
      [420, "downDown"], [520, "downUp"],
    ],
    checks: [[150, 150, 20, false, 0xf54f2056], [300, 300, 40, false, 0x287505e4], [450, 450, 61, false, 0x9665c145],
      [900, 463, 62, true, 0x04e0be50]],
  },
];
