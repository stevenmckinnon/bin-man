// Reads Bin Man's Sparkle feed (appcast.xml) for the newest release: version, size, date, minimum macOS and
// its notes as plain text. String matching, not an XML parser, so it runs the same at build time (Node) and
// in the browser. Notes come out as plain text and are rendered as text, never as HTML.

import { APPCAST_URL } from "./config.js";

const decode = (s) =>
  s.replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g, "$1")
    .replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&#39;|&apos;/g, "'")
    .replace(/&#(\d+);/g, (_, n) => String.fromCodePoint(Number(n))).replace(/&amp;/g, "&");
const strip = (s) => s.replace(/<[^>]*>/g, "").replace(/\s+/g, " ").trim();
const tag = (xml, name) => { const m = xml.match(new RegExp(`<${name}[^>]*>([\\s\\S]*?)</${name}>`)); return m ? decode(m[1]).trim() : null; };
const attr = (el, name) => { const m = el.match(new RegExp(`${name}="([^"]*)"`)); return m ? decode(m[1]) : null; };
const newer = (a, b) => a.localeCompare(b, undefined, { numeric: true }) > 0;

function notesFrom(description) {
  if (!description) return [];
  // The description is usually HTML (escaped or in CDATA). Keep list items, else paragraphs, else lines.
  const html = decode(description);
  let parts = [...html.matchAll(/<li[^>]*>([\s\S]*?)<\/li>/gi)].map((m) => strip(m[1]));
  if (!parts.length) parts = [...html.matchAll(/<p[^>]*>([\s\S]*?)<\/p>/gi)].map((m) => strip(m[1]));
  // Plain text or Markdown: a note a line, without the list dashes, bold and code marks.
  if (!parts.length) parts = html.replace(/<br\s*\/?>/gi, "\n").split(/\n+/).map((l) => strip(l.replace(/^\s*[-*]\s+/, "").replace(/\*\*|`/g, "")));
  return parts.filter(Boolean).slice(0, 6).map((p) => (p.length > 220 ? p.slice(0, 217) + "…" : p));
}

/** @returns {{version:string, size:number|null, date:string|null, minimumSystemVersion:string|null, notes:string[], notesUrl:string|null}|null} */
export function parseAppcast(xml) {
  if (typeof xml !== "string" || !xml.includes("<item")) return null;
  let best = null;
  for (const chunk of xml.split(/<item[\s>]/).slice(1)) {
    const item = chunk.split("</item>")[0];
    const enclosure = (item.match(/<enclosure\b[^>]*>/) || [""])[0];
    const version = tag(item, "sparkle:shortVersionString") || attr(enclosure, "sparkle:shortVersionString") || tag(item, "title");
    if (!version || !/^\d+(\.\d+)*/.test(version.replace(/^Version\s+/i, ""))) continue;
    const v = version.replace(/^Version\s+/i, "");
    const length = Number(attr(enclosure, "length"));
    const date = new Date(tag(item, "pubDate") || "");
    const candidate = {
      version: v,
      size: Number.isFinite(length) && length > 0 ? length : null,
      date: Number.isNaN(date.getTime()) ? null : date.toISOString(),
      minimumSystemVersion: tag(item, "sparkle:minimumSystemVersion"),
      notes: notesFrom(tag(item, "description")),
      notesUrl: tag(item, "sparkle:releaseNotesLink") || tag(item, "sparkle:fullReleaseNotesLink"),
    };
    if (candidate.notesUrl && !/^https:\/\//.test(candidate.notesUrl)) candidate.notesUrl = null;
    if (!best || newer(candidate.version, best.version)) best = candidate;
  }
  return best;
}

/** Fetches the live feed. Resolves to null on any failure: the page already has the build-time copy. */
export async function fetchRelease(timeoutMs = 6000) {
  try {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), timeoutMs);
    const res = await fetch(APPCAST_URL, { signal: controller.signal, cache: "no-cache", credentials: "omit", referrerPolicy: "no-referrer" });
    clearTimeout(timer);
    if (!res.ok) return null;
    return parseAppcast(await res.text());
  } catch {
    return null;
  }
}
