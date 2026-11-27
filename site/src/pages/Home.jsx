import { HERO, BINS, SAFETY_LABEL, STEPS, PROMISES, BIN_DAY, HEAD_OFFICE, INSTALL, FAQ } from "../content.js";
import { REPO } from "../config.js";
import { Header, Footer } from "../components/Chrome.jsx";
import { Bin, Crab, StepScene } from "../components/Pixel.jsx";
import StreetDemo from "../islands/StreetDemo.jsx";
import DownloadCTA from "../islands/DownloadCTA.jsx";

function Shot({ name, alt, width = 1600, height = 1009, single = false, className = "" }) {
  return (
    <figure className={`shot ${className}`}>
      <div className="shot-frame">
        <img src={`/screenshots/${name}.webp`}
          srcSet={single ? undefined : `/screenshots/${name}-800.webp 800w, /screenshots/${name}.webp 1600w`}
          sizes={single ? undefined : "(min-width: 1100px) 1070px, 100vw"} width={width} height={height} alt={alt}
          loading="lazy" decoding="async" />
      </div>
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
            <div className="real-one">
              <Shot name="main-dark" alt="Bin Man's window: the street of bins at night with the Xcode bin open, its contents listed below, and head office's proposal card in the chat on the right." />
              <p className="caption">The real thing: the street, the Xcode bin open, and a suggestion from head office on the right.</p>
            </div>
          </div>
        </section>

        <section className="section section-bins" id="bins" aria-labelledby="bins-title">
          <div className="wrap">
            <p className="eyebrow">What he checks</p>
            <h2 id="bins-title" className="display">Eight bins. One for each kind of clutter.</h2>
            <p className="section-lede">Green bins are safe to bin. Amber ones are your stuff, so have a look first. The dark one with the red lid is the Trash.</p>
            <ul className="bins">
              {BINS.map((b) => (
                <li key={b.id} className={`bin-card bin-${b.safety}`}>
                  <Bin safety={b.safety} level={b.id === "trash" ? 2 : 3} />
                  <div>
                    <p className="bin-nick">{b.nick}</p>
                    <h3>{b.name}</h3>
                    <p className={`pill pill-${b.safety}`}>{SAFETY_LABEL[b.safety]}</p>
                    <p className="bin-plain">{b.plain}</p>
                  </div>
                </li>
              ))}
            </ul>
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
            <Shot name="collect" alt="The lorry driving along the street to collect the bags at the kerb, and a find from Downloads offered up." />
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
            <p className="section-lede">Head office is Claude. Ask "What's eating my disk?" and it looks around for things rule-based cleaners miss, like old project build folders and leftovers from apps you've deleted, then suggests a cleanup for you to approve.</p>
            <p className="note">{HEAD_OFFICE.needs}</p>
            <div className="office-grid">
              <div className="office-lists">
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
              <Shot name="chat-pane" single width={564} height={945} className="shot-chat"
                alt="The chat pane: head office's findings in a table, then a proposal card called Old project rubble listing build folders with sizes and reasons, two paths turned down (SSH keys and a git history), and a Put on the kerb button." />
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
