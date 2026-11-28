// The demos' code, loaded only when a demo comes near the screen (see main.jsx). Each import is its own chunk,
// with the kit and its CSS.
export const DEMOS = {
  collect: { load: () => import("./collect/index.jsx") },
  office: { load: () => import("./office/index.jsx") },
  binday: { load: () => import("./binday/index.jsx") },
  keep: { load: () => import("./keep/index.jsx") },
  memory: { load: () => import("./memory/index.jsx") },
  uninstall: { load: () => import("./uninstall/index.jsx") },
};
