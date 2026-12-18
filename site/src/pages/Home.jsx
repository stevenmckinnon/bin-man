import { HERO, BINS, BIN_PLAIN, SAFETY_LABEL, STEPS, PROMISES, UNINSTALL, WEIGH_IN, BIN_DAY, MEMORY, HEAD_OFFICE, INSTALL, FAQ } from "../content.js";
import { REPO, BREW, BREW_LIVE } from "../config.js";
import { Header, Footer } from "../components/Chrome.jsx";
import { Bin, Crab } from "../components/Pixel.jsx";
import { StepScene } from "../components/StepScene.jsx";
import StreetDemo from "../islands/StreetDemo.jsx";
import DownloadCTA from "../islands/DownloadCTA.jsx";
import { DEMO_META } from "../demos/meta.js";

/**
 * A Stageshow demo of the app, prerendered as its poster frame (two images: the wide design and the phone one,
 * swapped by a container query) in the exact box the live stage will fill. main.jsx loads the demo itself only
 * when it comes near the screen, and never for reduced motion; the poster is the whole story without it.
 */
function Demo({ name }) {
  const m = DEMO_META[name];
  const img = (layout, [w, h]) => (
    <img className={`demo-poster demo-poster-${layout}`} src={`/demos/${name}-${layout}.webp`}
      srcSet={`/demos/${name}-${layout}.webp 1x, /demos/${name}-${layout}-2x.webp 2x`}
      width={w} height={h} alt="" loading="lazy" decoding="async" />
  );
  return (
    <figure className={`demo demo-${name}`} data-demo={name}>
      <div className="demo-box" role="img" aria-label={m.label}>
        {img("wide", m.wide)}
        {img("compact", m.compact)}
        <div className="demo-live" aria-hidden="true" />
      </div>
      <figcaption className="demo-caption">
        <span>{m.caption}</span>
        <button type="button" className="btn btn-small btn-ghost demo-pause" aria-label="Pause the demo" hidden>Pause</button>
      </figcaption>
    </figure>
  );
}

export default function Home({ release }) {
  return (
    <>
      <Header home />
      <main id="main">
        <section className="hero" aria-labelledby="hero-title">
          <div className="wrap hero-head">
            <p className="kicker">{HERO.kicker}</p>
            <h1 id="hero-title" className="display">{HERO.headline}</h1>
          </div>
          <div className="wrap hero-body">
            <p className="lede">{HERO.lede}</p>
            <div className="island" data-island="cta" data-variant="hero"><DownloadCTA release={release} variant="hero" /></div>
          </div>
          <div className="island" id="island-street"><StreetDemo /></div>
        </section>

        <section className="section" id="how" aria-labelledby="how-title">
          <div className="wrap">
            <p className="eyebrow">How it works</p>
            <h2 id="how-title" className="display">Right then. Here's the round.</h2>
            <ol className="steps">
              {STEPS.map((s) => (
                <li key={s.n} className="step">
                  <div className="step-art"><StepScene kind={s.sprite} /></div>
                  <h3><span className="step-n" aria-hidden="true">{s.n}</span>{s.title}</h3>
                  <p>{s.text}</p>
                </li>
              ))}
            </ol>
            <div className="real-one"><Demo name="collect" /></div>
          </div>
        </section>

        <section className="section section-bins" id="bins" aria-labelledby="bins-title">
          <div className="wrap">
            <p className="eyebrow">What he checks</p>
            <h2 id="bins-title" className="display">Eleven bins. One for each kind of clutter.</h2>
            <p className="section-lede">Green bins are safe to bin. Amber ones are your stuff, so have a look first. The dark one with the red lid is the Trash. (Memory isn't a bin. It gets <a href="#memory">a gauge of its own</a>.)</p>
            <ul className="bins">
              {BINS.map((b) => (
                <li key={b.id} className={`bin-card bin-${b.safety}`}>
                  <Bin safety={b.safety} level={b.id === "trash" ? 2 : 3} />
                  <div>
                    <p className="bin-nick">{b.nick}</p>
                    <h3>{b.name}</h3>
                    <p className={`pill pill-${b.safety}`}>{SAFETY_LABEL[b.safety]}</p>
                    <p className="bin-plain">{BIN_PLAIN[b.id]}</p>
                  </div>
                </li>
              ))}
            </ul>
          </div>
        </section>

        {/* The weigh-in, after the bins: where the space went, without judging any of it. A still panel, drawn as HTML. */}
        <section className="section" id="weigh-in" aria-labelledby="weigh-title">
          <div className="wrap">
            <p className="eyebrow">The weigh-in</p>
            <h2 id="weigh-title" className="display">{WEIGH_IN.heading}</h2>
            <p className="section-lede">{WEIGH_IN.lede}</p>
            <div className="split-memory">
              <figure className="weigh">
                <p className="weigh-line"><Crab mood="clipboard" /><q>{WEIGH_IN.line}</q></p>
                <ul>
                  {WEIGH_IN.rows.map(([name, size, w]) => (
                    <li key={name}>
                      <span>{name}</span><span>{size}</span>
                      <svg viewBox="0 0 100 4" preserveAspectRatio="none" shapeRendering="crispEdges" aria-hidden="true"><path fill="#4a4e58" d="M0 0h100v4H0z" /><path fill="#e09a2b" d={`M0 0h${w}v4H0z`} /></svg>
                    </li>
                  ))}
                  <li className="weigh-private"><span>Private, not looked in</span><span>not measured</span></li>
                </ul>
                <figcaption>Pretend sizes.</figcaption>
              </figure>
              <ul className="points weigh-points">{WEIGH_IN.points.map((p) => <li key={p}>{p}</li>)}</ul>
            </div>
          </div>
        </section>

        {/* Uninstalling, after the bins and the weigh-in: the other thing he takes away, and just before the safety promise,
            which names it as the one exception to "inside your home folder". The demo sits on the right, so the
            page alternates: bins (grid), this (demo right), safety, bin day (demo right after the navy break). */}
        <section className="section section-uninstall" id="uninstall" aria-labelledby="uninstall-title">
          <div className="wrap">
            <p className="eyebrow">Uninstalling apps</p>
            <h2 id="uninstall-title" className="display">{UNINSTALL.heading}</h2>
            <p className="section-lede">{UNINSTALL.lede}</p>
            <div className="split-uninstall">
              <div className="uninstall-copy">
                <ul className="memory-beats">
                  {UNINSTALL.beats.map((b) => <li key={b.title}><h3>{b.title}</h3><p>{b.text}</p></li>)}
                </ul>
                <p className="note uninstall-store">{UNINSTALL.appStore}</p>
              </div>
              <Demo name="uninstall" />
            </div>
          </div>
        </section>

        <section className="section section-night" id="safety" aria-labelledby="safety-title">
          <div className="wrap">
            <p className="eyebrow">The safety promise</p>
            <h2 id="safety-title" className="display">Safe as houses.</h2>
            <p className="section-lede">The rules he works by. They're written into the app's code, not just this page, and the code is <a href={REPO}>open for anyone to read</a>.</p>
            <ul className="promises">
              {PROMISES.map((p) => (
                <li key={p.title}>
                  <h3><TickIcon />{p.title}</h3>
                  <p>{p.text}</p>
                </li>
              ))}
            </ul>
            <div className="safety-demo"><Demo name="keep" /></div>
          </div>
        </section>

        <section className="section" id="bin-day" aria-labelledby="binday-title">
          <div className="wrap split">
            <div>
              <p className="eyebrow">Bin day</p>
              <h2 id="binday-title" className="display">Same day every week.</h2>
              <p className="section-lede">Like the real thing: set it once and your Mac stays tidy without you having to remember.</p>
              <ul className="points">{BIN_DAY.points.map((p) => <li key={p}>{p}</li>)}</ul>
            </div>
            <Demo name="binday" />
          </div>
        </section>

        {/* Memory, after bin day: the other thing he keeps an eye on day to day, and before head office, whose
            lists say what memory it sees. The demo sits on the left so it alternates with bin day's. */}
        <section className="section section-memory" id="memory" aria-labelledby="memory-title">
          <div className="wrap">
            <p className="eyebrow">Memory</p>
            <h2 id="memory-title" className="display">{MEMORY.heading}</h2>
            <p className="section-lede">{MEMORY.lede}</p>
            <div className="split-memory">
              <Demo name="memory" />
              <div className="memory-copy">
                <ul className="memory-beats">
                  {MEMORY.beats.map((b) => <li key={b.title}><h3>{b.title}</h3><p>{b.text}</p></li>)}
                </ul>
                <p className="memory-quiet">{MEMORY.quiet}</p>
                <p className="note memory-wont">{MEMORY.wont}</p>
              </div>
            </div>
          </div>
        </section>

        <section className="section section-office" id="head-office" aria-labelledby="office-title">
          <div className="wrap">
            <div className="office-head">
              <Crab mood="onRadio" />
              <div>
                <p className="eyebrow">Head office (optional)</p>
                <h2 id="office-title" className="display">He radios head office.</h2>
              </div>
            </div>
            <p className="section-lede">Head office is Claude. Ask "What's eating my disk?" and it looks around, names, sizes and dates only, then suggests a cleanup for you to approve.</p>
            <p className="note">{HEAD_OFFICE.needs}</p>
            <div className="office-demo"><Demo name="office" /></div>
            <div className="office-grid">
              <div className="ledger">
                <h3>What goes to head office</h3>
                <p className="ledger-sub">Only while you're using the chat, through your own Claude Code sign-in:</p>
                <ul>{HEAD_OFFICE.sent.map((s) => <li key={s}>{s}</li>)}</ul>
              </div>
              <div className="ledger ledger-never">
                <h3>What never goes</h3>
                <ul>{HEAD_OFFICE.notSent.map((s) => <li key={s}>{s}</li>)}</ul>
              </div>
              <p className="office-can">{HEAD_OFFICE.can}</p>
            </div>
          </div>
        </section>

        <section className="section section-install" id="install" aria-labelledby="install-title">
          <div className="wrap split split-install">
            <div>
              <p className="eyebrow">Install</p>
              <h2 id="install-title" className="display">Get him on your round.</h2>
              <ol className="install-steps">
                {INSTALL.map((s, i) => (
                  <li key={s.title}>
                    <span className="install-n" aria-hidden="true">{i + 1}</span>
                    <div><h3>{s.title}</h3><p>{s.text}</p></div>
                  </li>
                ))}
              </ol>
            </div>
            <div className="install-side">
              <div className="island" data-island="cta" data-variant="install"><DownloadCTA release={release} variant="install" /></div>
              {BREW_LIVE && <p className="note">Or with Homebrew: <code>{BREW}</code></p>}
            </div>
          </div>
        </section>

        <section className="section" id="faq" aria-labelledby="faq-title">
          <div className="wrap narrow">
            <p className="eyebrow">Questions</p>
            <h2 id="faq-title" className="display">Fair questions.</h2>
            <div className="faq">
              {FAQ.map(({ q, a }) => (
                <details key={q}>
                  <summary>{q}</summary>
                  <p>{a}{q.startsWith("What does it send") && <> <a href="/privacy">Read the privacy page</a>.</>}</p>
                </details>
              ))}
            </div>
          </div>
        </section>
      </main>
      <Footer version={release?.version} />
    </>
  );
}

function TickIcon() {
  return (
    <svg className="tick-icon" viewBox="0 0 8 7" width="16" height="14" aria-hidden="true" shapeRendering="crispEdges">
      <path fill="currentColor" d="M7 0h1v2H7zM6 2h1v1H6zM5 3h1v1H5zM4 4h1v1H4zM3 5h1v2H3zM2 4h1v2H2zM1 3h1v2H1zM0 2h1v2H0z" />
    </svg>
  );
}
