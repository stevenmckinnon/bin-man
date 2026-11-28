import { useLayoutEffect, useRef } from "react";
import { Stage } from "../kit/stage";
import { Window, Bar } from "../kit/window";
import { BrandMark } from "../kit/parts/BrandMark";
import { Toggle } from "../kit/controls/Toggle";
import { Popover, States, Swap } from "../kit/motion";
import { Package, LayoutGrid, Search } from "lucide-react";
import { StreetStrip, crabCentre, MacCheck, FolderGlyph, MacButton, ToolbarLead, ICONS } from "../parts.jsx";
import { Crab } from "../../components/Pixel.jsx";
import { clock } from "../kit/clock";
import "../binman.css";
import "./uninstall.css";

// Uninstall an app by dropping it on him (0.13.0). Started from the `upload` gold (a file picked up from beside the
// window, carried in as a drag image that lights the drop target, the result opening where it lands; the loop
// undone by a real command), with this site's `collect` demo for the window, street, kerb bar, confirmation and
// lorry, and the `binday` desktop for the ground. Beats:
//   1. Paintbox is picked up from a Finder window of Applications and dropped on his street, which lights up;
//   2. the uninstall card opens over his window as the app's sheet does (UninstallCard.swift): his line, the app,
//      its caches, preferences and saved state ticked; its data unticked under its own heading, and the one switch,
//      "Also remove its data", off;
//   3. "Put it on the kerb": the card goes, a crate appears at the left end of his pavement, the kerb bar names the
//      group ("Uninstall Paintbox");
//   4. Collect now, the app's own question, Move to Trash: the lorry's first stop is the crate, which goes up into the
//      hopper; Paintbox leaves the Finder window; he says its data is still in the Library;
//   5. Put it back: Paintbox comes back to Applications, the visible cause of the reset.
// Real strings: his lines (Voice.Uninstall.summary, putOut, uninstalled with leftBehind, putBack), the card's headings
// and buttons, the kerb bar, the confirmation (WindowSupport.swift). The app is invented: Paintbox, with an example.com
// identifier and the kit's neutral initial tile (references/brands.md: a fictional product keeps it); the apps
// around it in Applications are ones the kit carries real marks for.

// Paintbox and what it left lying about: app 386 MB + caches 914 MB + 16 KB ≈ 1.3 GB ticked; its data 5.5 GB stays.
const ID = "com.example.paintbox";
const GROUPS = [
  { kind: "Caches", name: ID, size: "914 MB" },
  { kind: "Preferences", name: `${ID}.plist`, size: "4 KB" },
  { kind: "Saved Application State", short: "Saved state", name: `${ID}.savedState`, size: "12 KB" },
];

// His lines, broken where his bubble breaks them (Voice.Uninstall: summary, putOut, uninstalled(leftBehind:), putBack)
const CARD_LINE = {
  wide: ["That's Paintbox and its crumbs, 1.3 GB.", "Its data, 5.5 GB, stays unless you say."],
  compact: ["1.3 GB of Paintbox and its crumbs.", "What you made in it, 5.5 GB, stays."],
};
const LINES = {
  out: ["Paintbox's on the kerb", "with 3 of its bits."],
  gone: ["Paintbox's gone to the skip. Its data,", "5.5 GB, is still in your Library."],
  back: ["Paintbox's back where it was,", "settings and all."],
};
const LINES_COMPACT = {
  out: ["Paintbox's on the kerb", "with 3 of its bits."],
  gone: ["Paintbox's off the round.", "Its data stayed behind."],
  back: ["Paintbox's back where", "it was, settings and all."],
};

const GHOST = { on: false, dropped: false, off: { x: 0, y: 0 }, at: { x: 0, y: 0 } };
const initial = { ghost: GHOST, card: false, out: false, sheet: false, lorryAt: null, hauled: false, line: "out", say: false };
// The card open, the moment of decision: the leftovers ticked, its data unticked behind the switch.
const poster = { ...initial, card: true };

// Applications, as Finder's icon view shows it: Paintbox among apps the kit has real marks for.
const APPS = [{ brand: "figma" }, { brand: "slack" }, { paintbox: true }, { brand: "notion" }, { brand: "linear" }, { brand: "zoom" }];
const APPS_COMPACT = [{ paintbox: true }, { brand: "figma" }, { brand: "slack" }, { brand: "notion" }, { brand: "linear" }];
const NAME_BARS = [40, 34, 0, 42, 38, 30];

async function script(a) {
  await a.wait(700);

  // 1. Pick Paintbox up by its icon and carry it onto his street; the street lights up under it
  a.mark("grab");
  const icon = a.rect("app-icon");
  const tile = a.rect("app-tile");
  const grab = { x: icon.x + icon.width / 2, y: icon.y + icon.height * 0.55 };
  await a.move(grab, { duration: 700 });
  await a.wait(220);
  const off = { x: grab.x - tile.x, y: grab.y - tile.y };
  a.mark("drag");
  const street = a.rect("street");
  await a.drag({ x: street.x + street.width * 0.56, y: street.y + street.height * 0.5 }, (at) => {
    a.put({ ghost: { on: true, dropped: false, off, at } });
  }, { duration: 1200, cursor: "preserve" });

  // 2. Dropped: the card opens with his line, the leftovers ticked and its data not
  a.mark("card");
  await a.set((s) => ({ ghost: { ...s.ghost, dropped: true }, card: true }));
  await a.wait(500);
  await a.move({ at: "toggle", x: 0.5, y: 1.3 }, { duration: 900 });
  await a.wait(1200);

  // 3. Put it on the kerb: the crate comes out at the end of his pavement
  a.mark("kerb");
  await a.click({ at: "kerb", x: 0.62, y: 0.6 });
  a.set({ card: false, out: true, ghost: GHOST, say: true });
  await a.wait(1500);

  // 4. Collect now, asked first; the lorry's first stop is the crate
  a.mark("collect");
  await a.click({ at: "collect", x: 0.62, y: 0.6 });
  a.set({ sheet: true, say: false });
  await a.wait(800);
  await a.click({ at: "confirm", x: 0.7, y: 0.6 });
  a.mark("lorry");
  a.set({ sheet: false, lorryAt: clock.now() });
  await a.move(REST_AFTER, { duration: 800 });
  // The crate has gone up into the hopper (its stop is the first, under a second in): Paintbox leaves Applications
  a.set({ hauled: true, out: false });
  // The next line goes in while the bubble's away, so it opens with its words already in it (and only once
  // Paintbox and the bar have finished changing: a snap ends any transition still running)
  await a.wait(900);
  await a.snap({ line: "gone" });
  await a.wait(1300);
  a.mark("payoff");
  a.set({ say: true });
  await a.wait(2200);

  // 5. Put it back: Paintbox returns to Applications
  a.mark("putback");
  await a.click({ at: "putback", x: 0.66, y: 0.6 });
  a.set({ hauled: false, lorryAt: null, line: "back" });
  await a.move(REST, { duration: 900 });
  await a.wait(900);
  a.set({ say: false });
  await a.wait(500);
  await a.snap({ line: "out" });
}

// Where the pointer rests: just off Paintbox in Finder, where it next goes. After the confirmation, off the bar.
const REST = { wide: { x: 198, y: 596 }, compact: { x: 96, y: 432 } };
const REST_AFTER = { wide: { x: 470, y: 400 }, compact: { x: 250, y: 250 } };

// The strip: nine bins on the wide window (2.2 px a cell), five on a phone's (the crate at the left end either way).
const STRIP = { wide: { cols: 200, rows: 51, bins: 9, w: 576 }, compact: { cols: 120, rows: 50, bins: 5, w: 342 } };
// He stands at the selected bin, as in the app: Old projects, the fifth.
const SELECTED = 4;

export default function UninstallDemo() {
  return (
    <Stage width={600} height={680} compact={{ below: 600, width: 358, height: 500 }} initial={initial} poster={poster}
      script={script} theme="dark" className="bm bm-uninstall" cursor={{ at: REST }}>
      {(s, rect, layout) => {
        const wide = layout === "wide";
        const L = STRIP[layout];
        const lines = wide ? LINES : LINES_COMPACT;
        const line = lines[s.line];
        const crabX = (crabCentre(L.cols, L.rows, L.bins, SELECTED, false) * L.w) / L.cols;
        const lifted = s.ghost.on && !s.ghost.dropped;
        const kerb = s.hauled ? "hauled" : s.out ? "out" : "empty";
        const gone = s.hauled; // collected: the app is in the Trash until it's put back
        const apps = wide ? APPS : APPS_COMPACT;
        return (
          <>
            {/* Finder, Applications: behind his window, off the stage's edge */}
            <Window className="bmu-finder" title="Applications" toolbar={<span className="bmu-finder__tools"><LayoutGrid size={15} strokeWidth={1.75} /><Search size={15} strokeWidth={1.75} /></span>} aria-hidden="true">
              <div className="bmu-grid">
                {apps.map((app, i) => app.paintbox ? (
                  <span key="paintbox" className="bmu-app bmu-app--paintbox" data-target="app-tile" data-lifted={lifted || undefined} data-gone={gone || undefined}>
                    <span data-target="app-icon"><BrandMark name="Paintbox" size={wide ? 48 : 44} /></span>
                    <span className="bmu-app__name">Paintbox</span>
                  </span>
                ) : (
                  <span key={app.brand} className="bmu-app">
                    <BrandMark brand={app.brand} size={wide ? 48 : 44} />
                    <Bar w={NAME_BARS[i] || 36} h={6} tone={2} />
                  </span>
                ))}
              </div>
            </Window>

            <Window className="bmu-win" lead={<ToolbarLead title={wide} />}>
              <div className="bmu-split">
                <div className="bmu-main">
                  <div className="bmu-strip" data-target="street" data-drop>
                    <StreetStrip cols={L.cols} rows={L.rows} bins={L.bins} selected={SELECTED}
                      crate={s.out || s.lorryAt != null ? 1 : 0}
                      lorryAt={s.lorryAt} mood={s.say && s.line === "back" ? "sheepish" : s.lorryAt != null ? "waving" : s.out ? "happy" : "idle"} />
                    <div className="bm-bubble bmu-bubble" data-show={s.say ? "" : undefined} data-tail="right" style={{ right: Math.round(L.w - crabX - 29) }}>
                      <Swap id={s.line}>{line.map((t) => <span key={t} className="bm-bubble__line">{t}</span>)}</Swap>
                    </div>
                  </div>
                  {wide && <div className="bmu-head">
                    <div className="bmu-head__top">
                      <span className="bmu-bin">Old projects</span>
                      <span className="bmu-safety"><i />Have a look first</span>
                    </div>
                  </div>}
                  <div className="bmu-list" aria-hidden="true">
                    {[[118, 52], [92, 44], [134, 48], [104, 40], [86, 46]].slice(0, wide ? 5 : 2).map(([w, z], i) => (
                      <div key={i} className="bmu-row"><span className="bmu-row__lead"><MacCheck on={false} /><FolderGlyph size={16} /></span><Bar w={w} h={7} tone={3} /><Bar w={z} h={7} tone={2} className="bmu-row__size" /></div>
                    ))}
                  </div>
                  <div className="bmu-kerb">
                    <span className="bmu-kerb__text">
                      <States value={kerb} align="start" states={{
                        empty: <span className="bmu-note">Nothing on the kerb.</span>,
                        out: <span className="bmu-total">On the kerb: {wide ? "4 items · " : ""}1.3 GB{wide && <span className="bmu-group-name"><Package size={16} strokeWidth={1.5} aria-hidden="true" />Uninstall Paintbox</span>}</span>,
                        hauled: <span className="bmu-total">{wide ? "Hauled to the Trash: 1.3 GB" : "Hauled: 1.3 GB"}</span>,
                      }} />
                    </span>
                    <States className="bmu-slot" align="end" value={s.hauled ? "back" : "collect"} states={{
                      collect: <MacButton icon={ICONS.Truck} data-target="collect" disabled={kerb !== "out"}>Collect now</MacButton>,
                      back: <MacButton icon={ICONS.Undo2} data-target="putback">Put it back</MacButton>,
                    }} />
                  </div>

                  {/* The uninstall card, as the app's sheet (UninstallCard.swift), centred under the toolbar */}
                  <Popover show={s.card} origin="top" className="bmu-card">
                    <div className="bmu-card__say">
                      <Crab className="bmu-card__crab" />
                      <span className="bmu-card__bubble">{CARD_LINE[layout].map((t) => <span key={t}>{t}</span>)}</span>
                    </div>
                    <div className="bmu-card__body">
                      <div className="bmu-appinfo">
                        <BrandMark name="Paintbox" size={wide ? 40 : 30} />
                        <span className="bmu-appinfo__text">
                          <span className="bmu-appinfo__name">Paintbox <span>3.2</span></span>
                          <span className="bmu-appinfo__meta">{wide ? "/Applications/Paintbox.app · 386 MB · last opened in March" : "386 MB · last opened in March"}</span>
                        </span>
                      </div>
                      {wide ? GROUPS.map((g) => (
                        <div key={g.kind} className="bmu-group">
                          <div className="bmu-group__head"><span>{g.kind}</span><span>{g.size}</span></div>
                          <div className="bmu-item"><MacCheck on /><span className="bmu-item__name">{g.name}</span><span className="bmu-item__size">{g.size}</span></div>
                        </div>
                      )) : (
                        <div className="bmu-group">
                          {GROUPS.map((g) => (
                            <div key={g.kind} className="bmu-item"><MacCheck on /><span className="bmu-item__kind">{g.short || g.kind}</span><span className="bmu-item__size">{g.size}</span></div>
                          ))}
                        </div>
                      )}
                      {/* Its data, under its own heading with its total; the one switch beside it, off */}
                      <div className="bmu-data">
                        <div className="bmu-data__head">
                          <span className="bmu-data__title">{wide ? "Its data: what you made or set up in it" : "Its data"}</span>
                          {wide ? <span className="bmu-data__total">5.5 GB</span> : <span className="bmu-switch">Also remove its data<Toggle on={false} data-target="toggle" /></span>}
                        </div>
                        {wide && <div className="bmu-data__kind">Application Support</div>}
                        <div className="bmu-item"><MacCheck on={false} /><span className={wide ? "bmu-item__name" : "bmu-item__kind"}>{wide ? ID : "Application Support"}</span><span className="bmu-item__size">5.5 GB</span></div>
                      </div>
                      {wide && (
                        <div className="bmu-pinned">
                          <b>Its data: 5.5 GB</b>
                          <span className="bmu-switch">Also remove its data<Toggle on={false} data-target="toggle" /></span>
                        </div>
                      )}
                    </div>
                    <div className="bmu-card__foot">
                      {wide && <span className="bmu-card__total">Total 1.3 GB</span>}
                      <MacButton>Not now</MacButton>
                      <MacButton primary data-target="kerb">Put it on the kerb</MacButton>
                    </div>
                  </Popover>

                  {/* Collect now asks first, as it always does (WindowSupport.swift) */}
                  <Popover show={s.sheet} origin="top" className="bmu-sheet">
                    <Crab className="bmu-sheet__icon" />
                    <div className="bmu-sheet__title">Collect 4 items (1.3 GB)?</div>
                    <div className="bmu-sheet__msg">Everything on the kerb goes to the Trash. You can put it back from Hauls until the Trash is emptied.</div>
                    <div className="bmu-sheet__buttons">
                      <MacButton>Cancel</MacButton>
                      <MacButton primary data-target="confirm">Move to Trash</MacButton>
                    </div>
                  </Popover>
                </div>
                <aside className="bmu-chat" aria-hidden="true" />
              </div>
            </Window>

            <DragImage ghost={s.ghost} size={wide ? 48 : 44} />
          </>
        );
      }}
    </Stage>
  );
}

/** Paintbox on its way: the icon and its name on a selection pill, riding with the pointer (the `upload` gold's
 *  drag image), lighting the street when it's over it. */
function DragImage({ ghost, size }) {
  const ref = useRef(null);
  const over = useRef(null);
  const following = ghost.on && !ghost.dropped;
  const { x: ox, y: oy } = ghost.off;
  const { x, y } = ghost.at;
  useLayoutEffect(() => {
    const root = ref.current?.closest(".ss-stage");
    let next = null;
    if (following && root) {
      const box = root.getBoundingClientRect();
      const scale = box.width / root.offsetWidth || 1;
      const hit = document.elementFromPoint(box.left + x * scale, box.top + y * scale)?.closest("[data-drop]") ?? null;
      if (hit && root.contains(hit)) next = hit;
    }
    if (next !== over.current) {
      over.current?.removeAttribute("data-over");
      next?.setAttribute("data-over", "");
      over.current = next;
    }
  }, [following, x, y]);
  useLayoutEffect(() => () => over.current?.removeAttribute("data-over"), []);
  return (
    <div ref={ref} className="bmu-drag" data-show={following || undefined} data-dropped={ghost.dropped || undefined} style={{ transform: `translate(${x - ox}px, ${y - oy}px)` }} aria-hidden="true">
      <div className="bmu-drag__inner" style={{ transformOrigin: `${ox}px ${oy}px` }}>
        <BrandMark name="Paintbox" size={size} />
        <span className="bmu-drag__name">Paintbox</span>
      </div>
    </div>
  );
}
