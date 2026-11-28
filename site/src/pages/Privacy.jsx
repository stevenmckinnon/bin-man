import { Header, Footer } from "../components/Chrome.jsx";
import { Crab } from "../components/Pixel.jsx";
import { PRIVACY_MD, RELEASES } from "../config.js";

export const PRIVACY_DESCRIPTION =
  "What this website and the Bin Man app read, keep and send. The site sets no cookies and runs no trackers. The app reads names, sizes and dates, never what's inside a file.";

export default function Privacy({ release }) {
  return (
    <>
      <Header />
      <main id="main" className="page">
        <div className="wrap narrow prose">
          <div className="page-head">
            <Crab mood="clipboard" />
            <div>
              <p className="eyebrow">Privacy</p>
              <h1 className="display">What he reads, keeps and sends.</h1>
            </div>
          </div>
          <p className="lede">Plain and exact, in two parts: this website, and the app.</p>

          <h2>This website</h2>
          <ul>
            <li><strong>No cookies, no analytics, no trackers, no ads.</strong> Nothing on this site identifies you or follows you around. The fonts and pictures are served from this site, not from anyone else's.</li>
            <li><strong>One outside request.</strong> To show the latest version, your browser fetches Bin Man's public update feed (<code>appcast.xml</code>) from GitHub's <code>raw.githubusercontent.com</code>, without cookies and without telling GitHub which page you came from. GitHub sees your IP address, as any website you visit does. If that request fails, the page shows the version it was built with.</li>
            <li><strong>Downloads come from GitHub.</strong> The download button and the source links go to GitHub, under <a href="https://docs.github.com/site-policy/privacy-policies/github-general-privacy-statement">GitHub's privacy statement</a>.</li>
            <li><strong>Hosting.</strong> The site is served by Cloudflare. Like any web host, Cloudflare handles your IP address and browser details to deliver pages and keep the site safe from attacks. No analytics or visitor logging is switched on for this site.</li>
            <li><strong>One thing is kept in your browser, and only if you play the game.</strong> Bin Run, the little game on this site, keeps your best score in your browser's local storage, under <code>binrun.best</code>. It's just a number, and it never leaves your browser. Everything else, the demo street included, is forgotten when you leave the page. "Send this to your Mac" and the game's Share button use your own share sheet or clipboard; the site never sees where it goes.</li>
          </ul>

          <h2>The Bin Man app</h2>
          <p>The full statement lives with the code, in <a href={PRIVACY_MD}>PRIVACY.md</a>. The short version:</p>
          <ul>
            <li><strong>It reads names, sizes and dates</strong> of files and folders in your home folder. It never opens a file to look inside.</li>
            <li><strong>Some places are never looked into:</strong> SSH and GPG keys, cloud credentials, your keychains, iCloud Drive and other synced storage, Mail, Messages, Calendars, Contacts, Safari and other browser profiles, password managers, Photos and Music libraries.</li>
            <li><strong>Everything it keeps stays on your Mac:</strong> what's on the kerb, your keep list, the haul history and the last scan, in <code>~/Library/Application Support/BinMan/</code>, and its settings in <code>~/Library/Preferences/uk.co.stevenmckinnon.binman.plist</code>. Delete both to remove everything.</li>
            <li><strong>No analytics, no crash reporting, no accounts.</strong></li>
            <li><strong>Updates.</strong> To offer new versions, the app checks the same public update feed on GitHub and downloads signed updates from <a href={RELEASES}>GitHub Releases</a>. Nothing about your files is sent.</li>
            <li><strong>Head office (the optional chat) is the only thing that sends anything about your Mac</strong>, and only while you use it. It goes to Anthropic through the Claude Code command you installed and signed in to yourself, under your own Claude account. It sends a short summary of your bins, what you type, and the names, paths, sizes and dates its read-only tools look at inside your home folder. It never sends what's inside a file, anything in the places listed above, your keep list's paths or your settings.</li>
            <li><strong>Nothing is deleted without you choosing it.</strong> Collection moves things to the Trash, where you can put them back.</li>
          </ul>

          <h2>Questions</h2>
          <p>Ask on <a href="https://github.com/stevenmckinnon/bin-man/issues">GitHub</a>. If this page and PRIVACY.md ever disagree, PRIVACY.md is the one that's kept with the code, and this page is wrong.</p>
          <p className="updated">Bin Man {release?.version ? `${release.version}, ` : ""}page last checked November 2026.</p>
        </div>
      </main>
      <Footer version={release?.version} />
    </>
  );
}
