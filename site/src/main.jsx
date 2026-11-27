// The homepage's JavaScript: hydrates the islands and nothing else. The rest of the page is static HTML.
import { hydrateRoot } from "react-dom/client";
import "./styles.css";
import StreetDemo from "./islands/StreetDemo.jsx";
import DownloadCTA from "./islands/DownloadCTA.jsx";
import { refreshRelease } from "./release-store.js";

let release = null;
try { release = JSON.parse(document.getElementById("release-data")?.textContent || "null"); } catch { /* none */ }

const street = document.getElementById("island-street");
if (street) hydrateRoot(street, <StreetDemo />);
for (const el of document.querySelectorAll('[data-island="cta"]')) {
  hydrateRoot(el, <DownloadCTA release={release} variant={el.dataset.variant} />);
}

// Any download link, anywhere on the page, makes him jump for joy.
document.addEventListener("click", (e) => {
  if (e.target.closest?.("[data-download]")) window.dispatchEvent(new Event("binman:download"));
});

refreshRelease();
