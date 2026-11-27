// Runs only for requests that match no file in dist/ (static assets are served without it; see
// wrangler.jsonc). It hands them to the assets binding, which answers with dist/404.html and a 404 status,
// and adds the same security headers the static files get from dist/_headers.
import { SECURITY_HEADERS } from "../src/headers.js";

export default {
  async fetch(request, env) {
    const response = await env.ASSETS.fetch(request);
    const headers = new Headers(response.headers);
    for (const [name, value] of Object.entries(SECURITY_HEADERS)) headers.set(name, value);
    // A miss under /assets/ must not inherit the year-long cache meant for real bundles.
    if (response.status >= 400) headers.set("Cache-Control", "public, max-age=0, must-revalidate");
    return new Response(response.body, { status: response.status, statusText: response.statusText, headers });
  },
};
