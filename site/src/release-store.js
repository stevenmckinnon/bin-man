// The live release, fetched once from the update feed after the page has settled, shared by every
// download button. Until (or unless) it arrives, the buttons show what the build saw.
import { fetchRelease } from "./appcast.js";

let latest = null;
let started = false;
const listeners = new Set();

export function onRelease(fn) {
  listeners.add(fn);
  if (latest) fn(latest);
  return () => listeners.delete(fn);
}

export function refreshRelease() {
  if (started) return;
  started = true;
  const go = () => fetchRelease().then((r) => {
    if (!r) return;
    latest = r;
    for (const fn of listeners) fn(r);
  });
  if ("requestIdleCallback" in window) requestIdleCallback(go, { timeout: 4000 });
  else setTimeout(go, 1500);
}
