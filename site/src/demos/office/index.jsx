import { Stage } from "../kit/stage";
import { Window, Bar } from "../kit/window";
import { Collapse, Count, Stream, States } from "../kit/motion";
import { Spinner } from "../kit/parts/Spinner";
import { Badge } from "../kit/controls/Badge";
import { Check, ChevronRight, SquarePen, Ellipsis, CircleCheck, ArrowUp } from "lucide-react";
import { Field } from "../kit/controls/Field";
import { StreetStrip, BinLabels, MacCheck, MacButton, ToolbarLead, ToolbarIcons, ICONS } from "../parts.jsx";
import { Crab } from "../../components/Pixel.jsx";
import "../binman.css";
import "./office.css";

// Head office: Bin Man's chat pane, beside the street it belongs to. Started from the `ai-cards` gold (a card of
// options opening in the thread, acted on from its own button, kept as the record) with `ai-chat`'s question,
// working rows and streamed answer. No sparkles, no purple: head office is the crab on his radio. Beats:
//   1. the empty pane's first suggestion is clicked and goes up as the question;
//   2. his checks appear as compact rows in his voice, each turning from a spinner to a tick;
//   3. the answer streams in with its own height, the checks fold into one line;
//   4. a proposal card opens in the thread: four build folders, sizes, reasons; one is unticked and the total
//      rolls (7.99 → 7.91 GB); payoff: "Put on the kerb" settles the card into its compact on-the-kerb record;
//   5. New chat (the pane's own button) clears the thread: the visible cause of the reset.
// Wide shows the window as it is, the chat on the right of the street. A phone gets the pane as a card over the
// top of the window (the overlapping-windows layout): the window's corner says what app it is.
// Real strings: the question, the checks, the answer, the card (all from the app's own sample
// turn, Chat/ChatSamples.swift, and Voice.swift).

const ITEMS = [
  { name: "node_modules", path: "…/old-shop-app", size: 2.31, label: "2.31 GB", why: "npm packages. npm install fetches them again." },
  { name: "CrabGame-fhqzwx", path: "…Xcode/DerivedData", size: 4.12, label: "4.12 GB", why: "Xcode's builder's rubble for a project last built in August." },
  { name: ".build", path: "~/Developer/crab-game", size: 1.48, label: "1.48 GB", why: "Swift build output. Rebuilt on the next swift build." },
  { name: "dist", path: "~/Developer/old-shop-app", size: 0.08, label: "86 MB", why: "A production build from March." },
];
const CHECKS = [
  ["Checked the disk", "61 GB free of 494 GB"],
  ["Had a look in ~/Developer", "412 items"],
  ["Went looking for builder's rubble", "6 piles, 7.9 GB"],
];
const QUESTION = "What's eating my disk?";
const ANSWER = "Six piles of builder's rubble, 7.9 GB all told. The card below has the ones I'm sure about.";
const WORDS = ANSWER.split(" ").length;
const LABELS = [["Caches", "2.5 GB"], ["Logs", "225 MB"], ["Xcode", "8.7 GB"], ["Packages", "3.1 GB"], ["Projects", "4.8 GB"], ["Moved out", "2.1 GB"], ["Downloads", "1.7 GB"], ["Big files", "—"], ["Backups", "24 GB"], ["Trash", "1.3 GB"]];

const initial = { asked: false, checks: 0, done: 0, words: 0, folded: false, card: false, ticked: [0, 1, 2, 3], settled: false };
const poster = { asked: true, checks: 3, done: 3, words: WORDS, folded: true, card: true, ticked: [0, 1, 2], settled: false };

async function script(a) {
  await a.wait(700);
  a.mark("ask");
  await a.click({ at: "chip", x: 0.8, y: 0.55 });
  a.set({ asked: true });
  await a.wait(700);
  a.mark("checks");
  for (let i = 1; i <= CHECKS.length; i++) {
    a.set({ checks: i });
    await a.wait(560);
    a.set({ done: i });
    await a.wait(140);
  }
  await a.wait(250);
  a.mark("answer");
  a.set({ folded: true });
  for (let i = 1; i <= WORDS; i++) {
    a.set({ words: i });
    await a.wait(45);
  }
  await a.wait(300);
  a.mark("card");
  a.set({ card: true });
  await a.wait(1300);
  await a.click({ at: "item-3", x: 0.5, y: 0.5 });
  a.set({ ticked: [0, 1, 2] });
  await a.wait(900);
  a.mark("kerb");
  await a.click({ at: "kerb", x: 0.68, y: 0.6 });
  a.set({ settled: true });
  await a.wait(700);
  // Up to the empty end of the pane's header, beside the New chat button it goes to next
  await a.move({ wide: { x: 900, y: 92 }, compact: { x: 252, y: 176 } }, { duration: 900 });
  await a.wait(1700);
  a.mark("reset");
  await a.click({ at: "newchat", x: 0.5, y: 0.5 });
  a.set(initial);
  await a.wait(900);
  await a.move(REST, { duration: 600 });
}

const REST = { wide: { x: 1000, y: 260 }, compact: { x: 300, y: 260 } };

function ChatPane({ s, wide }) {
  const bytes = s.ticked.reduce((n, i) => n + ITEMS[i].size, 0);
  return (
    <div className="bmo-pane" data-crop="">
      <div className="bmo-head">
        <Crab className="bmo-head__crab" mood={s.asked && !s.settled ? "onRadio" : "idle"} />
        <span className="bmo-head__who"><span>Bin Man</span><span>Head office on the radio</span></span>
        <span className="bmo-head__tools">
          <span className="bmo-icon" data-target="newchat" data-cursor="pointer"><SquarePen size={14} strokeWidth={1.75} aria-hidden="true" /></span>
          <span className="bmo-icon"><Ellipsis size={14} strokeWidth={1.75} aria-hidden="true" /></span>
        </span>
      </div>
      {/* A transcript scrolls: once it outgrows the pane, the oldest lines go up under the fade (a deliberate crop) */}
      <div className="bmo-thread" data-crop="">
        <div className="bmo-flow">
        <Collapse open={!s.asked}>
          <div className="bmo-empty">
            <Crab className="bmo-empty__crab" />
            <div className="bmo-empty__title">Right then. What are we looking at?</div>
            <div className="bmo-empty__text">I'll radio head office and have a proper look round. What you type, a short summary, and names, sizes and dates go to Claude. Never what's inside your files.</div>
            <div className="bmo-chips">
              <span className="bmo-chip" data-target="chip" data-cursor="pointer">{QUESTION}</span>
              <span className="bmo-chip">Find old project leftovers</span>
            </div>
          </div>
        </Collapse>
        <Collapse open={s.asked} reveal="drop" from="below">
          <div className="bmo-q"><span>{QUESTION}</span></div>
        </Collapse>
        <Collapse open={s.checks > 0}>
          <div className="bmo-turn">
            <div className="bmo-who"><Crab className="bmo-who__crab" />Bin Man</div>
            <div className="bmo-activity">
              <div className="bmo-act bmo-act--sum">
                <ChevronRight className="bmo-chev" data-open={!s.folded || undefined} size={12} strokeWidth={2} aria-hidden="true" />
                <States className="bmo-mark" value={s.done < CHECKS.length ? "busy" : "done"} states={{ busy: <Spinner size={12} />, done: <Check className="bmo-tick bmo-tick--quiet" size={13} strokeWidth={2.25} aria-hidden="true" /> }} />
                <States className="bmo-act__text" align="start" value={s.done < CHECKS.length ? "busy" : "done"} states={{ busy: <span>Having a look round</span>, done: <span>Had a look round · 3 checks</span> }} />
              </div>
              <Collapse open={!s.folded}>
                {CHECKS.map(([what, found], i) => (
                  <Collapse key={what} open={s.checks > i}>
                    <div className="bmo-act">
                      <States className="bmo-mark" value={s.done > i ? "done" : "busy"} states={{ busy: <Spinner size={12} />, done: <Check className="bmo-tick" size={13} strokeWidth={2.25} aria-hidden="true" /> }} />
                      <span className="bmo-act__text">{what.replace("~/Developer", "")}{what.includes("~/") && <code>~/Developer</code>} · {found}</span>
                    </div>
                  </Collapse>
                ))}
              </Collapse>
            </div>
            <Collapse open={s.words > 0}>
              <Stream className="bmo-answer" text={ANSWER} count={s.words} />
            </Collapse>
            <Collapse open={s.card} reveal="drop">
              <div className="bmo-card" data-settled={s.settled || undefined}>
                <Collapse open={!s.settled}>
                  <div className="bmo-card__top">
                    <div className="bmo-card__title"><span>Old project rubble</span><Badge tone="success" dot>Sure</Badge></div>
                    {wide && <div className="bmo-card__summary">Build folders and downloaded packages from three projects you haven't touched since spring.</div>}
                  </div>
                  <div className="bmo-items">
                    {ITEMS.map((it, i) => (
                      <div key={it.name} className="bmo-item">
                        <MacCheck on={s.ticked.includes(i)} data-target={`item-${i}`} data-cursor="pointer" />
                        <ICONS.Folder className="bmo-folder" size={15} strokeWidth={1.5} aria-hidden="true" />
                        <span className="bmo-item__main">
                          <span className="bmo-item__line"><b>{it.name}</b>{wide && <span className="bmo-item__path">{it.path}</span>}</span>
                          {wide && <span className="bmo-item__why">{it.why}</span>}
                        </span>
                        <span className="bmo-item__size">{it.label}</span>
                      </div>
                    ))}
                  </div>
                  <div className="bmo-card__foot">
                    <span className="bmo-total"><Count value={s.ticked.length} format={(n) => `${n}`} /> selected · <Count value={bytes} format={(n) => `${n.toFixed(2)} GB`} /></span>
                    {wide && <span className="bmo-notnow">Not now</span>}
                    <MacButton data-target="kerb">Put on the kerb</MacButton>
                  </div>
                </Collapse>
                <Collapse open={s.settled}>
                  <div className="bmo-settled">
                    <CircleCheck className="bmo-settled__mark" size={16} strokeWidth={2} aria-hidden="true" />
                    <span className="bmo-settled__text">
                      <span>3 things out on the kerb · 7.91 GB</span>
                      <span>Old project rubble</span>
                      <span className="bmo-settled__links"><span>Review</span><span>Take them back in</span></span>
                    </span>
                  </div>
                </Collapse>
              </div>
            </Collapse>

          </div>
        </Collapse>
        </div>
      </div>
      <Field className="bmo-composer" value="" placeholder="Ask me about anything on your Mac. @ for a bin…" focused={!s.asked}
        trailing={<span className="bmo-send"><ArrowUp size={12} strokeWidth={2.25} aria-hidden="true" /></span>} />
    </div>
  );
}

export default function OfficeDemo() {
  return (
    <Stage width={1072} height={680} compact={{ below: 640, width: 358, height: 520 }} initial={initial} poster={poster}
      script={script} theme="dark" className="bm bm-office" cursor={{ at: REST }}>
      {(s, rect, layout) => {
        const wide = layout === "wide";
        return (
          <>
            <Window className="bmo-win" lead={<ToolbarLead title={wide} />} toolbar={wide ? <ToolbarIcons /> : undefined}>
              <div className="bmo-split">
                <div className="bmo-main" aria-hidden="true">
                  <div className="bmo-strip"><StreetStrip cols={wide ? 193 : 114} rows={56} bins={wide ? 10 : 4} selected={2} mood={s.asked && !s.settled ? "onRadio" : "idle"} /></div>
                  {wide && <BinLabels labels={LABELS} selected={2} />}
                  {wide && (
                    <div className="bmo-filler">
                      <div className="bmo-filler__head"><span className="bmo-filler__bin">Xcode</span><Bar w={70} h={6} tone={3} /><Bar w={44} h={8} tone={3} className="bmo-filler__size" /></div>
                      {[150, 120, 170, 132, 110].map((w, i) => (
                        <div key={i} className="bmo-filler__row"><Bar w={16} h={16} r={4} tone={4} /><Bar w={w} h={7} tone={3} /><Bar w={48} h={7} tone={3} className="bmo-filler__size" /></div>
                      ))}
                    </div>
                  )}
                </div>
                {wide && <ChatPane s={s} wide />}
              </div>
            </Window>
            {/* The pane as a card: it clips its scrolling transcript, as the pane does in the app (a deliberate crop) */}
            {!wide && <div className="bmo-sheet" data-crop=""><ChatPane s={s} /></div>}
          </>
        );
      }}
    </Stage>
  );
}
