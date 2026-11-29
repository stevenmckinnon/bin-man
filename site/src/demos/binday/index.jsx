import { Stage } from "../kit/stage";
import { Popover } from "../kit/motion";
import { Wifi, Search } from "lucide-react";
import { Window } from "../kit/window";
import { MacButton, StreetStrip, BinLabels, ToolbarLead, ToolbarIcons } from "../parts.jsx";
import { Crab } from "../../components/Pixel.jsx";
import "../binman.css";
import "./binday.css";

// Bin day: the top of a Mac's screen, with Bin Man's window left open on the desktop and his crab in the menu bar. Started from the
// `corner-chip` gold's idea (one live fact about the whole product, at the screen's own corner) with the
// notification-over-a-desktop layout from references/framing.md and `panel-annotation`'s anchored panel; the
// banner's motion follows `dynamic-island`'s system-surface rules (true size, its own entrance and exit). Beats:
//   1. the evening before, his notification slides in from the screen's edge, as macOS brings one in;
//   2. it goes, the way banners do, back out to the right; the pointer goes to his crab in the menu bar;
//   3. payoff: the menu bar glance opens: his line, free space, what's on the kerb, the next bin day, memory, Collect now;
//   4. a click on the desktop closes it: the visible cause of the reset.
// Real strings: the notification (Voice.binDayReminder), the glance's rows and buttons (MenuBarView.swift,
// MemoryGlanceRows in MemoryViews.swift).

const initial = { note: false, glance: false };
const poster = { note: false, glance: true };

async function script(a) {
  await a.wait(600);
  a.mark("note");
  a.set({ note: true });
  await a.wait(3000);
  a.set({ note: false });
  a.mark("glance");
  await a.click({ at: "crab", x: 0.5, y: 0.55 });
  a.set({ glance: true });
  await a.wait(500);
  await a.move({ at: "collect", x: 0.7, y: 0.65 }, { duration: 800 });
  await a.wait(2200);
  a.mark("close");
  await a.click(REST_CLICK);
  a.set({ glance: false });
  await a.wait(700);
}

const LABELS = [["Caches", "2.5 GB"], ["Logs", "225 MB"], ["Xcode", "8.7 GB"], ["Packages", "3.1 GB"], ["Projects", "4.8 GB"], ["Moved out", "2.1 GB"], ["Downloads", "1.7 GB"], ["Big files", "—"], ["Backups", "24 GB"], ["Trash", "1.3 GB"]];

const REST = { wide: { x: 150, y: 330 }, compact: { x: 90, y: 260 } };
const REST_CLICK = REST;

function MenuBar() {
  return (
    <div className="bmd-menubar">
      <span className="bmd-item bmd-crab" data-target="crab" data-cursor="pointer"><Crab className="bmd-crab__art" /></span>
      <span className="bmd-item"><Search size={14} strokeWidth={2} aria-hidden="true" /></span>
      <span className="bmd-item"><Wifi size={15} strokeWidth={2} aria-hidden="true" /></span>
      <span className="bmd-item bmd-clock">Wed 18:02</span>
    </div>
  );
}

export default function BinDayDemo() {
  return (
    <Stage width={550} height={364} compact={{ below: 520, width: 358, height: 290 }} initial={initial} poster={poster}
      script={script} theme="dark" className="bm bm-binday" cursor={{ at: REST }}>
      {(s, rect, layout) => (
        <div className="bmd-screen">
          <MenuBar />
          {/* His window, left open on the desktop: the corner says whose banner and glance these are */}
          <Window className="bmd-win" lead={<ToolbarLead title={layout === "wide"} />} toolbar={layout === "wide" ? undefined : <ToolbarIcons />} aria-hidden="true">
            <div className="bmd-strip"><StreetStrip cols={layout === "wide" ? 233 : 101} rows={layout === "wide" ? 56 : 50} bins={layout === "wide" ? 10 : 4} selected={2} bags={3} mood="whistling" /></div>
            <BinLabels labels={LABELS.slice(0, layout === "wide" ? 6 : 4)} selected={2} />
            {layout === "wide" && (
              <div className="bmd-head">
                <span className="bmd-head__bin">Xcode</span>
                <span className="bmd-head__safety"><i />Safe to bin</span>
              </div>
            )}
          </Window>
          <div className="bmd-note" data-show={s.note || undefined}>
            <img className="bmd-note__icon" src="/icon-192.png" width="38" height="38" alt="" />
            <span className="bmd-note__text">
              <span className="bmd-note__head"><b>Bin day tomorrow at 9:00</b><span>now</span></span>
              <span className="bmd-note__body">Kerb's got 3 things, 7.91 GB on it. Last call for anything else.</span>
            </span>
          </div>
          <Popover show={s.glance} origin="top right" className="bmd-glance">
            <div className="bmd-glance__top">
              <Crab className="bmd-glance__crab" />
              <span>Bagged and on the kerb. 7.91 GB out so far.</span>
            </div>
            <div className="bmd-glance__rows">
              <span>Free space</span><span>49.5 GB of 494 GB</span>
              <span>On the kerb</span><span>3 items · 7.91 GB</span>
              <span>Bin day</span><span>Thursday at 9:00</span>
              {layout === "wide" && <><span>Last haul</span><span>4.2 GB, last Thursday</span></>}
              {/* Since 0.12.0 the glance shows memory pressure too, as a word and a dot (MemoryGlanceRows); the phone's
                  shorter glance keeps the three rows bin day is about, as it already leaves out the last haul */}
              {layout === "wide" && <><span>Memory</span><span className="bmd-mem"><i />Normal<span className="bmd-details">Details…</span></span></>}
            </div>
            <div className="bmd-glance__buttons">
              <MacButton>Scan</MacButton>
              <MacButton data-target="collect">Collect now</MacButton>
              <MacButton className="bmd-open">Open Bin Man</MacButton>
            </div>
          </Popover>
        </div>
      )}
    </Stage>
  );
}
