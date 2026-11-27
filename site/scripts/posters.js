// Photographs each app demo's poster frame (the still its <Stage poster> shows, the one reduced motion and
// JavaScript-off visitors see) at both of its designs, wide and phone, and writes them to public/demos/ as WebP
// at 1x and 2x (-2x.webp: an @ in a URL costs a redirect on Cloudflare) with a transparent ground, so the page's own cream or navy shows around the window.
// Run it (npm run posters) after changing a demo; the outputs are committed, so building doesn't need Chrome.
// Like `npm run icons`, it drives the installed Google Chrome (or CHROME_PATH) with playwright-core.

import { mkdirSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import { createServer } from "vite";
import { chromium } from "playwright-core";
import { DEMO_META } from "../src/demos/meta.js";

const root = dirname(dirname(fileURLToPath(import.meta.url)));
const out = join(root, "public", "demos");
mkdirSync(out, { recursive: true });

const server = await createServer({ root, logLevel: "error", server: { port: 0 } });
await server.listen();
const base = server.resolvedUrls.local[0];
const browser = await chromium.launch(process.env.CHROME_PATH ? { executablePath: process.env.CHROME_PATH } : { channel: "chrome" });

try {
  for (const [name, meta] of Object.entries(DEMO_META)) {
    for (const layout of ["wide", "compact"]) {
      const [w, h] = meta[layout];
      // The phone design shows below the stage's breakpoint: a viewport just wider than it, but narrower than `below`
      const viewport = layout === "wide" ? { width: Math.max(1280, w), height: 1000 } : { width: Math.min(meta.below - 1, 400), height: 900 };
      const page = await browser.newPage({ viewport, deviceScaleFactor: 2, reducedMotion: "reduce" });
      await page.goto(`${base}demo-lab.html?demo=${name}&poster&bare`);
      const stage = page.locator(".ss-stage");
      await stage.waitFor();
      await page.waitForFunction(() => document.fonts.ready.then(() => true));
      await page.waitForTimeout(600);
      const box = await stage.boundingBox();
      if (Math.round(box.width) !== w || Math.round(box.height) !== h) throw new Error(`${name} ${layout}: stage is ${box.width}x${box.height}, meta says ${w}x${h}`);
      const png = await stage.screenshot({ omitBackground: true, animations: "disabled" });
      const files = await page.evaluate(async ({ data, w, h }) => {
        const img = new Image();
        img.src = `data:image/png;base64,${data}`;
        await img.decode();
        const encode = (scale) => {
          const c = document.createElement("canvas");
          c.width = w * scale; c.height = h * scale;
          const x = c.getContext("2d");
          x.imageSmoothingQuality = "high";
          x.drawImage(img, 0, 0, c.width, c.height);
          return c.toDataURL("image/webp", 0.9).split(",")[1];
        };
        return { one: encode(1), two: encode(2) };
      }, { data: png.toString("base64"), w, h });
      writeFileSync(join(out, `${name}-${layout}.webp`), Buffer.from(files.one, "base64"));
      writeFileSync(join(out, `${name}-${layout}-2x.webp`), Buffer.from(files.two, "base64"));
      console.log(`posters: ${name}-${layout} ${w}x${h}`);
      await page.close();
    }
  }
} finally {
  await browser.close();
  await server.close();
}
