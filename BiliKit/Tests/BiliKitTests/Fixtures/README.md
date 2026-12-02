# Test fixtures — synthetic only

Everything in this folder is **synthetic** (hand-built to match the documented response shape) or
**scrubbed**. It must never contain:

- real account data: `mid`, `uname`, `face` URLs, VIP due dates, cookies, `refresh_token`;
- real signed CDN URLs: use placeholder hosts/paths and query values like `e=REDACTED`,
  `deadline=0`, `upsig=REDACTED`, no `oi` / `trid` / `mid` params.

`playurl_dash.json` – synthetic `x/player/wbi/playurl` (`fnval=4048`) DASH response.
If you replace it with a captured response, scrub it per the rules above first.
