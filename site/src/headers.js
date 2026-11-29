// Security headers, in one place: written to dist/_headers for Cloudflare's static assets, added by the
// Worker to the few responses it makes (the 404), and sent by `vite preview` so the policy is tested locally.
//
// The Content-Security-Policy allows this site's own files and two outside requests: the update feed on
// raw.githubusercontent.com, and the Cloudflare Web Analytics script. Cloudflare adds that script's tag to the
// HTML as it serves it (Web Analytics' automatic setup; there is no snippet or token in this repo): an external
// script with an integrity hash, at beacon.min.js/<version>, so the trailing slash matters. It reports to this
// site's own /cdn-cgi/rum, which 'self' in connect-src covers. The privacy page says all this; keep them in
// step. No inline scripts or styles anywhere (the JSON blocks in the HTML are data, not scripts, so CSP doesn't
// apply to them).
export const CSP = [
  "default-src 'none'",
  "script-src 'self' https://static.cloudflareinsights.com/beacon.min.js/",
  "style-src 'self'",
  "img-src 'self' data:",
  "font-src 'self'",
  "connect-src 'self' https://raw.githubusercontent.com",
  "manifest-src 'self'",
  "base-uri 'none'",
  "form-action 'none'",
  "frame-ancestors 'none'",
  "upgrade-insecure-requests",
].join("; ");

export const SECURITY_HEADERS = {
  "Content-Security-Policy": CSP,
  "X-Content-Type-Options": "nosniff",
  "Referrer-Policy": "strict-origin-when-cross-origin",
  "Permissions-Policy": "camera=(), microphone=(), geolocation=(), payment=(), usb=(), interest-cohort=(), browsing-topics=()",
  "Cross-Origin-Opener-Policy": "same-origin",
  "Cross-Origin-Resource-Policy": "same-origin",
  "X-Frame-Options": "DENY",
  "Strict-Transport-Security": "max-age=31536000; includeSubDomains",
};
