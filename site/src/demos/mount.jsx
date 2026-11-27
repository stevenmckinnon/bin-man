// Mounts one live demo over its prerendered poster, once the island loader has decided it should play (near the
// screen, and the visitor hasn't asked for reduced motion). The poster stays underneath until the stage has
// painted, then fades out, so nothing shifts. The Pause button freezes the demo on its poster frame
// (WCAG 2.2.2: anything that moves for more than five seconds can be paused); Play starts it again from the top.
import { useEffect, useState } from "react";
import { createRoot } from "react-dom/client";
import { StillContext } from "./kit/reduced-motion";

function Live({ Demo, figure }) {
  const [paused, setPaused] = useState(false);
  useEffect(() => {
    const button = figure.querySelector(".demo-pause");
    if (!button) return;
    const onClick = () => setPaused((p) => !p);
    button.hidden = false;
    button.addEventListener("click", onClick);
    // Two frames: the stage has measured, laid out and painted its first frame before the poster goes.
    let raf = requestAnimationFrame(() => (raf = requestAnimationFrame(() => figure.classList.add("is-live"))));
    return () => { button.removeEventListener("click", onClick); cancelAnimationFrame(raf); };
  }, [figure]);
  useEffect(() => {
    const button = figure.querySelector(".demo-pause");
    if (!button) return;
    button.textContent = paused ? "Play" : "Pause";
    button.setAttribute("aria-label", paused ? "Play the demo" : "Pause the demo");
  }, [paused, figure]);
  return <StillContext.Provider value={paused}><Demo /></StillContext.Provider>;
}

export function mount(figure, Demo) {
  const host = figure.querySelector(".demo-live");
  createRoot(host).render(<Live Demo={Demo} figure={figure} />);
}
