import { Stage } from "../kit/stage";
import { Window } from "../kit/window";
import { Row } from "../kit/parts/Row";
import { Collapse } from "../kit/motion";
import { FileArchive, FileVideo, Hand } from "lucide-react";
import { MacButton, ToolbarLead, ICONS } from "../parts.jsx";
import "../binman.css";
import "./keep.css";

// Keep this: one row of the Big files bin, kept for good. Started from the `close-up` gold (one control in its
// window's own chrome, the row whole across, nothing else asked of the eye); the window runs off the right edge
// through its chat pane, as `collect` does on a phone, with the row leaving as `gmail`'s
// archive does (the rows below close up, one motion) and an undo in the app's own bar. Beats:
//   1. the pointer rests on Taxes 2019.zip and its hover button appears, "Keep this", as the app shows it;
//   2. pressed: the row leaves, the rows below close up;
//   3. payoff: the kerb bar says Keeping "Taxes 2019.zip", with Undo beside it;
//   4. Undo is pressed and the row comes back where it was: the visible cause of the reset.
// Real strings: the bin, three files, the notice and its Undo (KerbViews.swift), the bar's buttons.

const ROWS = [
  { name: "Taxes 2019.zip", when: "Modified 6 years ago", size: "1.2 GB", icon: FileArchive },
  { name: "Screen Recording 2021-03-04.mov", when: "Modified 4 years ago", size: "2.1 GB", icon: FileVideo },
  { name: "Wedding film, raw.mov", when: "Modified 3 years ago", size: "1.8 GB", icon: FileVideo },
];

const initial = { hover: false, kept: false };
const poster = { hover: true, kept: false };

async function script(a) {
  await a.wait(600);
  a.mark("hover");
  await a.move({ at: "row-0", x: 0.45, y: 0.5 }, { duration: 700 });
  a.set({ hover: true });
  await a.wait(500);
  a.mark("keep");
  await a.click({ at: "keep", x: 0.96, y: 0.8 });
  a.set({ kept: true, hover: false });
  await a.wait(600);
  await a.move(REST_AFTER, { duration: 700 });
  a.mark("kept");
  await a.wait(1900);
  a.mark("undo");
  await a.click({ at: "undo", x: 0.92, y: 0.95 });
  a.set({ kept: false });
  await a.wait(900);
  await a.move(REST, { duration: 600 });
  await a.wait(300);
}

const REST = { wide: { x: 470, y: 120 }, compact: { x: 300, y: 110 } };
const REST_AFTER = { wide: { x: 300, y: 250 }, compact: { x: 200, y: 200 } };

export default function KeepDemo() {
  return (
    <Stage width={560} height={344} compact={{ below: 560, width: 358, height: 316 }} initial={initial} poster={poster}
      script={script} theme="dark" className="bm bm-keep" cursor={{ at: REST }}>
      {(s, rect, layout) => {
        const wide = layout === "wide";
        return (
          <Window className="bmk-win" lead={<ToolbarLead title={wide} />}>
            <div className="bmk-split">
            <div className="bmk-main">
            <div className="bmk-head">
              <span className="bmk-bin">Big files</span>
              <span className="bmk-safety"><i />Have a look first</span>
              {wide && <span className="bmk-size">6.0 GB</span>}
            </div>
            <div className="bmk-list">
              {ROWS.map((r, i) => (
                <Collapse key={r.name} open={!(i === 0 && s.kept)}>
                  <Row className="bmk-row" pad={8} data-target={`row-${i}`}
                    lead={<r.icon className="bmk-file" size={20} strokeWidth={1.25} aria-hidden="true" />}
                    title={r.name} subtitle={r.when}>
                    <span className="bmk-trail">
                      {i === 0 && (
                        <span className="bmk-keep" data-show={s.hover || undefined} data-target="keep" data-cursor="pointer">
                          <Hand size={13} strokeWidth={1.75} aria-hidden="true" />Keep this
                        </span>
                      )}
                      <span className="bmk-rowsize">{r.size}</span>
                    </span>
                  </Row>
                </Collapse>
              ))}
            </div>
            <div className="bmk-kerb">
              {wide && <span className="bmk-kerb__text">On the kerb: 2 items · 3.9 GB</span>}
              <span className="bmk-notice" data-show={s.kept || undefined}>
                <span>Keeping “Taxes 2019.zip”</span>
                <span className="bmk-undo" data-target="undo" data-cursor="pointer">Undo</span>
              </span>
              <MacButton icon={ICONS.Truck}>Collect now</MacButton>
            </div>
            </div>
            {/* The chat pane begins exactly at the stage's edge: the window carries on past it */}
            <div className="bmk-chat" aria-hidden="true" />
            </div>
          </Window>
        );
      }}
    </Stage>
  );
}
