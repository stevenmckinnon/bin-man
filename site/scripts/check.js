// Checks a finished build (run `npm run build` first): every app demo is in the page with both of its posters,
// and the homepage's first load stays small: the demos, their kit and lucide-react load later, only when a demo
// comes near the screen. Prints what the first load costs.

import { readFileSync, existsSync } from "node:fs";
import { gzipSync } from "node:zlib";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import { DEMO_META } from "../src/demos/meta.js";

const root = dirname(dirname(fileURLToPath(import.meta.url)));
const dist = join(root, "dist");
const fail = [];
if (!existsSync(join(dist, "index.html"))) {
  console.error("check: no dist/index.html; run npm run build first");
  process.exit(1);
}
const html = readFileSync(join(dist, "index.html"), "utf8");

for (const name of Object.keys(DEMO_META)) {
  if (!html.includes(`data-demo="${name}"`)) fail.push(`demo ${name} is not in the page`);
  for (const file of [`${name}-wide.webp`, `${name}-wide@2x.webp`, `${name}-compact.webp`, `${name}-compact@2x.webp`]) {
    if (!existsSync(join(dist, "demos", file))) fail.push(`poster demos/${file} is missing (npm run posters)`);
  }
}

// What the homepage loads before anything else: its module script, the modules it preloads, its stylesheet.
const first = [...html.matchAll(/(?:src|href)="\/assets\/([^"]+\.(?:js|css))"/g)].map((m) => m[1]);
let js = 0, css = 0, jsGz = 0, cssGz = 0;
for (const f of first) {
  const body = readFileSync(join(dist, "assets", f));
  if (f.endsWith(".js")) { js += body.length; jsGz += gzipSync(body).length; }
  else { css += body.length; cssGz += gzipSync(body).length; }
  // The kit's stage and lucide's icons belong to the demo chunks only
  const text = body.toString();
  if (/ss-stage|lucide/.test(text)) fail.push(`${f} (first load) contains demo code`);
}
const kb = (n) => `${(n / 1024).toFixed(1)} KB`;
console.log(`check: first load ${first.length} files: JS ${kb(js)} (${kb(jsGz)} gzipped), CSS ${kb(css)} (${kb(cssGz)} gzipped)`);
// Budgets: the size before the demos (JS 261 KB, CSS 18 KB) plus a few KB for the loader and the poster boxes.
if (js > 268 * 1024) fail.push(`first-load JS is ${kb(js)}, over the 268 KB budget`);
if (css > 21 * 1024) fail.push(`first-load CSS is ${kb(css)}, over the 21 KB budget`);

if (fail.length) {
  for (const f of fail) console.error(`check: ${f}`);
  process.exit(1);
}
console.log(`check: ${Object.keys(DEMO_META).length} demos, each with its posters; demo code stays out of the first load`);
