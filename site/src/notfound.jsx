import { hydrateRoot } from "react-dom/client";
import "./styles.css";
import "./notfound.css";
import CrabBadge from "./islands/CrabBadge.jsx";
import { NOT_FOUND } from "./content.js";

const el = document.getElementById("island-crab");
if (el) hydrateRoot(el, <CrabBadge line={NOT_FOUND.line} />);

// Bin Run, loaded after first paint (a plain-DOM chunk: no React inside the game).
const slot = document.getElementById("run-slot");
if (slot) {
  const load = () => requestAnimationFrame(() => setTimeout(() => {
    import("./game/play.js").then(({ mountBinRun }) => mountBinRun(slot, { mode: "page" })).catch(() => { /* the page is fine without it */ });
  }, 0));
  if (document.readyState === "complete") load();
  else addEventListener("load", load, { once: true });
}
