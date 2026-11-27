// Draws the site's icons and social card from the same pixel code as the live street, and writes them to
// public/: favicon.svg, favicon-32.png, apple-touch-icon.png, icon-192.png, icon-512.png and og.png.
// Run it (npm run icons) after the art changes; the outputs are committed, so building doesn't need it.
//
// Icons are rasterised here, in Node, into whole-pixel blocks (a tiny PNG encoder below). The social card
// adds type, so it's composed as HTML and photographed by Chrome (playwright-core drives the installed
// Google Chrome, or the browser in CHROME_PATH).

import { writeFileSync, readFileSync } from "node:fs";
import { deflateSync } from "node:zlib";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import { drawCrab } from "../src/street/crab.js";
import { StreetLayout, drawStreet } from "../src/street/scene.js";
import { SvgSurface } from "../src/street/svg.js";

const root = dirname(dirname(fileURLToPath(import.meta.url)));
const out = (f) => join(root, "public", f);

// ---- a raster surface ----
function parse(c) {
  if (c.startsWith("#")) { const n = parseInt(c.slice(1), 16); return [(n >> 16) & 255, (n >> 8) & 255, n & 255, 1]; }
  const m = c.match(/rgba?\(([^)]+)\)/);
  const [r, g, b, a = 1] = m[1].split(",").map(Number);
  return [r, g, b, a];
}
class Raster {
  constructor(w, h, bg) {
    this.w = w; this.h = h; this.data = new Uint8ClampedArray(w * h * 4);
    if (bg) this.fill(0, 0, w, h, bg);
  }
  blend(x, y, r, g, b, a) {
    if (x < 0 || y < 0 || x >= this.w || y >= this.h) return;
    const i = (y * this.w + x) * 4, d = this.data;
    const da = d[i + 3] / 255, oa = a + da * (1 - a);
    if (oa <= 0) return;
    d[i] = (r * a + d[i] * da * (1 - a)) / oa;
    d[i + 1] = (g * a + d[i + 1] * da * (1 - a)) / oa;
    d[i + 2] = (b * a + d[i + 2] * da * (1 - a)) / oa;
    d[i + 3] = oa * 255;
  }
  fill(x, y, w, h, c) {
    const [r, g, b, a] = parse(c);
    for (let yy = Math.max(0, y); yy < Math.min(this.h, y + h); yy++)
      for (let xx = Math.max(0, x); xx < Math.min(this.w, x + w); xx++) this.blend(xx, yy, r, g, b, a);
  }
  glow(cx, cy, radius, rgb, alpha) {
    const [r, g, b] = rgb.split(",").map(Number);
    for (let y = Math.floor(cy - radius); y < cy + radius; y++)
      for (let x = Math.floor(cx - radius); x < cx + radius; x++) {
        const d = Math.hypot(x + 0.5 - cx, y + 0.5 - cy) / radius;
        if (d < 1) this.blend(x, y, r, g, b, alpha * (1 - d));
      }
  }
  png() {
    const raw = Buffer.alloc((this.w * 4 + 1) * this.h);
    for (let y = 0; y < this.h; y++) {
      raw[y * (this.w * 4 + 1)] = 0;
      Buffer.from(this.data.buffer, y * this.w * 4, this.w * 4).copy(raw, y * (this.w * 4 + 1) + 1);
    }
    const chunk = (type, body) => {
      const len = Buffer.alloc(4); len.writeUInt32BE(body.length);
      const tb = Buffer.concat([Buffer.from(type), body]);
      const crc = Buffer.alloc(4); crc.writeUInt32BE(crc32(tb));
      return Buffer.concat([len, tb, crc]);
    };
    const ihdr = Buffer.alloc(13);
    ihdr.writeUInt32BE(this.w, 0); ihdr.writeUInt32BE(this.h, 4); ihdr[8] = 8; ihdr[9] = 6;
    return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk("IHDR", ihdr), chunk("IDAT", deflateSync(raw, { level: 9 })), chunk("IEND", Buffer.alloc(0))]);
  }
}
const CRC = Array.from({ length: 256 }, (_, n) => { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; return c >>> 0; });
function crc32(buf) { let c = 0xffffffff; for (const b of buf) c = CRC[(c ^ b) & 255] ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0; }

// ---- icons ----
const crab = (surface, cell, ox, oy, mood = "idle", outlined = true) => drawCrab(surface, { t: 0.4, mood, frozen: true, outlined }, cell, ox, oy);

{
  // The SVG favicon: crisp at any size. Square, the crab centred.
  const s = new SvgSurface();
  crab(s, 2, 1, 1);
  const paths = s.runs.map((r) => `<path fill="${r.fill}" d="${r.d}"/>`).join("");
  writeFileSync(out("favicon.svg"), `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 -7 50 50" shape-rendering="crispEdges">${paths}</svg>\n`);
}
{
  // Too small for an outline: the bare crab, as the app's own menu bar icon.
  const r = new Raster(32, 32);
  crab(r, 1, 4, 8, "idle", false);
  writeFileSync(out("favicon-32.png"), r.png());
}
for (const [file, size, cell] of [["apple-touch-icon.png", 180, 6], ["icon-192.png", 192, 7], ["icon-512.png", 512, 18]]) {
  // On the bubble's cream, standing on a strip of pavement.
  const r = new Raster(size, size, "#FFF8E7");
  const w = 24 * cell, h = 16 * cell;
  const ox = Math.round((size - w) / 2), oy = Math.round((size - h) / 2) - cell;
  r.fill(0, oy + 15 * cell, size, size, "#C9CDD1");
  r.fill(0, oy + 15 * cell, size, cell, "#B4B9BE");
  crab(r, cell, ox, oy, "idle");
  writeFileSync(out(file), r.png());
}

// ---- the social card ----
{
  const cell = 5, cols = 240, rows = 60;
  const layout = new StreetLayout(cols, rows, 7);
  const r = new Raster(cols * cell, rows * cell);
  const levels = [3, 2, 4, 3, 2, 3, 2];
  const safety = ["safe", "safe", "safe", "safe", "review", "review", "caution"];
  drawStreet(r, {
    layout, cell, t: 0.4, frozen: true, hour: 18, minute: 50, life: false,
    bins: safety.map((s, i) => ({ safety: s, level: levels[i], open: i === 2, selected: i === 2, bags: [2, 0, 3, 1, 0, 0, 0][i], bagsAwaitingLorry: 0, crabSide: i === 2 ? 1 : 0 })),
    crab: { x: layout.stand(2).x, mood: "idle", walking: false, side: 1 },
    lorryElapsed: null, seagullOnHead: false,
  });
  const street = r.png().toString("base64");
  const fontFile = (name) => readFileSync(join(root, "node_modules/@fontsource", name)).toString("base64");
  const silk = fontFile("silkscreen/files/silkscreen-latin-400-normal.woff2");
  const atk = fontFile("atkinson-hyperlegible-next/files/atkinson-hyperlegible-next-latin-700-normal.woff2");
  const bubbleLeft = (layout.stand(2).x + layout.crabCols / 2) * cell - 40;
  const html = `<!doctype html><html><head><style>
    @font-face { font-family: S; src: url(data:font/woff2;base64,${silk}); }
    @font-face { font-family: A; font-weight: 700; src: url(data:font/woff2;base64,${atk}); }
    html, body { margin: 0; width: 1200px; height: 630px; overflow: hidden; background: #FFF8E7; }
    .street { position: absolute; left: 0; bottom: 0; width: 1200px; height: 300px; image-rendering: pixelated; border-top: 6px solid #24252B; }
    .copy { position: absolute; left: 64px; top: 52px; color: #24252B; }
    h1 { font: 96px/1 S; margin: 0; letter-spacing: 0; }
    p { font: 700 34px/1.25 A; margin: 18px 0 0; max-width: 820px; }
    .tag { position: absolute; right: 64px; top: 64px; background: #CDED33; font: 28px/1 S; padding: 14px 18px; box-shadow: 0 -4px 0 #24252B, 0 4px 0 #24252B, -4px 0 0 #24252B, 4px 0 0 #24252B; }
    .bubble { position: absolute; bottom: 216px; left: ${bubbleLeft}px; background: #FFF8E7; font: 500 22px/1.3 ui-monospace, Menlo, monospace; padding: 10px 14px; box-shadow: 0 -3px 0 #24252B, 0 3px 0 #24252B, -3px 0 0 #24252B, 3px 0 0 #24252B; }
  </style></head><body>
    <div class="copy"><h1>Bin Man</h1><p>A bin man for your Mac. He finds what's safe to delete, you tick it, and it only ever goes to the Trash.</p></div>
    <div class="tag">Free · macOS 14+</div>
    <img class="street" src="data:image/png;base64,${street}" alt="">
    <div class="bubble">Right then. Let's see what's piling up.</div>
  </body></html>`;
  const { chromium } = await import("playwright-core");
  const browser = await chromium.launch(process.env.CHROME_PATH ? { executablePath: process.env.CHROME_PATH } : { channel: "chrome" });
  const page = await browser.newPage({ viewport: { width: 1200, height: 630 }, deviceScaleFactor: 1 });
  await page.setContent(html, { waitUntil: "load" });
  await page.evaluate(() => document.fonts.ready);
  writeFileSync(out("og.png"), await page.screenshot({ type: "png" }));
  await browser.close();
}
console.log("render-assets: wrote favicon.svg, favicon-32.png, apple-touch-icon.png, icon-192.png, icon-512.png, og.png");
