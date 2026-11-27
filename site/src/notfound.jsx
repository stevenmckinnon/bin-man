import { hydrateRoot } from "react-dom/client";
import "./styles.css";
import CrabBadge from "./islands/CrabBadge.jsx";
import { NOT_FOUND } from "./content.js";

const el = document.getElementById("island-crab");
if (el) hydrateRoot(el, <CrabBadge line={NOT_FOUND.line} />);
