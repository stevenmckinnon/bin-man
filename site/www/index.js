// www.thebinman.app → https://thebinman.app, keeping the path and query. See wrangler.jsonc next to this.
const APEX = "https://thebinman.app";

export default {
  fetch(request) {
    const { pathname, search } = new URL(request.url);
    return new Response(null, {
      status: 301,
      headers: {
        Location: APEX + pathname + search,
        "Cache-Control": "public, max-age=86400",
        "Strict-Transport-Security": "max-age=31536000; includeSubDomains",
      },
    });
  },
};
