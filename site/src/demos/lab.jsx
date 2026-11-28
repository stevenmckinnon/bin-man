// The demo lab (demo-lab.html, development only): one demo on the page's real ground, at the width of the slot it
// has on the homepage. ?demo=collect|office|binday|keep|memory|uninstall, &ground=night for the safety section's navy,
// &poster to show the still (as reduced motion does). Used for filming and by scripts/posters.js.
import { createRoot } from "react-dom/client";
import "../styles.css";
import { DEMOS } from "./registry.js";
import { DEMO_META } from "./meta.js";
import { StillContext } from "./kit/reduced-motion";

const q = new URLSearchParams(location.search);
const name = q.get("demo") || "collect";
const demo = DEMOS[name];
const lab = document.getElementById("lab");
lab.className = `lab ${q.get("ground") === "night" || name === "keep" ? "section-night" : ""}`;
const slot = document.createElement("div");
slot.className = `wrap lab-slot lab-${name}`;
slot.innerHTML = `<div id="example" class="demo-box demo-${name}"></div>`;
slot.style.maxWidth = `${DEMO_META[name].wide[0] + 48}px`;
slot.style.padding = "48px 24px";
// &bare: no page around it (transparent, no padding), for npm run posters to photograph the stage alone
if (q.has("bare")) {
  document.documentElement.style.background = document.body.style.background = "transparent";
  lab.className = "lab";
  slot.style.padding = "0";
  slot.style.maxWidth = `${DEMO_META[name].wide[0]}px`;
}
lab.append(slot);
demo.load().then(({ default: Demo }) => {
  createRoot(slot.querySelector("#example")).render(
    q.has("poster") ? <StillContext.Provider value={true}><Demo /></StillContext.Provider> : <Demo />,
  );
});
