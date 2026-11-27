# Bin Man's website

Vite + React, deployed to Cloudflare Workers static assets with `wrangler`, the same way as Dashbar's site.

```sh
npm install
npm run dev          # http://localhost:5173 (the street works; pages are rendered by the browser)
npm run build        # dist/: static HTML for every page, then the islands hydrate
npm run preview      # serves dist/ with the production security headers
npx wrangler dev     # serves dist/ through the real Worker and asset rules (404s, _headers)
npm run deploy       # build + wrangler deploy
npm run deploy:dry   # build + wrangler deploy --dry-run
npm run icons        # redraws public/ icons and og.png from the pixel code (needs Google Chrome)
```

Add `?hour=21` to the address to see another time of day on the street.

## How it fits together

- `src/street/` is the pixel art, ported from the app: `crab.js` (CrabView.swift), `scene.js` (StreetView.swift and LorryRoute.swift), `lines.js` (his lines, from Voice.swift), `demo.js` (the demo's rules), `svg.js` (still pictures as SVG, drawn at build time).
- `src/pages/` are the three pages. `scripts/prerender.js` renders them to HTML after `vite build`, so the site reads without JavaScript. Only the islands in `src/islands/` (the street, the download buttons, the 404 crab) load React.
- `src/content.js` holds the copy, `src/config.js` the addresses, `src/headers.js` the security headers (written to `dist/_headers`, added by `worker/index.js` to 404s, and sent by `vite preview`).
- The version, size and release notes come from `appcast.xml` on GitHub: fetched at build time (falling back to a local `../appcast.xml`, then to none) and again in the browser after load, so a new release shows up without a redeploy. If neither works, the button still points at the latest release.

## Deploying

Once, on a Mac: `npx wrangler login`, then `npm run deploy`. Wrangler prints the address (`https://bin-man.<your-subdomain>.workers.dev`); if it isn't the one in `src/config.js` (`SITE_URL`), change it there and deploy again, so the canonical link, social card and sitemap are right.

From GitHub instead: move `deploy-workflow.yml.example` to `.github/workflows/site.yml` and add two repository secrets, `CLOUDFLARE_API_TOKEN` (a token from the "Edit Cloudflare Workers" template) and `CLOUDFLARE_ACCOUNT_ID`.

A real domain later: in `wrangler.jsonc` set `"workers_dev": false` and uncomment `routes` with the domain (its DNS on Cloudflare); in `src/config.js` set `SITE_URL`.

## Things the site says that depend on the app

Check these when the app changes: macOS 14 or later; which Macs (`ARCH` in `src/config.js`: universal, because `scripts/release.sh` insists on it); signed and notarized; updates itself (Sparkle, from GitHub); the release asset is named exactly `Bin-Man.dmg`; the eight bins and their thresholds (90 days, 500 MB, a year); bin day defaults (Thursday 9:00, asks first); the private places; what head office sends; the uninstall paths.
