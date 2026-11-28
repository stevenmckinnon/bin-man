import { Stage } from "../kit/stage";
import { Window, Bar } from "../kit/window";
import { Row } from "../kit/parts/Row";
import { BrandMark } from "../kit/parts/BrandMark";
import { Spinner } from "../kit/parts/Spinner";
import { Collapse, Count, Swap, States } from "../kit/motion";
import { Eye, Settings } from "lucide-react";
import { MacCheck, FolderGlyph, MacButton, ToolbarLead, ToolbarIcons, ICONS } from "../parts.jsx";
import { Crab } from "../../components/Pixel.jsx";
import "../binman.css";
import "./memory.css";

// Memory, the honest way (0.12.0). Started from the `table-edit` gold (one window, a list edited in place, the
// figure it feeds moving a beat after the edit), with the code copied from this site's `keep` demo (itself from
// the `close-up` gold: one window close in, the row leaving as `gmail`'s archive does and the rows below closing
// up in one motion), so the window, toolbar and tokens are the family's. The status changing on its own chip is
// `dark-hero`'s. Beats:
//   1. pressure turns tight on its own: the toolbar's memory gauge goes amber and "Memory" opens to "Memory tight";
//   2. the gauge is clicked: the Memory panel takes the bin list's place, as it does in the app: his headline, the
//      breakdown bar, the open apps biggest first; Figma carries his reason (Voice.Memory.reason);
//   3. Quit on Figma: the button asks ("Asking…"), then the row leaves and the rows below close up;
//   4. a beat later app memory shrinks in the bar and free grows, the gauge and the panel's tag settle back to
//      normal, and he says so (Voice.Memory.quitWorked): the payoff, held;
//   5. "Back to the bins" closes the panel: the visible cause of the reset (the next look is a new one).
// Real strings: the gauge, his two lines, the panel's title and tag, the legend, the apps, Quit, Back to the bins.
// The apps are ones the Stageshow kit carries real marks for (references/brands.md): no invented logos.

const APPS = [
  { id: "figma", brand: "figma", name: "Figma", details: "+9 helpers · Open 4 days", size: "6.42 GB" },
  { id: "slack", brand: "slack", name: "Slack", details: "+3 helpers · Open 9 hr", size: "1.38 GB" },
  { id: "notion", brand: "notion", name: "Notion", details: "+4 helpers · Open 2 days", size: "820 MB" },
  { id: "zoom", brand: "zoom", name: "zoom.us", details: "+2 helpers · Open 1 hr", size: "410 MB" },
  { id: "linear", brand: "linear", name: "Linear", details: "+3 helpers · Open 6 hr", size: "290 MB" },
];
// Voice.Memory.reason(.openForDays(4)), its second variant
const REASON = "Been open 4 days. Quitting and reopening often shrinks it.";
// Voice.Memory.backgroundExplained: the quiet last line, with no button
const BACKGROUND = "Helpers, menu bar extras and macOS's own services running as you, plus Bin Man. Nothing here to quit.";

// A 16 GB Mac, before and after: the parts always add up to the whole, as the app's bar does. Swap stays where
// it was (macOS doesn't empty swap the moment there's room, and the panel doesn't pretend it does).
const PARTS = [
  { id: "app", name: "App memory", before: 9.5, after: 4.2 },
  { id: "wired", name: "Wired", before: 2.1, after: 2.1 },
  { id: "compressed", name: "Compressed", before: 2.3, after: 1.1 },
  { id: "cached", name: "Cached files", before: 0.9, after: 0.9, note: "macOS hands this back the moment it's needed" },
  { id: "free", name: "Free", before: 1.2, after: 7.7 },
];
const gb = (n) => (n < 1 ? `${Math.round(n * 1000)} MB` : `${n.toFixed(1)} GB`);

// His lines (Voice.Memory.headline at tight, Voice.Memory.quitWorked), broken where a phone's panel breaks them
const LINES = {
  head: ["Bit snug in here. One app you're done with would sort it."],
  gone: ["Figma's gone home. 6.42 GB back in the pot."],
};
const LINES_COMPACT = {
  head: ["Bit snug in here. One app you're", "done with would sort it."],
  gone: ["Figma's gone home.", "6.42 GB back in the pot."],
};

const initial = { level: "normal", open: false, asking: false, gone: false, after: false, line: "head" };
const poster = { ...initial, level: "warning", open: true };

async function script(a) {
  await a.wait(600);
  a.mark("tight");
  a.set({ level: "warning" });
  await a.wait(1200);
  a.mark("open");
  await a.click({ at: "gauge", x: 0.9, y: 0.8 });
  a.set({ open: true });
  await a.wait(1900);
  a.mark("quit");
  await a.click({ at: "quit", x: 0.84, y: 0.82 });
  a.set({ asking: true });
  await a.wait(1100);
  a.mark("gone");
  a.set({ gone: true });
  await a.move(AWAY, { duration: 700 });
  a.set({ after: true, level: "normal", line: "gone" });
  await a.wait(2900);
  a.mark("back");
  await a.click({ at: "back", x: 0.86, y: 0.82 });
  a.set({ open: false });
  await a.wait(450);
  // The panel is out of sight now: the next look at it starts fresh, unseen
  await a.snap({ asking: false, gone: false, after: false, line: "head" });
  await a.move(REST, { duration: 500 });
}

// Where the pointer rests between loops (on the bin's first rows, filler, near the gauge and Back it moves between), and where it goes after Quit (off the
// list, onto the quiet ground of the panel's header, clear of every word)
const REST = { wide: { x: 470, y: 150 }, compact: { x: 280, y: 150 } };
const AWAY = { wide: { x: 470, y: 112 }, compact: { x: 300, y: 112 } };

export default function MemoryDemo() {
  return (
    <Stage width={580} height={516} compact={{ below: 580, width: 358, height: 372 }} initial={initial} poster={poster}
      script={script} theme="dark" className="bm bm-memory" cursor={{ at: REST }}>
      {(s, rect, layout) => {
        const wide = layout === "wide";
        const parts = PARTS.map((p) => ({ ...p, bytes: s.after ? p.after : p.before }));
        return (
          <Window className="bmm-win" toolbar={wide ? <ToolbarIcons /> : undefined}
            lead={<ToolbarLead free={wide ? "49.5 GB free" : null} title={wide} memory={{ level: s.level, open: s.open, "data-target": "gauge", "data-cursor": "pointer" }} />}>
            <div className="bmm-split">
              <div className="bmm-main">
                <div className="bmm-views">
                  <BinView wide={wide} open={s.open} />
                  <Panel s={s} wide={wide} parts={parts} />
                </div>
                {wide && (
                  <div className="bmm-kerb">
                    <span className="bmm-kerb__text">Nothing out. Tick what can go and I'll do the lugging.</span>
                    <MacButton icon={ICONS.Truck} disabled>Collect now</MacButton>
                  </div>
                )}
              </div>
              {/* The chat pane begins exactly at the stage's edge: the window carries on past it */}
              <div className="bmm-chat" aria-hidden="true" />
            </div>
          </Window>
        );
      }}
    </Stage>
  );
}

/** What's below the street before the gauge is clicked: a bin, as the app shows it (filler: bars). */
function BinView({ wide, open }) {
  return (
    <div className="bmm-view bmm-bins" data-on={!open || undefined} aria-hidden={open || undefined}>
      <div className="bmm-binhead">
        <span className="bmm-binname">App caches</span>
        <span className="bmm-safety"><i />Safe to bin</span>
        <span className="bmm-binsize">2.5 GB</span>
      </div>
      <div className="bmm-binlist">
        {[150, 112, 176, 128, 96, 140, 118].slice(0, wide ? 7 : 5).map((w, i) => (
          <Row key={w} className="bmm-binrow" pad={8}
            lead={<span className="bmm-binlead"><MacCheck on={false} /><FolderGlyph /></span>}
            title={<Bar w={w} h={7} tone={3} />} subtitle={<Bar w={Math.round(w * 0.6)} h={6} tone={2} />}>
            <Bar w={[44, 38, 50, 40, 36, 46, 42][i]} h={7} tone={2} />
          </Row>
        ))}
      </div>
    </div>
  );
}

/** The Memory panel (MemoryViews.swift, MemoryPanel), in the bin list's place. */
function Panel({ s, wide, parts }) {
  const lines = (wide ? LINES : LINES_COMPACT)[s.line];
  return (
    <div className="bmm-view bmm-panel" data-on={s.open || undefined} aria-hidden={!s.open || undefined}>
      <div className="bmm-head">
        <div className="bmm-head__top">
          <span className="bmm-title">Memory</span>
          <span className="bmm-tag" data-level={s.level}>
            <i />
            <States value={s.level === "normal" ? "normal" : "tight"} align="start" states={{ tight: "Tight", normal: "Normal" }} />
          </span>
          <MacButton className="bmm-back" data-target="back">Back to the bins</MacButton>
        </div>
        <div className="bmm-line">
          <Crab className="bmm-line__crab" />
          <Swap id={s.line}>{lines.map((t, i) => <span key={t} className="bmm-line__text">{i === 0 ? "“" : ""}{t}{i === lines.length - 1 ? "”" : ""}</span>)}</Swap>
        </div>
        <div className="bmm-bar" aria-hidden="true">
          {parts.map((p) => <span key={p.id} className={`bmm-seg bmm-seg-${p.id}`} style={{ flexGrow: p.bytes }} />)}
        </div>
        <div className="bmm-legend">
          {(wide ? [[0, 1, 2, "swap"], [3, 4]] : [[0, 1], [2, 3], [4, "swap"]]).map((line, n) => (
            <div key={n} className="bmm-legend__line">
              {line.map((i) => i === "swap" ? (
                <span key="swap" className="bmm-key bmm-key-swap">
                  <span className="bmm-key__name">Swap used</span>
                  <span className="bmm-key__value">1.2 GB</span>
                </span>
              ) : (
                <span key={parts[i].id} className={`bmm-key bmm-key-${parts[i].id}`}>
                  <i />
                  <span className="bmm-key__name">{parts[i].name}</span>
                  <Count className="bmm-key__value" value={parts[i].bytes} format={gb} />
                  {parts[i].note && wide && <span className="bmm-key__note">({parts[i].note})</span>}
                </span>
              ))}
            </div>
          ))}
        </div>
      </div>
      <div className="bmm-apps">
        {wide && (
          <div className="bmm-apps__head">
            <span>Open apps</span>
            <span className="bmm-apps__hint">Biggest first. Quit asks the app to close normally, so it can ask about saving.</span>
          </div>
        )}
        <div className="bmm-list" data-crop="">
          {APPS.map((app) => {
            const figma = app.id === "figma";
            const quit = figma ? (
              <span className="bmm-quitslot">
                <States value={s.asking ? "asking" : "quit"} align="end" states={{
                  quit: <MacButton className="bmm-quit" data-target="quit">Quit</MacButton>,
                  asking: <span className="bmm-asking"><Spinner size={12} />Asking…</span>,
                }} />
              </span>
            ) : (
              <span className="bmm-quitslot"><MacButton className="bmm-quit">Quit</MacButton></span>
            );
            return (
              <Collapse key={app.id} open={!(figma && s.gone)}>
                <Row className="bmm-row" pad={8} data-target={`row-${app.id}`}
                  lead={<BrandMark brand={app.brand} size={24} />}
                  title={app.name} subtitle={app.details}
                  meta={wide ? undefined : <span className="bmm-size">{app.size}</span>}
                  preview={figma ? <span className="bmm-reason"><Eye size={12} strokeWidth={2} aria-hidden="true" /><span>{REASON}</span></span> : undefined}>
                  <span className="bmm-trail">
                    {wide && <span className="bmm-size">{app.size}</span>}
                    {quit}
                  </span>
                </Row>
              </Collapse>
            );
          })}
          <div className="bmm-bg">
            <Settings className="bmm-bg__icon" size={16} strokeWidth={1.5} aria-hidden="true" />
            <span className="bmm-bg__text">
              <span>macOS and background items</span>
              <span>212 processes · {BACKGROUND}</span>
            </span>
            <span className="bmm-bg__size">1.9 GB</span>
          </div>
        </div>
      </div>
    </div>
  );
}
