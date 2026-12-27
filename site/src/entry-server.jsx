// Server-side render for the build (scripts/prerender.js): every page is plain HTML before any
// JavaScript runs. Only the islands (the street, the download buttons, the 404 crab) are hydrated.
import { renderToString } from "react-dom/server";
import Home from "./pages/Home.jsx";
import Privacy, { PRIVACY_DESCRIPTION } from "./pages/Privacy.jsx";
import SystemData, { SYSTEM_DATA_DESCRIPTION } from "./pages/SystemData.jsx";
import NotFound from "./pages/NotFound.jsx";

export * as content from "./content.js";
export * as config from "./config.js";
export { PRIVACY_DESCRIPTION, SYSTEM_DATA_DESCRIPTION };

export function render(page, release) {
  if (page === "home") return renderToString(<Home release={release} />);
  if (page === "privacy") return renderToString(<Privacy release={release} />);
  if (page === "system-data") return renderToString(<SystemData release={release} />);
  if (page === "404") return renderToString(<NotFound />);
  throw new Error(`Unknown page ${page}`);
}
