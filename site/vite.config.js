import { defineConfig } from "vite";
import { fileURLToPath } from "node:url";
import react from "@vitejs/plugin-react";
import { SECURITY_HEADERS, CSP } from "./src/headers.js";

// Four pages, each rendered to static HTML after the build by scripts/prerender.js (the "build" script runs
// it). Only the homepage and the 404 page load any JavaScript of ours, and only for their islands (Cloudflare adds
// its Web Analytics script to every page as it serves it: see src/headers.js).
const page = (name) => fileURLToPath(new URL(name, import.meta.url));

export default defineConfig({
  base: "/",
  plugins: [react()],
  publicDir: "public",
  build: {
    // Fonts and pictures stay files (no data: URIs), which keeps the CSP strict and the cache useful.
    assetsInlineLimit: 0,
    modulePreload: { polyfill: false },
    rollupOptions: {
      input: { main: page("index.html"), privacy: page("privacy.html"), systemData: page("system-data.html"), notFound: page("404.html") },
    },
  },
  // `vite preview` serves dist/ with the production headers (minus upgrade-insecure-requests, which would
  // send http://localhost to https), so the CSP is exercised before deploying.
  preview: {
    headers: { ...SECURITY_HEADERS, "Content-Security-Policy": CSP.replace("; upgrade-insecure-requests", "") },
  },
});
