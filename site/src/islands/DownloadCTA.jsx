import { useEffect, useState } from "react";
import { DOWNLOAD_URL, REPO, RELEASES, SITE_URL, MIN_MACOS, MACS } from "../config.js";
import { bytes } from "../street/lines.js";
import { onRelease } from "../release-store.js";

const formatDate = (iso) => new Date(iso).toLocaleDateString("en-GB", { day: "numeric", month: "long", year: "numeric", timeZone: "UTC" });

/** The download button, with what's in the box. On a phone it offers to send the link to a Mac instead. */
export default function DownloadCTA({ release: initial, variant = "hero" }) {
  const [release, setRelease] = useState(initial);
  const [live, setLive] = useState(false);
  const [status, setStatus] = useState("");

  useEffect(() => {
    setLive(true);
    return onRelease((r) => r && setRelease(r));
  }, []);

  const meta = [
    release ? `Version ${release.version}` : null,
    release?.size ? bytes(release.size) : null,
    `macOS ${release?.minimumSystemVersion?.replace(/\.0$/, "") || MIN_MACOS} or later`,
    "Free",
  ].filter(Boolean).flatMap((item, i) => [i ? " · " : null, <span key={item} className="cta-meta-item">{item}</span>]);

  // The same line style as the version, in the main ink: what people want to know before downloading.
  const trust = variant === "hero" && (
    <p className="cta-meta cta-trust">{["Notarized by Apple", "Open source", "No account"].flatMap((t, i) => [i ? " · " : null, <span key={t} className="cta-meta-item">{t}</span>])}</p>
  );

  const share = async () => {
    const data = { title: "Bin Man", text: "Bin Man, a bin man for my Mac. Open this on the Mac:", url: SITE_URL };
    try {
      if (navigator.share) { await navigator.share(data); window.dispatchEvent(new Event("binman:shared")); return; }
      await navigator.clipboard.writeText(SITE_URL);
      setStatus("Link copied. Paste it into a message to yourself.");
      window.dispatchEvent(new Event("binman:shared"));
    } catch (e) {
      if (e?.name !== "AbortError") setStatus(`Couldn't share from here. The address is ${SITE_URL}`);
    }
  };
  const mail = `mailto:?subject=${encodeURIComponent("Bin Man for my Mac")}&body=${encodeURIComponent(`Open this on the Mac: ${SITE_URL}`)}`;

  return (
    <div className={`cta cta-${variant}${live ? " is-live" : ""}`}>
      <div className="cta-mac">
        <div className="cta-row">
          <a className="btn btn-download" href={DOWNLOAD_URL} data-download="">
            <DownloadIcon />
            {release ? `Download Bin Man ${release.version}` : "Download Bin Man"}
          </a>
          {variant === "hero" && <a className="btn btn-ghost" href={REPO}>View source</a>}
        </div>
        <p className="cta-meta">{meta}</p>
        {trust}
        {variant === "install" && <p className="cta-req"><strong>Which Macs:</strong> {MACS} Signed with a Developer ID and notarized by Apple. Updates itself.</p>}
        {!release && <p className="cta-fallback">If the download doesn't start, every version is on <a href={RELEASES}>GitHub Releases</a>.</p>}
      </div>
      <div className="cta-phone">
        <p className="cta-phone-lede">Bin Man is a Mac app, so it installs on the Mac, not here. Send yourself the link:</p>
        <div className="cta-row">
          <button type="button" className="btn btn-download needs-js" onClick={share}>Send this to your Mac</button>
          <a className="btn btn-ghost" href={mail}>Email me the link</a>
        </div>
        <p className="cta-meta">{meta} · <span className="cta-meta-item"><a href={DOWNLOAD_URL} data-download="">Download anyway</a></span></p>
        {trust}
        <p className="cta-status" role="status">{status}</p>
      </div>
      {variant === "install" && release?.notes?.length > 0 && (
        <aside className="whats-new" aria-labelledby={`new-${variant}`}>
          <h3 id={`new-${variant}`}>What's new in {release.version}</h3>
          {release.date && <p className="whats-new-date">Released {formatDate(release.date)}</p>}
          <ul>{release.notes.map((n, i) => <li key={i}>{n}</li>)}</ul>
          <p><a href={release.notesUrl || `${RELEASES}/latest`}>Full release notes</a></p>
        </aside>
      )}
    </div>
  );
}

function DownloadIcon() {
  // A down arrow on the same pixel grid as everything else.
  return (
    <svg className="btn-icon" viewBox="0 0 7 8" width="14" height="16" aria-hidden="true" shapeRendering="crispEdges">
      <path fill="currentColor" d="M3 0h1v5H3zM1 3h1v1H1zM2 4h1v1H2zM5 3h1v1H5zM4 4h1v1H4zM3 5h1v1H3zM0 7h7v1H0z" />
    </svg>
  );
}
