// Small pieces of Bin Man's real UI, shared by the demos. Each one is drawn from the app's own views
// (Sources/BinMan/ContentView.swift, KerbViews.swift, Chat/ProposalCard.swift) and tokens (Chat/ChatTheme.swift);
// the look is binman.css. The street strip is the site's own port of the app's pixel art.

import { useEffect, useMemo, useState } from "react";
import { Folder, File, Truck, Hand, Undo2, Calendar, History, Trophy, Search, CircleCheck, PanelRight, MemoryStick, Paintbrush, Telescope, Sailboat, Umbrella, Coffee } from "lucide-react";
import { clock } from "./kit/clock";
import { streetRuns } from "../street/svg.js";
import { StreetLayout } from "../street/scene.js";

export const ICONS = { Folder, File, Truck, Hand, Undo2, Calendar, History, Trophy, Search, CircleCheck, PanelRight };

// The apps on the demos' Mac are invented: plain names, one neutral tile and a generic glyph each, nobody's logo.
const APP_GLYPHS = { Paintbox: Paintbrush, Stargazey: Telescope, Dinghy: Sailboat, Brolly: Umbrella, Kettle: Coffee };
export function AppTile({ name, size = 24 }) {
  const Glyph = APP_GLYPHS[name];
  return (
    <span className="bm-apptile" style={{ width: size, height: size, borderRadius: Math.round(size * 0.24) }}>
      <Glyph size={Math.round(size * 0.27) * 2} strokeWidth={1.75} aria-hidden="true" />
    </span>
  );
}

/** macOS's checkbox: a small rounded square, blue with a white tick when on. */
export function MacCheck({ on, ...rest }) {
  return (
    <span className="bm-check" data-on={on || undefined} {...rest}>
      <svg viewBox="0 0 12 12" width="12" height="12" aria-hidden="true">
        <path d="M2.6 6.3 5 8.6l4.4-5.2" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" />
      </svg>
    </span>
  );
}

/** The folder glyph the app's rows show (Finder's folder, tinted as the app draws it in dark mode). */
export function FolderGlyph({ size = 18 }) {
  return <Folder className="bm-folder" size={size} strokeWidth={1.5} aria-hidden="true" />;
}

/** A plain macOS push button, as the kerb bar and cards draw them. */
export function MacButton({ children, icon: Glyph, primary, disabled, className = "", ...rest }) {
  return (
    <span className={`bm-btn ${className}`} data-primary={primary || undefined} data-disabled={disabled || undefined} data-cursor="pointer" {...rest}>
      {Glyph && <Glyph size={14} strokeWidth={1.75} aria-hidden="true" />}
      <span className="bm-btn__label">{children}</span>
    </span>
  );
}

/** The free-space gauge and title in the window's toolbar. */
export function ToolbarLead({ free = "49.5 GB free", title = true, memory }) {
  return (
    <span className="bm-lead">
      <span className="bm-gauge"><span className="bm-gauge__fill" /></span>
      {free && <span className="bm-free">{free}</span>}
      <MemoryGauge {...memory} />
      {title && <span className="bm-title">Bin Man</span>}
    </span>
  );
}

/**
 * The toolbar's second gauge (MemoryViews.swift, MemoryGauge), on by default since 0.12.0: a chip, a dot in the
 * pressure's colour and a word, never a percentage. "Memory" in the secondary ink when pressure is normal;
 * "Memory tight" in the primary ink when it isn't, the extra word opening in place so the title beside it glides.
 * `open` is the pressed look it keeps while the Memory panel is showing.
 */
export function MemoryGauge({ level = "normal", open = false, ...rest }) {
  const tight = level !== "normal";
  return (
    <span className="bm-mem" data-level={level} data-open={open || undefined} {...rest}>
      <MemoryStick className="bm-mem__chip" size={13} strokeWidth={1.75} aria-hidden="true" />
      <i className="bm-mem__dot" />
      <span className="bm-mem__label">Memory<span className="bm-mem__more" aria-hidden={!tight || undefined}><span>{level === "critical" ? "\u00a0critical" : "\u00a0tight"}</span></span></span>
    </span>
  );
}

export function ToolbarIcons() {
  return (
    <span className="bm-tools" aria-hidden="true">
      <Search size={16} strokeWidth={1.5} />
      <CircleCheck size={16} strokeWidth={1.5} />
      <PanelRight size={16} strokeWidth={1.5} />
    </span>
  );
}

// The ten bins in the app's order (Catalog.swift, 0.14.0): caches, logs, Xcode, packages; old projects, moved out, downloads,
// big files, backups; the Trash. A narrow strip shows the first `bins` of them.
const SAFETY = ["safe", "safe", "safe", "safe", "review", "review", "review", "review", "review", "caution"];
const LEVELS = [3, 2, 4, 3, 3, 3, 2, 3, 3, 2];
/** The bin labels' names in the same order, for the demos that show them. */
export const BIN_NAMES = ["Caches", "Logs", "Xcode", "Packages", "Projects", "Moved out", "Downloads", "Big files", "Backups", "Trash"];
// Dusk, the street the app's own screenshots show: the sky purple, the lamps on.
export const HOUR = 19;
// The street is pixel art: it moves in whole cells, a frame at a time, exactly as the app draws it, so it is
// marked data-snap (an intended step) for the film's jump scan.
// Lorry rounds run at the app's 30 frames a second; pixel art moves in whole cells, so more would be wasted.
const FPS = 30;

/**
 * The street across the top of the window: the app's pixel art (the site's port of StreetView.swift), drawn as
 * SVG so it stays crisp at any stage scale. `bags` are the bags at the selected bin's kerb; `lorryAt` is the clock
 * time a collection started, and the lorry then drives its real round (LorryRoute: in, a stop at each bin with
 * bags, out, always within 3.6 s).
 */
export function StreetStrip({ cols, rows, bins: count = 10, selected = 2, bags = 0, lorryAt = null, mood = "idle", hour = HOUR, crate = 0, crab = selected, clear = false }) {
  const [elapsed, setElapsed] = useState(null);

  useEffect(() => {
    if (lorryAt == null) { setElapsed(null); return; }
    let id = 0, last = -1;
    const frame = () => {
      const e = Math.max(0, (clock.now() - lorryAt) / 1000);
      const f = Math.floor(e * FPS);
      if (f !== last) { last = f; setElapsed(f / FPS); }
      if (e < 3.8) id = clock.raf(frame);
    };
    id = clock.raf(frame);
    return () => clock.cancelRaf(id);
  }, [lorryAt]);

  const art = useMemo(() => {
    const collecting = lorryAt != null;
    // An uninstall's crate (`crate`: 1 while it waits on the kerb) is the lorry's load instead of the bin's bags.
    const crateRound = collecting && crate > 0;
    const crabSide = new StreetLayout(cols, rows, count).stand(Math.max(0, crab)).side;
    const binList = Array.from({ length: count }, (_, i) => ({
      safety: SAFETY[i] ?? "safe",
      level: i === selected && collecting && !crateRound && elapsed != null && elapsed > 1 ? 1 : LEVELS[i] ?? 2,
      open: i === selected,
      selected: i === selected,
      bags: i === selected && !collecting ? bags : 0,
      bagsAwaitingLorry: i === selected && collecting && !crateRound ? Math.max(1, bags) : 0,
      crabSide: i === crab ? crabSide : 0,
    }));
    return streetRuns({
      cols, rows, hour, t: collecting ? elapsed ?? 0 : 0.4, frozen: !collecting,
      bins: binList,
      crab: (l) => ({ x: crabLeft(l, crab, clear || bags > 0 || (collecting && !crateRound)), mood, walking: false, side: crabSide }),
      lorryElapsed: collecting ? elapsed ?? 0 : null,
      crate: collecting ? 0 : crate,
      crateAwaitingLorry: crateRound ? crate : 0,
    });
  }, [cols, rows, count, selected, bags, lorryAt, elapsed, mood, hour, crate, crab, clear]);

  return (
    <svg className="bm-street" data-snap="" viewBox={`0 0 ${art.width} ${art.height}`} preserveAspectRatio="none" shapeRendering="crispEdges" aria-hidden="true" focusable="false">
      {art.runs.map((r, i) => <path key={i} fill={r.fill} d={r.d} />)}
    </svg>
  );
}

// He stands on the bin's right, as the app puts him (StreetLayout.stand); a step further off it while bags are
// out (`clear`), so his claws never hide them.
const crabLeft = (l, i, clear) => l.stand(i).x + (clear ? 3 : 0);

/** The middle of him, in strip cells, for hanging his speech bubble over his head. */
export function crabCentre(cols, rows, count, selected, clear) {
  const l = new StreetLayout(cols, rows, count);
  return crabLeft(l, selected, clear) + l.crabCols / 2;
}

/** Bin labels under the street, as the app draws them: a short name and the size in monospaced digits. */
export function BinLabels({ labels, selected }) {
  return (
    <div className="bm-labels">
      {labels.map(([name, size], i) => (
        <span key={name} className="bm-label" data-selected={i === selected || undefined} data-empty={size === "—" || undefined}>
          <span className="bm-label__name">{name}</span>
          <span className="bm-label__size">{size}</span>
        </span>
      ))}
    </div>
  );
}
