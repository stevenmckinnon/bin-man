import { Header, Footer } from "../components/Chrome.jsx";
import { Crab } from "../components/Pixel.jsx";
import { DOWNLOAD_URL } from "../config.js";

export const SYSTEM_DATA_DESCRIPTION =
  "System Data is what your Mac's Storage settings can't file under anything else: caches, logs, swap and more. What's in it, what's safe to clear, and what to leave alone.";

const STORAGE = "https://support.apple.com/en-gb/guide/mac-help/mchl3d437fbc/mac";
const SNAPSHOTS = "https://support.apple.com/en-us/102154";

/** The weigh-in's "The rest" (RestLines in SurveyViews.swift). The sizes are made up. */
const REST = [["macOS itself", "14 GB", 23], ["Startup and update files", "10 GB", 16], ["Swap", "2 GB", 3], ["Couldn't tell you", "35 GB", 57]];

/** A guide. Facts about macOS are from the Apple pages it links to; check them again when a new macOS comes out. */
export default function SystemData({ release }) {
  return (
    <>
      <Header />
      <main id="main" className="page">
        <article className="wrap narrow prose">
          <div className="page-head">
            <Crab mood="clipboard" />
            <div>
              <p className="eyebrow">Guide</p>
              <h1 className="display">What is System Data on a Mac?</h1>
            </div>
          </div>
          <p className="lede">It's everything on your disk that macOS doesn't file under a heading of its own. Some of it is safe to clear, some clears itself, and some you should leave alone.</p>

          <h2>What's in it</h2>
          <p>Open System Settings, click General, then Storage, and System Data is one of the lines in the list. <a href={STORAGE}>Apple says</a> it's mostly things the system uses:</p>
          <ul>
            <li><strong>Caches and logs.</strong> Copies apps keep to be quicker, and the diaries they write as they go.</li>
            <li><strong>Swap,</strong> which is memory your Mac has written to disk, and other files macOS needs while it's running.</li>
            <li><strong>Odds and ends:</strong> temporary files, fonts, plug-ins, and the support files apps keep in your Library.</li>
          </ul>
          <p>Two big things are <em>not</em> in it, whatever you've read. macOS has its own line, and iPhone and iPad backups are under iOS files.</p>
          <p>The number goes up and down by itself, depending on what your Mac is doing. A big one isn't a fault.</p>

          <h2>Why there's no button to clear it</h2>
          <p>Storage settings only shows you the total. Apple leaves the system's share to macOS, and says to clear the rest in Finder or in the app that made it. So the trick is knowing which bits are yours.</p>

          <h2>What's safe to clear</h2>
          <ul>
            <li><strong>App caches.</strong> Quit the app first. In Finder, choose Go › Go to Folder, type <code>~/Library/Caches</code>, and move the folders of apps you recognise to the Trash. Leave the ones that start with <code>com.apple</code>. Apps make them again, so they'll be a bit slower the first time.</li>
            <li><strong>Old logs,</strong> in <code>~/Library/Logs</code>. You only need them if you're chasing a crash.</li>
            <li><strong>Developer leftovers,</strong> if you write code. Xcode's build files are in <code>~/Library/Developer/Xcode/DerivedData</code>, and npm, Homebrew and the rest each keep a cache. They're made or downloaded again when needed.</li>
          </ul>
          <p>None of it frees any space until you empty the Trash. Give it a day first, in case something misses its things.</p>

          <h2>What to clear in the app that made it</h2>
          <p>Docker, virtual machines and iPhone simulators keep huge files that look like junk and aren't. Remove what you don't need from inside Docker, the virtual machine app or Xcode. Deleting the files by hand can break them, or lose what's inside.</p>

          <h2>What to leave alone</h2>
          <ul>
            <li><strong><code>~/Library/Application Support</code>, as a whole.</strong> Caches can be made again. Some of what's in here is the only copy of your work or your settings.</li>
            <li><strong>Anything outside your home folder,</strong> such as <code>/System</code> and <code>/private/var</code>. That's macOS's side of the street.</li>
            <li><strong>Swap.</strong> macOS looks after it. If it's big, quit what you're not using, or restart.</li>
            <li><strong>Time Machine's local snapshots.</strong> <a href={SNAPSHOTS}>Apple says</a> your Mac keeps them for a day, and the one from your last backup until it needs the room. It removes them by itself, and counts the space as available anyway.</li>
          </ul>

          <h2>Or let him have a look</h2>
          <p>Bin Man is a free app that does the finding for you. His bins hold the caches, logs and leftovers above. You tick what goes, and it only ever goes to the Trash.</p>
          <p>For the big picture, press ⌘D. He weighs your home folder, biggest lumps first, then splits up the rest of the disk as far as macOS will say:</p>
          <figure className="weigh">
            <p className="weigh-line"><Crab mood="clipboard" /><span>The rest: 61 GB</span></p>
            <ul>
              {REST.map(([name, size, w]) => (
                <li key={name}>
                  <span>{name}</span><span>{size}</span>
                  <svg viewBox="0 0 100 4" preserveAspectRatio="none" shapeRendering="crispEdges" aria-hidden="true"><path fill="#4a4e58" d="M0 0h100v4H0z" /><path fill="#e09a2b" d={`M0 0h${w}v4H0z`} /></svg>
                </li>
              ))}
            </ul>
            <figcaption>Pretend sizes.</figcaption>
          </figure>
          <p>His lines won't match Apple's, because he counts by where things are and Apple counts by kind. When he doesn't know, he says so.</p>
          <div className="cta">
            <div className="cta-row"><a className="btn btn-download" href={DOWNLOAD_URL}>Download Bin Man</a><a className="btn btn-ghost" href="/">See how he works</a></div>
          </div>
          <p className="updated">Last checked against Apple's support pages in December 2026.</p>
        </article>
      </main>
      <Footer version={release?.version} />
    </>
  );
}
