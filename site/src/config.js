// The few facts the site is built around. SITE_URL is the site's one public address (set the SITE_URL
// environment variable when building to try another); the domain itself is attached in wrangler.jsonc.

const env = typeof process !== "undefined" && process.env ? process.env : {};

/** Where the site lives, with a trailing slash. */
export const SITE_URL = (env.SITE_URL || "https://thebinman.app/").replace(/\/?$/, "/");

export const REPO = "https://github.com/stevenmckinnon/bin-man";
export const RELEASES = `${REPO}/releases`;
export const DOWNLOAD_URL = `${REPO}/releases/latest/download/Bin-Man.dmg`;
export const APPCAST_URL = "https://raw.githubusercontent.com/stevenmckinnon/bin-man/main/appcast.xml";
export const PRIVACY_MD = `${REPO}/blob/main/PRIVACY.md`;
export const LICENSE_URL = `${REPO}/blob/main/LICENSE`;

export const MIN_MACOS = "14";
/**
 * Which Macs the released build runs on. scripts/release.sh refuses to ship a build that isn't universal
 * (arm64 and x86_64). The 0.9.0 test build checked for this site was arm64 only, as development builds are.
 */
export const ARCH = "universal";
export const MACS = ARCH === "universal"
  ? "Any Mac, Apple silicon or Intel, running macOS 14 Sonoma or later."
  : "Macs with Apple silicon (M1 or later) running macOS 14 Sonoma or later.";

/** Homebrew: the cask in the tap, live since 0.14.0. */
export const BREW = "brew install --cask stevenmckinnon/tap/bin-man";
export const BREW_LIVE = true;
