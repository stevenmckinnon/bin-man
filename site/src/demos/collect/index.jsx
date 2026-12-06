import { Stage } from "../kit/stage";
import { Window } from "../kit/window";
import { Row } from "../kit/parts/Row";
import { Collapse, Count, Swap, Popover, States, Roll } from "../kit/motion";
import { StreetStrip, crabCentre, BinLabels, MacCheck, FolderGlyph, MacButton, ToolbarLead, ToolbarIcons, ICONS } from "../parts.jsx";
import { Crab } from "../../components/Pixel.jsx";
import { clock } from "../kit/clock";
import "../binman.css";
import "./collect.css";

// Tick and collect: Bin Man's core loop, in its own window. Started from the `table-edit` gold (one window, a
// list edited in place, the total it feeds rolling a beat later), with the reset borrowed from `subscriptions`
// (a second, caused scene) and `story` (the cause is a real button). Beats:
//   1. three rows of the Xcode bin are ticked; each one puts a bag on the kerb in front of its bin on the
//      street, and the kerb total in the bottom bar rolls up (4.12 → 6.43 → 7.91 GB); he says so;
//   2. Collect now; the app asks first (its real confirmation), Move to Trash;
//   3. the lorry drives its real round on the street and takes the bags, the three rows leave the list and
//      the rows below close up, and the bar settles on what was hauled;
//   4. payoff: his line, "Put it back" waiting;
//   5. Put it back is pressed: the rows come back where they were, unticked: the visible cause of the reset.
// Real strings: the bin, his quip and lines (Voice.swift), four rows, the kerb bar, the confirmation.

const ROWS = [
  { name: "CrabGame-fhqzwx", when: "Last built in August", size: 4.12, label: "4.12 GB" },
  { name: "ShopApp-aaqzzr", when: "Last built in May", size: 2.31, label: "2.31 GB" },
  { name: "Paintbox-gkqcuz", when: "Last built in March", size: 1.48, label: "1.48 GB" },
  { name: "BinMan-dqpwyt", when: "Modified today", size: 0.82, label: "820 MB" },
];
const TICKED = [0, 1, 2];
const LABELS_WIDE = [["Caches", "2.5 GB"], ["Logs", "225 MB"], ["Xcode", "8.7 GB"], ["Packages", "3.1 GB"], ["Projects", "4.8 GB"], ["Moved out", "2.1 GB"], ["Downloads", "1.7 GB"], ["Big files", "—"], ["Backups", "24 GB"], ["Trash", "1.3 GB"]];

// His lines (Voice.putOut, Voice.collected, Voice.putBack), broken where a bubble on the street breaks them.
const LINES = {
  out: ["Bagged and on the kerb.", "7.91 GB out so far."],
  hauled: ["Off it goes. 7.91 GB in the Trash.", "Put it back if you need to."],
  back: ["Back on the shelf.", "Like it never happened."],
};
// A phone's strip has a short sky: one line each (from Voice.putOut, Voice.collected, Voice.putBack).
const LINES_COMPACT = { out: ["Bagged and on the kerb."], hauled: ["Job done. Nothing's gone for good yet."], back: ["Back on the shelf."] };

const initial = { ticks: [], sheet: false, lorryAt: null, gone: false, hauled: false, line: null };
const poster = { ...initial, ticks: TICKED, line: "out" };

const kerbBytes = (ticks) => ticks.reduce((n, i) => n + ROWS[i].size, 0);

async function script(a) {
  await a.wait(700);
  a.mark("tick");
  for (const i of TICKED) {
    await a.click({ at: `check-${i}`, x: 0.5, y: 0.5 });
    a.set((s) => ({ ticks: [...s.ticks, i] }));
    await a.wait(i === 2 ? 350 : 220);
  }
  a.set({ line: "out" });
  await a.wait(900);
  a.mark("collect");
  await a.click({ at: "collect", x: 0.62, y: 0.6 });
  a.set({ sheet: true, line: null });
  await a.wait(1100);
  await a.click({ at: "confirm", x: 0.7, y: 0.6 });
  a.mark("lorry");
  a.set({ sheet: false, lorryAt: clock.now(), line: null });
  await a.wait(500);
  a.set({ gone: true, hauled: true });
  await a.move({ wide: { x: 664, y: 434 }, compact: { x: 284, y: 314 } }, { duration: 700 });
  await a.wait(2300);
  a.mark("payoff");
  a.set({ line: "hauled" });
  await a.wait(2100);
  a.mark("putback");
  await a.click({ at: "putback", x: 0.66, y: 0.6 });
  a.set({ gone: false, hauled: false, ticks: [], lorryAt: null, line: "back" });
  // Off the bar at once: the bin-day note comes back where the button was, and the pointer never sits on words
  await a.move({ wide: REST.wide, compact: REST.compact }, { duration: 900 });
  await a.wait(1000);
  a.set({ line: null });
  await a.wait(600);
}

// Where the pointer rests between loops: on the bin's header, near the first checkbox it goes to.
const REST = { wide: { x: 294, y: 264 }, compact: { x: 174, y: 134 } };

const WIDE = { strip: { cols: 260, rows: 56 }, bins: 10 };
const COMPACT = { strip: { cols: 114, rows: 40 }, bins: 4 };

export default function CollectDemo() {
  return (
    <Stage width={1072} height={604} compact={{ below: 640, width: 342, height: 340 }} initial={initial} poster={poster}
      script={script} theme="dark" className="bm bm-collect"
      cursor={{ at: REST }}>
      {(s, rect, layout) => {
        const wide = layout === "wide";
        const L = wide ? WIDE : COMPACT;
        const bytes = kerbBytes(s.ticks);
        const kerb = s.hauled ? "hauled" : s.ticks.length ? "out" : "empty";
        const lines = wide ? LINES : LINES_COMPACT;
        const line = s.line ? lines[s.line] : null;
        // His bubble hangs from a tail over his head (he stands at the Xcode bin, the third)
        const crabX = (crabCentre(L.strip.cols, L.strip.rows, L.bins, 2, true) * (wide ? 780 : 342)) / L.strip.cols;
        return (
          <Window className="bmc-win" lead={<ToolbarLead title={wide} />} toolbar={wide ? <ToolbarIcons /> : undefined}>
            <div className="bmc-split">
              <div className="bmc-main">
                <div className="bmc-strip">
                  <StreetStrip cols={L.strip.cols} rows={L.strip.rows} bins={L.bins} selected={2}
                    bags={s.ticks.length} lorryAt={s.lorryAt} mood={s.line === "back" ? "sheepish" : s.lorryAt != null ? "waving" : s.ticks.length ? "happy" : "idle"} />
                  <div className="bm-bubble bmc-bubble" data-show={line ? "" : undefined} data-tail={wide ? undefined : "right"}
                    style={wide ? { left: Math.round(crabX - 29) } : { right: Math.round(342 - crabX - 29) }}>
                    <Swap id={s.line ?? "none"}>{(line ?? lines.out).map((t) => <span key={t} className="bm-bubble__line">{t}</span>)}</Swap>
                  </div>
                </div>
                {wide && <BinLabels labels={LABELS_WIDE} selected={2} />}
                {wide && <div className="bmc-head">
                  <div className="bmc-head__top">
                    <span className="bmc-bin">Xcode</span>
                    <span className="bmc-safety"><i />Safe to bin</span>
                    <span className="bmc-binsize">8.7 GB</span>
                  </div>
                  <div className="bmc-quip">
                    <Crab className="bmc-quip__crab" />
                    <span>“Builder's rubble (DerivedData) and spare phone parts. Grows back faster than weeds.”</span>
                  </div>
                </div>}
                <div className="bmc-list">
                  {ROWS.map((r, i) => (
                    <Collapse key={r.name} open={!(s.gone && TICKED.includes(i))}>
                      <Row className="bmc-row" pad={8}
                        lead={<span className="bmc-lead"><MacCheck on={s.ticks.includes(i)} data-target={`check-${i}`} data-cursor="pointer" /><FolderGlyph /></span>}
                        title={r.name} subtitle={wide ? r.when : undefined}>
                        <span className="bmc-size">{r.label}</span>
                      </Row>
                    </Collapse>
                  ))}
                </div>
                <div className="bmc-kerb">
                  <span className="bmc-kerb__text">
                    <States value={kerb} align="start" states={{
                      empty: <span className="bmc-note">{wide ? "Nothing out. Tick what can go and I'll do the lugging." : "Nothing out."}</span>,
                      out: <span className="bmc-total">On the kerb: {wide ? <><Roll>{`${s.ticks.length} ${s.ticks.length === 1 ? "item" : "items"}`}</Roll> · </> : null}<Count value={bytes} format={(n) => `${n.toFixed(2)} GB`} /></span>,
                      hauled: <span className="bmc-total">{wide ? "Hauled to the Trash: 7.91 GB" : "Hauled: 7.91 GB"}</span>,
                    }} />
                  </span>
                  {/* Put it back arrives in a slot of its own size, crossfading with what was there, so nothing in the
                      bar is shoved. Wide, it takes the bin-day note's place; on a phone, Collect now's (greyed out
                      by then in the app anyway). */}
                  {wide ? (
                    <>
                      <States className="bmc-slot" align="end" value={s.hauled ? "back" : "day"} states={{
                        day: <span className="bmc-day"><ICONS.Calendar size={16} strokeWidth={1.5} aria-hidden="true" />Collection: Thursday 9:00</span>,
                        back: <MacButton icon={ICONS.Undo2} data-target="putback">Put it back</MacButton>,
                      }} />
                      <MacButton icon={ICONS.Truck} data-target="collect" disabled={kerb !== "out"}>Collect now</MacButton>
                    </>
                  ) : (
                    <States className="bmc-slot" align="end" value={s.hauled ? "back" : "collect"} states={{
                      collect: <MacButton icon={ICONS.Truck} data-target="collect" disabled={kerb !== "out"}>Collect now</MacButton>,
                      back: <MacButton icon={ICONS.Undo2} data-target="putback">Put it back</MacButton>,
                    }} />
                  )}
                </div>
                <Popover show={s.sheet} origin="top" className="bmc-sheet">
                  <Crab className="bmc-sheet__icon" />
                  <div className="bmc-sheet__title">Collect 3 items (7.91 GB)?</div>
                  <div className="bmc-sheet__msg">Everything on the kerb goes to the Trash. You can put it back from Hauls until the Trash is emptied.</div>
                  <div className="bmc-sheet__buttons">
                    <MacButton>Cancel</MacButton>
                    <MacButton primary data-target="confirm">Move to Trash</MacButton>
                  </div>
                </Popover>
              </div>
              {wide && (
                <aside className="bmc-chat" aria-hidden="true">
                  <div className="bmc-chat__head">
                    <Crab className="bmc-chat__crab" mood="onRadio" />
                    <span className="bmc-chat__who"><span>Bin Man</span><span>Head office on the radio</span></span>
                  </div>
                  <div className="bmc-chat__body">
                    <span className="bmc-chat__q">What's eating my disk?</span>
                    <p className="bmc-chat__a">Six piles of builder's rubble, 7.9 GB all told. The card below has the ones I'm sure about.</p>
                    <div className="bmc-chat__card">
                      <span className="bmc-chat__card-title">Old project rubble</span>
                      <span className="bmc-chat__card-sub">4 folders · 7.99 GB</span>
                    </div>
                  </div>
                </aside>
              )}
            </div>
          </Window>
        );
      }}
    </Stage>
  );
}
