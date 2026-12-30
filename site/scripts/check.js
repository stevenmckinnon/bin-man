// Checks a finished build (run `npm run build` first): every app demo is in the page with both of its posters,
// and the homepage's first load stays small: the demos, their kit and lucide-react load later, only when a demo
// comes near the screen; Bin Run (src/game/) loads only when it's asked for, on the home page and on the 404 page,
// and its chunk carries no React. Prints what each first load costs. (`npm run check` runs `npm test` first.)

import { readFileSync, existsSync, readdirSync } from "node:fs";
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
  for (const file of [`${name}-wide.webp`, `${name}-wide-2x.webp`, `${name}-compact.webp`, `${name}-compact-2x.webp`]) {
    if (!existsSync(join(dist, "demos", file))) fail.push(`poster demos/${file} is missing (npm run posters)`);
  }
}

// How it works: the three stills are in the page (drawn at build time, described for screen readers), and the
// loops' drawing code (street/steps.js, steps-play.js) loads later, only when the cards come near the screen.
for (const kind of ["look", "tick", "collect"]) {
  const m = html.match(new RegExp(`<svg[^>]*data-step="${kind}"[^>]*>`));
  if (!m) fail.push(`How it works still "${kind}" is not in the page`);
  else if (!/role="img"/.test(m[0]) || !/aria-label="[^"]{20,}"/.test(m[0])) fail.push(`How it works still "${kind}" has no description`);
}
if (!readdirSync(join(dist, "assets")).some((f) => /^steps-play-.*\.js$/.test(f))) fail.push("no lazy chunk for the How it works loops");

// Cloudflare Web Analytics: the policy lets in its script and nothing else new, the built pages load scripts from
// this site only (Cloudflare adds its own tag at the edge), and the privacy page says so.
const headers = readFileSync(join(dist, "_headers"), "utf8");
const csp = headers.match(/Content-Security-Policy: (.+)/)?.[1] ?? "";
const policy = (name) => csp.split("; ").find((d) => d.startsWith(`${name} `));
if (policy("script-src") !== "script-src 'self' https://static.cloudflareinsights.com/beacon.min.js/") fail.push(`unexpected ${policy("script-src")}`);
if (policy("connect-src") !== "connect-src 'self' https://raw.githubusercontent.com") fail.push(`unexpected ${policy("connect-src")}`);
if (/unsafe-|\*/.test(csp)) fail.push("the CSP has an unsafe- source or a wildcard");
for (const name of ["index.html", "privacy.html", "privacy/index.html", "system-data.html", "404.html"]) {
  const body = readFileSync(join(dist, name), "utf8");
  if (/<script[^>]*\ssrc="(?!\/)/.test(body)) fail.push(`${name} loads a script from another site`);
  if (/no trackers|runs no trackers|No cookies, no analytics|visitor logging/i.test(body)) fail.push(`${name} denies the site's analytics`);
  if (!body.includes("Cloudflare Web Analytics")) fail.push(`${name} doesn't mention Cloudflare Web Analytics`);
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
  if (/Have a run|binrun\.best/.test(text)) fail.push(`${f} (first load) contains Bin Run`);
  if (/STEP_LOOPS|peering in/.test(text)) fail.push(`${f} (first load) contains the How it works loops`);
}
const kb = (n) => `${(n / 1024).toFixed(1)} KB`;
console.log(`check: first load ${first.length} files: JS ${kb(js)} (${kb(jsGz)} gzipped), CSS ${kb(css)} (${kb(cssGz)} gzipped)`);
// Budgets: the size before the demos (JS 261 KB, CSS 18 KB) plus a few KB for the loader and the poster boxes.
if (js > 268 * 1024) fail.push(`first-load JS is ${kb(js)}, over the 268 KB budget`);
// 0.14.0: 22 KB, for the weigh-in panel.
if (css > 22 * 1024) fail.push(`first-load CSS is ${kb(css)}, over the 22 KB budget`);

// The 404 page: light, with Bin Run loaded after first paint, and its box reserved (no layout shift) but hidden
// without JavaScript.
const notFound = readFileSync(join(dist, "404.html"), "utf8");
const first404 = [...notFound.matchAll(/(?:src|href)="\/assets\/([^"]+\.(?:js|css))"/g)].map((m) => m[1]);
let js404 = 0, js404Gz = 0;
for (const f of first404) {
  const body = readFileSync(join(dist, "assets", f));
  if (f.endsWith(".js")) { js404 += body.length; js404Gz += gzipSync(body).length; }
  if (/Have a run|binrun\.best/.test(body.toString())) fail.push(`${f} (404 first load) contains Bin Run`);
}
if (!notFound.includes('id="run-slot"') || !notFound.includes("run-hint")) fail.push("404.html has no Bin Run slot and hint");
if (!notFound.includes('<noscript><link rel="stylesheet" href="/nojs.css"></noscript>') || !existsSync(join(dist, "nojs.css"))) fail.push("404.html doesn't hide the game without JavaScript (nojs.css)");
const game = readdirSync(join(dist, "assets")).filter((f) => /^play-.*\.js$/.test(f));
if (game.length !== 1) fail.push(`expected one Bin Run chunk, found ${game.length}`);
for (const f of game) {
  const body = readFileSync(join(dist, "assets", f));
  if (/react\.|__reactFiber|useState/.test(body.toString())) fail.push(`${f} (Bin Run) pulls in React`);
  if (body.length > 48 * 1024) fail.push(`${f} (Bin Run) is ${kb(body.length)}, over its 48 KB budget`);
  console.log(`check: Bin Run chunk ${f}: ${kb(body.length)} (${kb(gzipSync(body).length)} gzipped), loaded on demand`);
}
console.log(`check: 404 first load ${first404.length} files: JS ${kb(js404)} (${kb(js404Gz)} gzipped)`);

if (fail.length) {
  for (const f of fail) console.error(`check: ${f}`);
  process.exit(1);
}
console.log(`check: ${Object.keys(DEMO_META).length} demos, each with its posters; three How it works stills; demo and loop code stay out of the first load`);
