import { Header, Footer } from "../components/Chrome.jsx";
import { Crab } from "../components/Pixel.jsx";
import { PRIVACY_MD, RELEASES } from "../config.js";

export const PRIVACY_DESCRIPTION =
  "What this website and the Bin Man app read, keep and send. The site counts visits with Cloudflare Web Analytics, without cookies. The app has no analytics, and reads names, sizes and dates, never what's inside your files.";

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
            <li><strong>No cookies, no ads.</strong> The fonts and pictures are served from this site, not from anyone else's.</li>
            <li><strong>Visits are counted.</strong> This site uses <a href="https://developers.cloudflare.com/web-analytics/">Cloudflare Web Analytics</a> to count visits. Every page loads a small script from Cloudflare (<code>static.cloudflareinsights.com</code>), which reports to Cloudflare through this site's own address (<code>/cdn-cgi/rum</code>): the page, the page you came from (both without anything after a "?"), your browser and system versions, how much memory the page uses, and how fast it loaded and responded (and which parts of it were slow), with a random number made afresh for each page. Cloudflare sorts visits by country and kind of device too. It doesn't use cookies. <a href="https://developers.cloudflare.com/speed/observatory/rum-beacon/">Cloudflare says</a> the script stores nothing in your browser and reads nothing stored there, and that your IP address, which comes with any web request, is discarded at the nearest data centre and not stored in its core databases or logs. It also says it <a href="https://www.cloudflare.com/web-analytics/">doesn't fingerprint people</a> to show these analytics. If you block the script, as many ad blockers do, nothing else on the site changes. None of this is in the app, which has no analytics.</li>
            <li><strong>One other outside request, on the home page.</strong> To show the latest version, your browser fetches Bin Man's public update feed (<code>appcast.xml</code>) from GitHub's <code>raw.githubusercontent.com</code>, without cookies and without telling GitHub which page you came from. GitHub sees your IP address, as any website you visit does. If that request fails, the page shows the version it was built with.</li>
            <li><strong>Downloads come from GitHub.</strong> The download button and the source links go to GitHub, under <a href="https://docs.github.com/site-policy/privacy-policies/github-general-privacy-statement">GitHub's privacy statement</a>.</li>
            <li><strong>Hosting.</strong> The site is served by Cloudflare. Like any web host, Cloudflare handles your IP address and browser details to deliver pages and keep the site safe from attacks, and it counts the requests it serves, whether or not you block the script above. Cloudflare also asks browsers that can to tell it (at <code>a.nel.cloudflare.com</code>) when a request to the site fails.</li>
            <li><strong>One thing is kept in your browser, and only if you play the game.</strong> Bin Run, the little game on this site, keeps your best score in your browser's local storage, under <code>binrun.best</code>. It's just a number, and it never leaves your browser. Everything else, the demo street included, is forgotten when you leave the page. "Send this to your Mac" and the game's Share button use your own share sheet or clipboard; the site never sees where it goes.</li>
          </ul>

          <h2>The Bin Man app</h2>
          <p>The full statement lives with the code, in <a href={PRIVACY_MD}>PRIVACY.md</a>. The short version:</p>
          <ul>
            <li><strong>It reads names, sizes and dates</strong> of files and folders in your home folder. It never opens your files to look inside. (The few small files it does read, such as an app's <code>Info.plist</code> when you uninstall it, are named below.)</li>
            <li><strong>Old projects.</strong> In your project folders only (the usual ones that exist, such as <code>~/Developer</code> and <code>~/Code</code>, and any you add), it reads the names and modification dates of files and folders, to find projects and when they last changed, and the sizes of their build folders. A <code>.git</code> folder's own dates count as activity; nothing inside a file is read.</li>
            <li><strong>Moved out.</strong> What removed apps left in <code>~/Library</code> (names and dates), against the bundle ids of what's installed and running, read from apps' and plug-ins' <code>Info.plist</code> files and launch agents.</li>
            <li><strong>App names.</strong> For a folder in Caches or Logs named after an app's identifier, it asks macOS for the installed app with that identifier and shows that app's name and icon. Those names stay in memory: they aren't saved, and aren't sent to Claude.</li>
            <li><strong>AI models.</strong> Names, sizes and dates in the model folders of Hugging Face, LM Studio and Ollama. The sign-in tokens and keys beside them are never looked at.</li>
            <li><strong>The weigh-in</strong> ("What's eating my disk?"), only when you start it: the names, sizes and modification dates of files and folders in your home folder, to add them up and show the biggest. Private places are never opened, listed or measured; links aren't followed, other disks aren't looked at, and nothing kept in the cloud is downloaded. For simulators it also reads one small file in each device's folder, <code>device.plist</code>, for the device's name, system and when it was last started. Results stay in memory until you quit or weigh again: they're never saved, and never sent anywhere.</li>
            <li><strong>Uninstalling an app</strong>, only when you drop one on him or choose File › Uninstall an App…, and the same when he only tidies an app's leftovers. It reads that app's <code>Info.plist</code> (identifier, name and version) and code signature, the <code>Info.plist</code>s of the helpers inside it and of your other installed apps (to tell what's shared), Spotlight's "last opened" date, the names, sizes and dates of items in <code>~/Library</code>, which program a launch agent starts, and from macOS whether the app is open. None of it is kept beyond the kerb and haul records of what you put out, and none of it is sent anywhere.</li>
            <li><strong>Full Disk Access is optional.</strong> It lets him see the Trash and old iPhone backups, weigh other apps' containers and your Music library in the weigh-in (without it he doesn't look there), and remove an app's containers when you uninstall it. To tell whether he has it, he opens macOS's privacy database for reading and closes it at once without reading anything, or lists the names in <code>~/Library/Safari</code>.</li>
            <li><strong>What can be moved.</strong> To tell whether you can move something, it reads the item's and its folder's ownership, permissions, flags and access-control list. When something stays on the kerb, the reason and the system's error (with its path) are kept on your Mac with the kerb and haul records; the system log gets a reason code and error numbers, never the path. "Copy details" uses your clipboard only when you press it.</li>
            <li><strong>Memory.</strong> It reads the system's memory pressure and totals and, while the Memory panel or the menu bar glance is showing (or now and then while memory is tight), the names, icons, memory sizes and launch times of the apps running in your account. That's read on your Mac from macOS's own process information, kept only in memory while Bin Man runs, and never saved or sent anywhere, except to Claude if you ask head office about memory. It only asks an app to quit when you click Quit on it.</li>
            <li><strong>Some places are never looked into:</strong> SSH and GPG keys, cloud credentials, your keychains, iCloud Drive and other synced storage, Mail, Messages, Calendars, Contacts, Safari and other browser profiles, password managers, Photos and Music libraries, and Bin Man's own records. A folder's size leaves them out, and a folder with one inside isn't put out or collected.</li>
            <li><strong>What was wrong before 0.14.0.</strong> Until then that wasn't fully true: sizing a large folder could add up what was inside private places, the chat could be sent totals and counts that included them, and a folder with something private inside could be collected. <a href="/#faq">The FAQ says exactly what happened</a> ("What did 0.14.0 fix?"), and so does the changelog.</li>
            <li><strong>Everything it keeps stays on your Mac:</strong> what's on the kerb, your keep list, the haul history and the last scan, in <code>~/Library/Application Support/BinMan/</code>; its settings and what he remembers about you (whether you've met, finds shown, trophies seen) in <code>~/Library/Preferences/uk.co.stevenmckinnon.binman.plist</code>; a downloaded update, until it's installed, in <code>~/Library/Caches/uk.co.stevenmckinnon.binman</code>. Delete the first two to remove everything. Head office conversations are saved by the Claude Code command itself, under <code>~/.claude/projects/</code>.</li>
            <li><strong>No analytics, no crash reporting, no accounts.</strong></li>
            <li><strong>Updates.</strong> About once a day, and when you choose Check for Updates, the app downloads the same public update feed from GitHub, and downloads signed updates from <a href={RELEASES}>GitHub Releases</a> if you agree to one. GitHub sees an ordinary web request: your IP address and the app's name and version. Nothing about your files, your scans, the kerb or your settings is sent. You can turn the check off in Settings › General › Updates.</li>
            <li><strong>Head office (the optional chat) is the only thing that sends anything about your Mac</strong>, and only while you use it. It goes to Anthropic through the Claude Code command you installed and signed in to yourself, under your own Claude account. It sends a short summary of your bins, what you type, and the names, paths, sizes and dates its read-only tools look at inside your home folder; sizes leave out anything in a private place, and say how many were left out. Only if you ask what uninstalling an app would remove, it also sends that app's name, identifier, version, location and size, and what in <code>~/Library</code> would go with it (names, paths, sizes and why each matched). Only if you ask it about memory, it also sends memory pressure and totals, and the names, memory sizes, helper counts and how long they've been open of the apps running in your account. It never sends what's inside your files, anything in the places listed above, your keep list's paths or your settings. It can only look and suggest: it can't delete, move or open anything, it can't start an uninstall, and it can't quit an app.</li>
            <li><strong>Notifications.</strong> Bin day reminders and the optional critical-memory notification are local notifications from your Mac; they go nowhere else, and are off until you turn them on.</li>
            <li><strong>Nothing is deleted without you choosing it.</strong> Collection moves things to the Trash, and you can put them back while they're there. Outside your home folder it can move one kind of thing only: a whole app in an Applications folder that you chose to uninstall.</li>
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
