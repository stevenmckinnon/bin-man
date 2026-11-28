import { Header, Footer } from "../components/Chrome.jsx";
import { NOT_FOUND } from "../content.js";
import CrabBadge from "../islands/CrabBadge.jsx";

export default function NotFound() {
  return (
    <>
      <Header />
      <main id="main" className="page page-404">
        <div className="wrap narrow">
          <div className="island" id="island-crab"><CrabBadge line={NOT_FOUND.line} /></div>
          {/* Bin Run, the way the dinosaur lives on a browser's offline page. The box is the game's exact size, so
              nothing moves when it loads (after first paint); without JavaScript, /nojs.css hides it and the hint. */}
          <p className="run-hint">
            <span className="run-hint-keys">Lost? Press space. Might as well have a run while you're here.</span>
            <span className="run-hint-touch">Tap to have a run.</span>
          </p>
          <div className="run-slot" id="run-slot">
            <div className="run-slot-stage" />
            <div className="run-slot-bar" />
          </div>
          <h1 className="display">{NOT_FOUND.title}</h1>
          <p className="lede">There's no page at this address. It may have moved, or the link may be mistyped.</p>
          <p className="links-404"><a className="btn btn-download" href="/">Back to the street</a> <a className="btn btn-ghost" href="/#faq">Questions</a></p>
        </div>
      </main>
      <Footer />
    </>
  );
}
