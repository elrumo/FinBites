#!/bin/sh
# Parse Dashboard listing every server's Parse (PARSE_PEERS order = primary, secondary,
# tertiary) as its own app. The dashboard's pages call Parse from the *browser*, so these
# must be addresses your browser can reach: PARSE_PUBLIC_PEERS (e.g. VPN/Tailscale
# addresses), falling back to PARSE_PEERS. Never put Parse on a public domain.
set -e
[ -n "$PARSE_DASHBOARD_PASSWORD" ] || { echo "[startbites] set PARSE_DASHBOARD_PASSWORD in .env before enabling the dashboard" >&2; exit 1; }
export PARSE_DASHBOARD_CONFIG="$(node -e '
  const e = process.env
  const list = s => String(s || "").split(",").map(x => x.trim()).filter(Boolean)
  const urls = list(e.PARSE_PUBLIC_PEERS).length ? list(e.PARSE_PUBLIC_PEERS) : list(e.PARSE_PEERS)
  const names = ["primary", "secondary", "tertiary"]
  const apps = (urls.length ? urls : [e.PARSE_PUBLIC_URL || "http://localhost:1337/parse"]).map((serverURL, i) => ({
    serverURL, appId: e.PARSE_ID, masterKey: e.PARSE_MASTER_KEY, appName: `${e.APP_NAME || "app"}${urls.length > 1 ? " (" + names[i] + ")" : ""}`
  }))
  process.stdout.write(JSON.stringify({ apps, trustProxy: 1, users: [{ user: e.PARSE_DASHBOARD_USER, pass: e.PARSE_DASHBOARD_PASSWORD }] }))')"
exec node Parse-Dashboard/index.js
