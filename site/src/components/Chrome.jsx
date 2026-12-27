import { DOWNLOAD_URL, REPO, RELEASES, LICENSE_URL } from "../config.js";
import { Crab } from "./Pixel.jsx";

export function Header({ home = false }) {
  const base = home ? "" : "/";
  return (
    <>
      <a className="skip" href="#main">Skip to content</a>
      <header className="site-header">
        <div className="wrap header-inner">
          <a className="brand" href="/" aria-label="Bin Man, home">
            <Crab mood="idle" />
            <span className="brand-name">Bin Man</span>
          </a>
          <nav className="nav" aria-label="Main">
            <a href={`${base}#how`}>How it works</a>
            <a href={`${base}#safety`}>Safety</a>
            <a href={`${base}#memory`}>Memory</a>
            <a href={`${base}#install`}>Install</a>
            <a href={`${base}#faq`}>FAQ</a>
          </nav>
          <a className="btn btn-small btn-download header-download" href={DOWNLOAD_URL} data-download="">Download</a>
        </div>
      </header>
    </>
  );
}

export function Footer({ version }) {
  return (
    <footer className="site-footer">
      <div className="wrap footer-inner">
        <div className="footer-brand">
          <Crab mood="sleeping" />
          <p><strong>Bin Man</strong> for macOS{version ? `, version ${version}` : ""}.<br />Free and open source under the MIT licence.</p>
        </div>
        <nav className="footer-links" aria-label="Footer">
          <a href={REPO}>Source on GitHub</a>
          <a href={RELEASES}>Releases</a>
          <a href={`${REPO}/issues`}>Report a problem</a>
          <a href="/system-data">What is System Data?</a>
          <a href="/privacy">Privacy</a>
          <a href={LICENSE_URL}>Licence</a>
        </nav>
        <p className="footer-small">© 2026 Steve McKinnon. This site counts visits with Cloudflare Web Analytics, without cookies. The app has no analytics. The crab is drawn in code, one pixel at a time.</p>
      </div>
    </footer>
  );
}
