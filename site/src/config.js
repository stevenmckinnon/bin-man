// The few facts the site is built around. To move to a real domain, change SITE_URL here (or set the
// SITE_URL environment variable when building) and add the route in wrangler.jsonc. That's all.

const env = typeof process !== "undefined" && process.env ? process.env : {};

/** Where the site lives, with a trailing slash. workers.dev until there's a domain. */
export const SITE_URL = (env.SITE_URL || "https://bin-man.stevenmckinnon.workers.dev/").replace(/\/?$/, "/");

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
