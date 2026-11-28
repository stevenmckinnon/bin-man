// The homepage's JavaScript: hydrates the islands and nothing else. The rest of the page is static HTML.
import { hydrateRoot } from "react-dom/client";
import "./styles.css";
import StreetDemo from "./islands/StreetDemo.jsx";
import DownloadCTA from "./islands/DownloadCTA.jsx";
import { refreshRelease } from "./release-store.js";
import { DEMOS } from "./demos/registry.js";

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

// How it works: three small loops of street over their stills, loaded as the cards come near, never for reduced motion.
const steps = document.querySelectorAll("[data-step]");
if (steps.length && "IntersectionObserver" in window && !matchMedia("(prefers-reduced-motion: reduce)").matches) {
  const io = new IntersectionObserver((es) => {
    if (!es.some((e) => e.isIntersecting)) return;
    io.disconnect();
    import("./street/steps-play.js").then((m) => m.playSteps(steps)).catch(() => {});
  }, { rootMargin: "200px 0px" });
  steps.forEach((s) => io.observe(s));
}

// The app demos: prerendered as posters; each one's code (and the kit with it) loads only as it comes near the
// screen, and not at all for reduced motion, where the poster is the demo.
const demos = document.querySelectorAll("[data-demo]");
if (demos.length && "IntersectionObserver" in window && !matchMedia("(prefers-reduced-motion: reduce)").matches) {
  const io = new IntersectionObserver((entries) => {
    for (const e of entries) {
      if (!e.isIntersecting) continue;
      io.unobserve(e.target);
      const figure = e.target;
      Promise.all([import("./demos/mount.jsx"), DEMOS[figure.dataset.demo].load()])
        .then(([{ mount }, { default: Demo }]) => mount(figure, Demo))
        .catch(() => { /* the poster stays; it tells the same story */ });
    }
  }, { rootMargin: "400px 0px" });
  demos.forEach((d) => io.observe(d));
}
