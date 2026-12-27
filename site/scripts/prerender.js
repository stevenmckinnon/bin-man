// After `vite build` (the pages) and `vite build --ssr` (the renderer), this fills each built page with its
// HTML, so the site reads fully without JavaScript, and writes the files that go with it: robots.txt,
// sitemap.xml, _headers and the web manifest.
//
// The latest release comes from the live update feed at build time (so the HTML is right on first paint),
// with fallbacks: a local appcast.xml next to the repo root, then none (the buttons then say "Download Bin
// Man" without a version). The browser fetches the feed again after load, so a release made after this
// build still shows up without a redeploy.

import { readFileSync, writeFileSync, mkdirSync, readdirSync, existsSync, rmSync } from "node:fs";
import { fileURLToPath, pathToFileURL } from "node:url";
import { dirname, join } from "node:path";

const root = dirname(dirname(fileURLToPath(import.meta.url)));
const dist = join(root, "dist");
const ssr = await import(pathToFileURL(join(root, ".ssr", "entry-server.js")).href);
const { content, config, PRIVACY_DESCRIPTION, SYSTEM_DATA_DESCRIPTION, render } = ssr;
const { parseAppcast } = await import(pathToFileURL(join(root, "src", "appcast.js")).href);
const { SECURITY_HEADERS } = await import(pathToFileURL(join(root, "src", "headers.js")).href);
const SITE = config.SITE_URL;

async function latestRelease() {
  if (process.env.OFFLINE !== "1") {
    try {
      // GitHub's CDN caches the raw feed for a few minutes, so a build straight after a release can
      // be handed the previous version. A throwaway query string gets a fresh copy.
      const res = await fetch(`${config.APPCAST_URL}?build=${Date.now()}`, { signal: AbortSignal.timeout(6000) });
      if (res.ok) {
        const r = parseAppcast(await res.text());
        if (r) return { release: r, source: "live feed" };
      } else console.warn(`prerender: update feed answered ${res.status}`);
    } catch (e) {
      console.warn(`prerender: update feed unreachable (${e.name})`);
    }
  }
  // APPCAST_FILE points at another feed file (for trying the page with a release in it).
  const local = process.env.APPCAST_FILE || join(root, "..", "appcast.xml");
  if (existsSync(local)) {
    const r = parseAppcast(readFileSync(local, "utf8"));
    if (r) return { release: r, source: local };
  }
  return { release: null, source: "none" };
}

const esc = (t) => String(t).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
// JSON inside <script> must not be able to close the tag.
const json = (data) => JSON.stringify(data).replace(/</g, "\\u003c");

const { release, source } = await latestRelease();
console.log(`prerender: release ${release ? release.version : "(none)"} from ${source}`);

// Preload the two fonts every page uses at first paint.
const assets = readdirSync(join(dist, "assets"));
const font = (re) => assets.find((f) => re.test(f));
const preloads = [font(/^silkscreen-latin-400-normal.*\.woff2$/), font(/^atkinson-hyperlegible-next-latin-400-normal.*\.woff2$/)]
  .filter(Boolean)
  .map((f) => `<link rel="preload" href="/assets/${f}" as="font" type="font/woff2" crossorigin>`);

const app = {
  "@context": "https://schema.org",
  "@type": "SoftwareApplication",
  name: "Bin Man",
  description: content.DESCRIPTION,
  url: SITE,
  operatingSystem: `macOS ${config.MIN_MACOS} or later`,
  applicationCategory: "UtilitiesApplication",
  offers: { "@type": "Offer", price: "0", priceCurrency: "GBP" },
  downloadUrl: config.DOWNLOAD_URL,
  ...(release ? { softwareVersion: release.version } : {}),
  ...(release?.size ? { fileSize: `${Math.round(release.size / 1e5) / 10} MB` } : {}),
  ...(release?.date ? { datePublished: release.date.slice(0, 10) } : {}),
  license: config.LICENSE_URL,
  isAccessibleForFree: true,
  image: `${SITE}og.png`,
  author: { "@type": "Person", name: "Steve McKinnon" },
  sameAs: [config.REPO],
};
const faq = {
  "@context": "https://schema.org",
  "@type": "FAQPage",
  mainEntity: content.FAQ.map(({ q, a }) => ({ "@type": "Question", name: q, acceptedAnswer: { "@type": "Answer", text: a } })),
};

function fill(file, page, head) {
  const path = join(dist, file);
  let html = readFileSync(path, "utf8");
  if (!html.includes("<!--ssr-->") || !html.includes("<!--head-->")) throw new Error(`prerender: placeholders missing in ${file}`);
  html = html
    .replace("<!--head-->", [...preloads, ...head].join("\n  "))
    .replace("<!--ssr-->", () => render(page, release))
    .replaceAll("__SITE_URL__", SITE)
    .replaceAll("__DESCRIPTION__", esc(content.DESCRIPTION))
    .replaceAll("__PRIVACY_DESCRIPTION__", esc(PRIVACY_DESCRIPTION))
    .replaceAll("__SYSTEM_DATA_DESCRIPTION__", esc(SYSTEM_DATA_DESCRIPTION));
  if (/__[A-Z_]+__/.test(html)) throw new Error(`prerender: unreplaced token in ${file}`);
  writeFileSync(path, html);
  return html;
}

fill("index.html", "home", [
  `<script type="application/ld+json">${json(app)}</script>`,
  `<script type="application/ld+json">${json(faq)}</script>`,
  `<script type="application/json" id="release-data">${json(release)}</script>`,
]);
// Cloudflare serves privacy.html at /privacy; a copy makes /privacy/ work too.
for (const name of ["privacy", "system-data"]) {
  const html = fill(`${name}.html`, name, []);
  mkdirSync(join(dist, name), { recursive: true });
  writeFileSync(join(dist, name, "index.html"), html);
}
fill("404.html", "404", []);

const today = new Date().toISOString().slice(0, 10);
writeFileSync(join(dist, "sitemap.xml"),
  `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n` +
  ["", "system-data", "privacy"].map((p) => `  <url><loc>${SITE}${p}</loc><lastmod>${today}</lastmod></url>`).join("\n") +
  `\n</urlset>\n`);
writeFileSync(join(dist, "robots.txt"),
  `# Bin Man is free and open source (MIT). Everyone is welcome to read this site.\nUser-agent: *\nAllow: /\n\nSitemap: ${SITE}sitemap.xml\n`);
writeFileSync(join(dist, "site.webmanifest"), JSON.stringify({
  name: "Bin Man", short_name: "Bin Man", start_url: "/", display: "browser",
  background_color: "#FFF8E7", theme_color: "#FFF8E7",
  icons: [{ src: "/icon-192.png", sizes: "192x192", type: "image/png" }, { src: "/icon-512.png", sizes: "512x512", type: "image/png" }],
}, null, 2));
writeFileSync(join(dist, "_headers"), [
  "# Cloudflare static assets headers. Generated by scripts/prerender.js from src/headers.js.",
  "/*",
  ...Object.entries(SECURITY_HEADERS).map(([k, v]) => `  ${k}: ${v}`),
  "",
  "# Vite's hashed bundles never change.",
  "/assets/*",
  "  Cache-Control: public, max-age=31536000, immutable",
  "",
].join("\n"));

rmSync(join(root, ".ssr"), { recursive: true, force: true });
console.log("prerender: wrote index.html, privacy.html, privacy/index.html, system-data.html, system-data/index.html, 404.html, sitemap.xml, robots.txt, site.webmanifest, _headers");
