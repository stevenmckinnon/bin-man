# Bin Man's website

[thebinman.app](https://thebinman.app). Vite + React, deployed to Cloudflare Workers static assets with `wrangler`, the same way as Dashbar's site.

```sh
npm install
npm run dev          # http://localhost:5173 (the street works; pages are rendered by the browser)
npm run build        # dist/: static HTML for every page, then the islands hydrate
npm run preview      # serves dist/ with the production security headers
npx wrangler dev     # serves dist/ through the real Worker and asset rules (404s, _headers)
npm run deploy       # build + wrangler deploy (the site, then the www redirect)
npm run deploy:dry   # the same with --dry-run
npm run icons        # redraws public/ icons and og.png from the pixel code (needs Google Chrome)
npm run posters      # rephotographs the app demos' poster frames into public/demos/ (needs Google Chrome)
npm test             # Bin Run: the port against docs/GAME.md's test vectors, sprites and fairness proofs
npm run check        # npm test, then after a build: every demo and its posters are in, demo and game code stay out of the first load
```

Add `?hour=21` to the address to see another time of day on the street.

## How it fits together

- `src/street/` is the pixel art, ported from the app: `crab.js` (CrabView.swift), `scene.js` (StreetView.swift and LorryRoute.swift), `lines.js` (his lines, from Voice.swift), `demo.js` (the demo's rules), `svg.js` (still pictures as SVG, drawn at build time).
- `src/street/steps.js` draws the three "How it works" cards (he looks, you tick, the lorry comes) at any moment of their short loops: `components/StepScene.jsx` draws each one's still at build time, and `steps-play.js` plays the loops on canvases over them, loaded when the cards come near the screen and never with reduced motion (each is under four seconds of motion, then a rest; only while on screen and the tab is showing).
- `src/pages/` are the four pages (home, privacy, the System Data guide, 404). `scripts/prerender.js` renders them to HTML after `vite build`, so the site reads without JavaScript. Only the islands in `src/islands/` (the street, the download buttons, the 404 crab) load React.
- `src/demos/` are the animated demos of the app (tick and collect, head office, bin day, keep this, memory, uninstall an app), built with the Stageshow kit (`src/demos/kit/`, a copy, used as is) in the app's own look (`binman.css`, from the app's window and `ChatTheme.swift`). Each demo's folder has a `REHEARSAL.md`: what it was built from, what was filmed and what wasn't. The page is prerendered with each demo's poster frame (`public/demos/`, made by `npm run posters`; rerun it after changing a demo) in the exact box the live stage fills; `main.jsx` loads a demo's code (React kit, CSS and the few lucide-react icons it uses) only when it comes within 400px of the screen, and never with reduced motion. Each has a Pause button. `demo-lab.html` (development only, not built) shows one demo alone: `/demo-lab.html?demo=collect`, `&poster` for its still.
- `src/game/` is Bin Run, the app's easter-egg runner, ported exactly from `docs/GAME.md` (the specification, in the repo root): `binrun.js` (the simulation, integer maths, the app's test vectors pass tick for tick), `draw.js` and `poses.js` (the frame, on the street's pixel grid with the street's pieces), `sound.js` (the app's chiptune, off by default), `play.js` (the loop, keys, touch, cards). Plain DOM, no React, loaded only when asked for: openly on the 404 page (after first paint; `public/nojs.css` hides it without JavaScript), and hidden on the home page's street (type "run" or press up three times with the street focused, flick him up twice on a touch screen, or `/#run`). It keeps one thing in the browser: the best score, under `binrun.best`.
- `src/content.js` holds the copy, `src/config.js` the addresses, `src/headers.js` the security headers (written to `dist/_headers`, added by `worker/index.js` to 404s, and sent by `vite preview`).
- Visits are counted by Cloudflare Web Analytics, switched on for the zone in Cloudflare's dashboard (automatic setup): Cloudflare adds the script's tag to the HTML as it serves it, so it isn't in this repo or in a local build, and the CSP in `src/headers.js` allows it. The privacy page (`src/pages/Privacy.jsx`), its description and the footer say so; keep them true if that setting changes. The app has no analytics.
- The version, size and release notes come from `appcast.xml` on GitHub: fetched at build time (falling back to a local `../appcast.xml`, then to none) and again in the browser after load, so a new release shows up without a redeploy. If neither works, the button still points at the latest release.

## Deploying

Once, on a Mac: `npx wrangler login`, then `npm run deploy`. It deploys two Workers on the Cloudflare account that holds the `thebinman.app` zone:

- `bin-man` (`wrangler.jsonc`): the site, on `https://thebinman.app` as a Workers Custom Domain. Cloudflare makes the DNS record and the certificate itself; there is nothing to set up in the dashboard.
- `bin-man-www` (`www/wrangler.jsonc`): `www.thebinman.app`, also a Custom Domain, which answers every request with a permanent (301) redirect to the same path on `https://thebinman.app`.

Cloudflare's default per-account worker address and preview URLs are switched off (`workers_dev` and `preview_urls` are `false`), so `https://thebinman.app/` is the site's only address. `.app` domains are HTTPS only in browsers (the whole TLD is on the HSTS preload list); for everything else, the zone's "Always Use HTTPS" setting (SSL/TLS → Edge Certificates) redirects `http://` to `https://`. The www Worker redirects either scheme itself.

`SITE_URL` in `src/config.js` is that address. The canonical links, Open Graph and Twitter cards, the social image, `sitemap.xml`, `robots.txt`, the JSON-LD, the web manifest and the "Send this to your Mac" link are all built from it. If the domain ever changes, change it there and the `routes` in both `wrangler.jsonc` files (and the address in `www/index.js`).

From GitHub instead: move `deploy-workflow.yml.example` to `.github/workflows/site.yml` and add two repository secrets, `CLOUDFLARE_API_TOKEN` (a token from the "Edit Cloudflare Workers" template, with the `thebinman.app` zone included so it can manage the custom domains) and `CLOUDFLARE_ACCOUNT_ID`.

## Things the site says that depend on the app

Check these when the app changes: macOS 14 or later; which Macs (`ARCH` in `src/config.js`: universal, because `scripts/release.sh` insists on it); signed and notarized; updates itself (Sparkle, from GitHub); the release asset is named exactly `Bin-Man.dmg`; the ten bins and their thresholds (90 days for downloads and old projects, 60 quiet days for Moved out, 500 MB, a year); the weigh-in (private places, "up to", kept in memory, what it reads, how the rest of the disk is split up, which the System Data guide shows); what counts as an old project and where he looks; uninstalling (what's ticked, its data unticked, what he refuses, leftovers-only for apps that need an administrator, the one exception to "inside your home folder"); what Full Disk Access enables (four things); the Homebrew line (`BREW_LIVE` in `src/config.js`; the cask is in the tap); bin day defaults (Thursday 9:00, asks first); the private places; what head office sends; the uninstall paths; memory (pressure as a word, never a percentage; Quit only when you press it, Force Quit only after a polite quit and a confirmation; no "free up RAM"; the critical notification off by default; head office sees memory only when asked and can't quit anything; the toolbar gauge and the glance row in the demos' chrome).
