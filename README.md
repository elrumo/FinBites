# StartBites

A starting point for new projects: **Nuxt 4 + Nuxt UI** on **Bun**, with **Parse Server** accounts, MongoDB and Redis in one `docker-compose.yml` written for **Dokploy**. Everything else (HelpBites support, Plausible, Sentry/Bugsink, LiteLLM, Meilisearch, RustFS, a cache layer, several servers) is off until you switch it on, and the `startbites` CLI can switch it on at creation or any time later.

```bash
git clone <this repo> my-app && cd my-app      # or: bun cli/startbites.mjs create ../my-app
bun startbites init                            # the wizard: names, secrets, optional features
docker compose -f docker-compose.yml -f docker-compose.dev.yml up -d sb-mongo sb-parse sb-redis
bun install && bun run dev                     # http://localhost:3000
bun startbites deploy                          # GitHub repo + Dokploy app + env + domains + deploy
```

Duplicating the repo (GitHub "Use this template", a plain copy) works the same as the CLI: run `bun startbites init` in it. `bun startbites status` reads `.env` and tells you what is on, off or half-configured, whichever way the project was made.

## FinBites lite (one Docker image, your data stays in your browser)

```bash
docker run -d --name financebites -p 3000:3000 --restart unless-stopped -v financebites-data:/app/.data elrumo/financebites-lite
```

Open http://localhost:3000: the first visit asks for your AI (later, **Ajustes**). Pick OpenAI (or any OpenAI-compatible API: OpenRouter, Ollama, LM Studio…), Anthropic or LiteLLM, then its URL (empty = the official one, or a LiteLLM proxy on your Mac's port 4000), your API key and the models to offer ("Probar conexión" lists them). Or pick **ChatGPT** and «Continuar con ChatGPT» to use your ChatGPT plan instead of a key, or **IBM Bob** to use your Bob account. No account, no database, nothing else to run.

- **Upload**: drop PDFs (or a JSON backup) anywhere on the app, or use «Subir nóminas».
- **ChatGPT plan** ([Sign in with ChatGPT](https://developers.openai.com/siwc/token-sharing-open-source)): open the app on the machine running the container (`http://localhost:…` or `http://127.0.0.1:…`), since OpenAI sends you back to `http://127.0.0.1:<port>/auth/callback`. OpenAI asks to keep its tokens out of the browser, so this one sign-in is stored in the container, in `/app/.data` (owner-only file), on the `financebites-data` volume so it outlives the container. Usage and limits: [ChatGPT › Settings › Usage](https://chatgpt.com/settings/usage).
- **IBM Bob account**: Bob has no API to point the app at, so a small bridge runs next to Bob Shell on your machine and passes the app's requests to it, with your Bob sign-in. Ajustes › IBM Bob walks you through it:
  1. Install [Node.js](https://nodejs.org/en/download) 22.15 or later and [Bob Shell](https://bob.ibm.com/docs/shell/getting-started/install-and-setup): `npm install -g @ibm/bob`.
  2. Download the bridge from the app and start it in a terminal; leave the terminal open while you use the AI:
     ```bash
     curl -fsSO http://localhost:3000/bob-bridge.mjs && node bob-bridge.mjs
     ```
     Or download it from the link in Ajustes ([`/bob-bridge.mjs`](http://localhost:3000/bob-bridge.mjs) on your running app; the file is `public/bob-bridge.mjs` in this repo) and run `node bob-bridge.mjs` where you saved it.
  3. The first time, Bob opens your browser to sign in with IBM. Starting takes up to a couple of minutes (Bob's first session is slow). Ajustes finds the bridge on port 4001 by itself (from Docker at `http://host.docker.internal:4001`, without it at `http://127.0.0.1:4001`), fills in its URL and model, and shows how Bob is doing: waiting for the bridge, starting, signing in, ready or the error. Once it says «Bob listo», press «Guardar».

  How it works: the bridge answers the OpenAI chat API on port 4001 by driving `bob acp`, Bob's Agent Client Protocol server, which signs in with IBM SSO (`bob run` takes API keys only). Each request is a new Bob session in an empty temp folder (which it tells Bob to trust, `--trust`, for Bob Shells with folder trust on), in a mode without tools, deleted once answered so your payslips don't stay in Bob's history. It prints a timestamped log (connections, sign-in, each request with its time, errors, retries); Ajustes shows the same log under «Registro del puente», read from the bridge's `/status`. After an error, «Probar conexión» makes it try again. It listens on 127.0.0.1 only and turns away browsers. To listen elsewhere, set `HOST` with `KEY` (then type the key in Ajustes); `PORT` changes the port, `BOB_BIN` the `bob` command. Limits: it is slower than an API (each request starts a Bob session, which loads your MCP servers and skills: about 20 s for a short answer, 40 s for a one-page payslip), Bob can't call the Asistente's tools (prices, renta), it has no model choice, and it uses your Bob team's credits.

- **Demo**: «Ver demo» (on the empty Resumen, or in Ajustes) shows two years of a made-up employee's payslips, so you can look around before adding your AI or PDFs. They live under their own key; your own payslips stay as they are and come back with «Salir de la demo», which also deletes anything uploaded during the demo.
- **Where the data lives**: in the browser. Payslips in `localStorage`, their PDFs in IndexedDB (`localStorage` holds ~5 MB, too little for years of PDFs), the AI settings and what you tell the renta wizard or the assistant about your tax return (`fb:renta`, per year) and the assistant's memory (`fb:memories`) in `localStorage`. Another browser or profile starts empty; clearing site data deletes them, so keep a copy (Ajustes › Exportar copia, imported back with Subir nóminas › JSON).
- **What the server does**: it still runs the app's endpoints, `/api/lite/*`. For each request it reads the PDF's text, removes IBANs and DNI/NIE numbers, sends it to your AI (a scanned PDF with no text goes whole, unredacted, as a file) with the key the browser sent, and returns the result. It stores nothing but a ChatGPT sign-in; there is no login, Parse, Redis or MongoDB in this image.
- **Memory**: what you tell the Asistente that's worth keeping (your ESPP plan's discount, your goals, how you like answers) it saves as a memory, which every AI in the app reads afterwards: new chats, Tableros and the renta wizard. Resumen › Memoria lists them to correct, remove or add; the ESPP discount also values Tus acciones. The full app keeps them on your account.
- **Share prices and exchange rates**: Resumen › Tus acciones values your ESPP and RSU at today's price (the ticker you type there, in a cookie), and the Asistente looks up live and past prices and currency rates itself. Both come from Yahoo Finance's public API through this server: the symbols go there, your payslips don't.
- **Local models**: Ollama or LM Studio on the same Mac are at `http://host.docker.internal:11434/v1` (or `:1234/v1`) from inside the container.
- **Updates**: on every page load the app asks Docker Hub whether there is a newer image and, if so, shows the command that updates to it. It keeps everything: the new container publishes the same port (the browser keeps the data per address, so another port would open empty), and the ChatGPT sign-in stays on its volume, or is copied into `financebites-data` first if the container has it inside. «Exportar copia» in the same alert saves the payslips as JSON beforehand. Its «Actualizar ahora» button updates without a terminal: the app downloads the new version's code from Docker Hub into its volume and restarts on it in a few seconds (`scripts/start.mjs`, `server/utils/self-update.ts`). That moves only the app's code; the command also renews the image (Bun, the base system), and a release that needs that (`IMAGE_RUNTIME` in the Dockerfile) offers only the command.
- **Run it on your own machine only.** Whoever reaches it can make it call any URL with any key; don't put it on the internet.
- Build it yourself with `docker build --build-arg LITE=1 -t financebites-lite .`, or develop with `LITE=1 bun run dev`. Published images also get `--build-arg GIT_SHA=<short sha>`, the tag they carry on Docker Hub, which the update check compares with `latest`. `LITE=1` makes an SPA (`ssr: false`) and leaves out the account pages and the `auth`/`payslips` routes; the normal build leaves out `/ajustes`, `/api/lite/*` and `/auth/callback` (`nuxt.config.ts`).

## FinBites, the whole app with one command (accounts, database, your server)

```bash
docker compose -f oci://docker.io/elrumo/financebites-compose up -d
```

Open http://localhost:3000: until the first account exists every page leads to **/setup**, which asks for

- **your account**: name, email, password. It becomes the admin, the only account that can come back to these settings later (Cuenta › Servidor);
- **the AI** (optional): the base URL of any OpenAI-compatible API (OpenAI, OpenRouter, LiteLLM, Ollama, LM Studio…), its key and the model ("Probar conexión" lists them). Without it you can sign in and import JSON, but not read PDFs;
- **where PDFs go**: in MongoDB (default, nothing else needed), or an **S3 bucket** (AWS S3, Cloudflare R2, MinIO, RustFS…): bucket, region, endpoint (empty for AWS), access key and secret key. The app checks it by writing and deleting a small object. The bucket can stay private: the app serves the PDFs to their owner, so there is no public URL to give;
- **other accounts**: whether other people may sign up (off by default).

Good to know:

- It is a Compose application published on Docker Hub (needs Docker Compose 2.34 or newer, as in current Docker Desktop): MongoDB, Redis, Parse Server and the app image `elrumo/financebites`. The file is [`docker-compose.hub.yml`](docker-compose.hub.yml); `docker compose -f docker-compose.hub.yml up -d` from a checkout does the same.
- **Nothing to configure, no secrets in images.** The Parse master key is made on first start and kept in the `secrets` volume; the data lives in the `mongo-data` volume. The settings from /setup are stored in the database (Parse Config, master-key only) and win over env vars.
- **Switching storage later is safe**: each payslip remembers where its PDF went, so PDFs stored in MongoDB stay readable after you turn S3 on, and the other way round.
- **Finish /setup before you expose the port**: until an account exists, whoever opens the page first becomes the admin. It listens on port 3000; for another one, `docker compose -f oci://docker.io/elrumo/financebites-compose config > financebites.yml`, change `3000:3000` in it and `docker compose -f financebites.yml up -d`.
- Manage it as the project `financebites`: `docker compose -p financebites logs -f app`, `… down` (add `-v` to delete the data). Update with `docker compose -f oci://docker.io/elrumo/financebites-compose up -d --pull always` (your own `financebites.yml` if you changed the port); the admin sees an alert with that command when Docker Hub has a newer image, and an «Actualizar ahora» button that installs the new code in place (gone again if the container is recreated from the older image: then run the command). It keeps the data, which is in the project's volumes: never add `-v` to `down`, or `-y` to `up` (it would accept recreating a volume).
- Publishing a new version: build `elrumo/financebites` for `linux/amd64` and `linux/arm64` with `--build-arg GIT_SHA=<short sha>` (the update alert compares it with `latest`), push both, join them with `docker buildx imagetools create` as `latest` and the commit, then `docker compose -f docker-compose.hub.yml publish -y elrumo/financebites-compose:latest`. Bump `IMAGE_RUNTIME` in the Dockerfile when the runtime stage changes in a way older images can't run the new code on.

## What is in it

| | Default | Switch on with | Where |
|---|---|---|---|
| Nuxt 4, Nuxt UI 4, Bun | on | | `app/`, `server/` |
| **Auth** against Parse: signup, login, logout, `me`, change password; httpOnly session cookie | on | `AUTH_ALLOW_SIGNUP=false` closes sign-ups | `server/api/auth/`, `server/utils/{parse,session}.ts`, `app/composables/useAuth.ts` |
| **PWA** (manifest, service worker, installable) | on | replace `public/pwa-*.png` | `nuxt.config.ts` |
| **HelpBites**: chat widget, tickets, feature flags, identity tokens | off | `startbites add helpbites [--admin-key ak_…]` | `server/utils/helpbites.ts`, `server/api/helpbites/`, `app/plugins/helpbites.client.ts` |
| **Plausible** | off | `startbites add plausible` | `app/plugins/plausible.ts`, `useTrack()` |
| **Sentry / Bugsink** (browser + server) | off | `startbites add sentry` | `app/plugins/sentry.client.ts`, `server/plugins/sentry.ts` |
| **LiteLLM** connector + one SSE endpoint | off | `startbites add litellm` | `server/utils/litellm.ts`, `server/api/llm/chat.post.ts`, `useLlmStream()`, `/chat` |
| **Shared login**: one `APP_USER` / `APP_PASS` (HTTP Basic) in front of the whole app | off | `startbites add basicauth` | `server/middleware/basicAuth.ts` |
| **Cache layer**: memory or Redis, per call or per endpoint, tag invalidation | off | `startbites add cache` | `server/utils/cache.ts` |
| **Meilisearch** + keyword and **semantic** search | off | `startbites add meilisearch`, `add semantic` | `server/utils/{meili,searchIndexes,embeddings}.ts` ([docs/SEARCH.md](docs/SEARCH.md)) |
| **RustFS** (S3) for Parse files, or your own S3, else MongoDB GridFS | off | `startbites add storage` | `docker-compose.yml`, `parse/` |
| **Parse dashboard** | off | `startbites add dashboard` | `docker-compose.yml` |
| **Several servers**: primary / secondary / tertiary | off | `startbites add cluster` ([docs/CLUSTER.md](docs/CLUSTER.md)) | `cluster/`, `server/utils/endpoints.ts` |
| Ops scripts: search setup, reindex, push, cluster status, create user | | `bun run reindex` … | `scripts/` |

Anything marked off costs nothing: no service runs, no code path is hit. The app reads its configuration from env vars only (`.env.example` documents every one), which is also how the CLI detects what is present.

## Bank accounts

**Cuentas** and **Movimientos** gather every account in one place: manual ones, bank statements imported as CSV
(N26, DEGIRO and any bank's export, with a column mapping), Norma 43 (the AEB format Spanish banks export) or PDF
(read by the server's AI like payslips, with account and card numbers taken out first, and checked against the
statement's balances), and banks connected through [Enable Banking](https://enablebanking.com) (PSD2 account
information: read-only, never payments). Accounts in several currencies (PayPal) keep a balance per currency, and
movements in other currencies count in euros at their own day's rate.

Connecting banks is optional. To switch it on, create an application in Enable Banking's control panel:

1. **Production**, "Generate in the browser" for the key. Keep the `.pem` it downloads out of the repo (`*.pem` is
   git- and docker-ignored), e.g. in `~/.config/financebites/enablebanking/` with `chmod 600`.
2. Allowed redirect URL: `${APP_URL}/banking/callback` (`APP_URL` is the app's public address; `http://localhost:3000/banking/callback` for local).
3. Activate it "by linking accounts": restricted mode is free for personal use and reads only the accounts you link.
4. Paste the application id and the key in **/setup › Bancos** (for every account on this server), or in
   **Ajustes › Bancos** (just yours). The key is sealed with AES-256-GCM under a key derived from `PARSE_MASTER_KEY` and
   never sent back to a browser; changing the master key means entering it again.

Each connection is read every 6 hours (PSD2 allows 4 background reads a day) and whenever you press refresh. Consents
last up to 180 days; Cuentas asks to renew 7 days before. Disconnecting revokes the consent at the bank and keeps the
accounts as manual ones, or deletes them. `BANK_SYNC=off` stops the background reads.

**Análisis** reads all of it (`shared/utils/analysis.ts`, pure and tested; `server/utils/analysis.ts`):

- **Categories** for every movement nobody filed by hand, after each sync and import: your rules first (changing a
  movement's category in Movimientos offers to do the same for that payee, now and from then on), then money moving
  between your own accounts, then each payslip's deposit, then a list of payees well known in Spain. What's left can
  go to the server's AI (payee and concept only, IBANs and long numbers taken out). A category you chose never changes.
- **Each month**: money in, spending, what's left and what went to savings and investment accounts, by category and
  payee, set against your usual (the three months before), with a projection for the month in progress.
- **Recurring charges** (weekly to yearly), what they cost a month and a year, and price rises.
- **Payslips against deposits**: each payslip's net matched to the deposit that paid it (a month's extra pay may come
  in the same one), differences, the usual pay day, and deposits that look like pay with no payslip uploaded.

## Investments

**Inversiones** shows each portfolio (an account of type *Inversión*): what it holds and what that's worth, what it cost,
dividends, interest, fees and taxes, the value over time (a snapshot a day) and, only where every buy and sell is known
(the units they add up to are the units held), the money-weighted return. Prices come from the provider when it gives
them, otherwise from Yahoo Finance by ISIN; other currencies are converted at today's rate (Yahoo). A portfolio is linked to
the account its cash lives in (Trade Republic's cash account, N26's main account, both read through Enable Banking), so
Análisis counts a buy or a dividend once: from the cash account, as saving or income.

- **Trade Republic** (unofficial). TR has no public API, so this uses [pytr](https://github.com/pytr-org/pytr) in a
  small sidecar (`traderepublic/`, compose profile `traderepublic`, no published port; `bun startbites add
  traderepublic`). It answers five read-only calls (login, portfolio, securities events, logout): pytr's order, savings
  plan, price alarm and payout calls are not reachable. You log in with your phone and PIN and approve it in TR's app;
  the PIN is not stored, the session cookies are (one file per user in the sidecar's volume) and last about a day,
  after which Inversiones asks you to log in again. Only positions and securities events (trades, saveback, dividends,
  taxes) are read: TR's cash comes through the bank connection. TR may change its private API at any time, and pytr
  is pinned to a tested commit (`traderepublic/Dockerfile`).
- **N26** gives no CSV or API for its stocks and ETFs, only PDFs: a confirmation per order (*Invertir › Cartera ›
  Historial*; the copies in *Mensajes* are images and can't be read), a quarterly statement of the securities account
  (the only list of positions) and dividend notices. *Importar PDF del bróker* reads them with the server's AI through the
  bank statements' PDF reader: account, card, customer and statement numbers are taken out first, the documents are treated as data, and every
  ISIN, unit × price, fee and total is checked before the preview. The positions are the latest statement's plus every
  trade after it. Needs LiteLLM (`LITELLM_PAYSLIP_MODEL` picks the model).
- **Stock plans** (EquatePlus, Morgan Stanley StockPlan Connect, any broker's statement) go through the same import: the
  AI says whose the statement is, and reads shares by ISIN or ticker, their cost basis (an ESPP's discounted price, an
  RSU's value at vesting) and the RSUs still to vest, one position per vesting day. Unvested units are listed but left
  out of the value, the gain and the account's balance until their day comes; ESPP purchases and RSU releases aren't
  cash movements, sales and dividends are.
- **By hand**: *Añadir una posición a mano* takes an ISIN or ticker, the units, the average price and, for RSUs, the
  vesting day, for any broker with no connection or statement. A statement imported into the same portfolio replaces
  only what statements said.

The pure parts (`shared/utils/investments.ts`, `tradeRepublic.ts`, `brokerStatements.ts`) are tested on made-up data
in `tests/fixtures/investments/`.

## The native app (iPhone, iPad, Mac)

[`apple/`](apple/) holds the plan for a native SwiftUI app that does everything the web app does. It keeps the data either on the device, synced with iCloud, or on your own FinBites server, which it reaches through the native API in `server/api/native/` (bearer tokens; documented in [`apple/docs/SERVER_API.md`](apple/docs/SERVER_API.md)). AI runs on Apple Intelligence, the server's LiteLLM or your own endpoint. Start with [`apple/AGENTS.md`](apple/AGENTS.md). The Swift code is checked against the TypeScript through generated fixtures: after changing `shared/utils` or a prompt, run `bun apple/fixtures/generate.ts` (a test fails until you do).

## AI agents (MCP)

A FinBites server is also an MCP server at `/mcp`: an agent like Claude Code or Claude reads your accounts, movements,
analysis, recurring payments, investments, payslips and renta with six read-only tools, written to cost few tokens
(`server/utils/mcp.ts`). It signs in with OAuth: the agent opens your browser, you allow it on `/oauth/authorize`, and
it gets a session of its own (30 days; `server/utils/oauth.ts`).

```bash
claude mcp add --transport http --scope user finbites https://finance.example.com/mcp
```

Then `/mcp` in Claude Code → finbites → Authenticate. In claude.ai, add the same URL as a custom connector. To sign in
with your email and password instead, `node mcp/finbites.mjs login` keeps a token, and
`claude mcp add --scope user finbites -- node /path/to/mcp/finbites.mjs` runs it as a stdio server that relays to `/mcp`.

## The CLI

`bun startbites <command>`, or `bun run cli:install` once to get `startbites` / `sb` in every terminal (`cli:uninstall` removes it). An unfinished or failed run keeps your answers (`~/.startbites/progress.json`, mode 0600; keys included, shown as "saved") and offers them as defaults next time. No dependencies; `--yes` skips every prompt and `--set KEY=VALUE` answers one, so it scripts.

| | |
|---|---|
| `create [dir]` | New project from this template (rendered from a checkout, else cloned from `--template` / `$STARTBITES_TEMPLATE`), wizard, git init. Asks **full / app / lite**, or pass `--app-only` / `--lite` (see below) |
| `init` | The wizard, in a checkout that already exists |
| `status [--json]` | Core and optional features: on / partial (and what is missing) / off; deployments |
| `add [feature]` / `remove [feature]` | Turn a feature on (it asks only what that feature needs) or off; offers to push to Dokploy if deployed |
| `prune [--dry-run]` | In an existing project: remove the files, code blocks and dependencies of every feature that is off (files you edited are never touched). `add <feature>` brings one back |
| `deploy [--role …]` | See below |
| `deploy sync` / `deploy status` | Push the current settings and redeploy / ask Dokploy how each deployment is |
| `cluster [setup\|status]` | Multi-server setup / check the peers from here |

`add helpbites --admin-key ak_…` creates the HelpBites project (or finds the one with this app's name), allows your origins, and writes the project key and secret into `.env`. The admin key is used for that call only and is never written down.

## Lite and app-only projects

`startbites create --lite` makes **Nuxt + Nuxt UI + PWA and nothing else** (the shared login is its only optional add-on). `startbites create --app-only` makes the app plus a `Dockerfile` and only the features you pick: cache, Meilisearch, semantic search, LiteLLM, accounts (an existing Parse Server), HelpBites, Plausible, Sentry, shared login. Both leave out the compose file, `parse/`, `cluster/`, `cli/`, tests, and every route, util, page, script, env var and dependency of a feature you did not pick. A feature that needs another brings it in (HelpBites and Meilisearch need accounts) and says so.

Services are the ones you already run, configured through env vars. Ship the image with `docker build -t app . && docker run --env-file .env -p 3000:3000 app`, or let `startbites deploy` do it: for these projects it creates a Dokploy **Application** built from the `Dockerfile` (no compose, no cluster), with the env and the domain.

`startbites add <feature>` / `remove <feature>` in such a project adds or removes that feature's code too, rendering it again from the template; anything you edited is left alone and listed. How it works: every feature owns files (`cli/profile.mjs`) and the shared files carry `// @feature … // @end` blocks or `// @feature` line tags (`#` and `<!-- -->` too; `@!feature` = when off, `@a|b` = either). Adding a file to the template means giving it to a feature there (a test fails otherwise).

## Deploying to Dokploy

`bun startbites deploy` needs a Dokploy URL and an admin API key (Dokploy → Settings → Profile → API/CLI), a domain, and a GitHub repo. It will:

1. create a private GitHub repo with `gh` and push if there is no `origin` (or push your changes),
2. create the Dokploy project and a Docker Compose app that builds from that repo (using Dokploy's GitHub app when connected, else the public clone URL),
3. push your env: `.env` minus `DOKPLOY_*` and the localhost-only values, with `APP_URL` and the files URL set from your domains,
4. attach the domains (`app` → 3000, plus `sb-rustfs` or `sb-gateway` for files and `sb-parse-dashboard` if enabled), with Let's Encrypt,
5. deploy and follow the status.

The Dokploy URL and API key are saved after the first deploy in `~/.startbites/config.env` (mode 0600, also read for `BUNNY_API_KEY`), so other projects do not ask again; a project's `.env`, `--dokploy-url`/`--api-key` or the environment override it.

With a Bunny key, the domains' A records are pointed at your server. The IP is `--server-ip`, else the one saved for that Dokploy instance in `~/.startbites/config.env`, else what Dokploy reports for itself; a guess is confirmed once and then saved. (The Dokploy URL's DNS answer is only a last resort: behind a proxy or CDN it gives the wrong IP.)

Every container is named `${PROJECT_NAME}-<service>`, and the Parse app id and MongoDB name come from the app name too (`init` or the first `deploy` sets them), so two projects deployed on one machine do not collide.

Re-running it updates the same app (ids are kept in `startbites.json`, which is safe to commit; secrets live only in `.env`). `deploy sync` is the quick path after changing settings.

Never put a domain on `sb-parse`: it accepts the master key from whatever reaches it.

## Project layout

```
app/                 Nuxt pages, layout, composables (useAuth, useLlmStream, useHelpBites, useTrack), plugins
server/api/          auth/, helpbites/, llm/, search/, admin/search/, embeddings, health, features, examples/
server/utils/        connectors: parse, session, redis, cache, meili, litellm, helpbites, embeddings,
                     searchIndexes, endpoints (failover), cluster, sse, rateLimit
scripts/             ops scripts (bundled into the image as scripts/*.js)
cluster/             MongoDB replica-set, gateway, RustFS sync, dashboard entrypoints
parse/               Parse Server image with the S3 adapter
cli/                 the startbites CLI
docker-compose.yml   the stack; docker-compose.dev.yml publishes ports for local development
tests/               bun test
apple/               the native iOS/macOS app: guide, fixtures, API contract (apple/AGENTS.md)
```

Add your own thing the way the examples do: a connector in `server/utils/`, an endpoint in `server/api/` that starts with `await requireUser(event)` and `await rateLimit(...)`. `server/api/llm/chat.post.ts` is the template for AI endpoints, `server/api/examples/cached.get.ts` for cached ones, `utils/searchIndexes.ts` for searchable collections.

## Ops scripts

Run locally with `bun run <name>` (they read `.env`), or in a deployment with `docker compose exec app bun scripts/<name>.js`.

| | |
|---|---|
| `bun run search:setup [index…] [--recreate] [--endpoint N]` | Create indexes (and the vector layout) on every Meilisearch instance |
| `bun run reindex [index…] [--endpoint N] [--recreate] [--no-embed]` | Rebuild indexes from Parse; repair one replica with `--endpoint N` |
| `bun run search:push --from https://app --token …` | Embed on this machine, push to a deployment |
| `bun run cluster:status` | Which peers of each component answer from here |
| `bun run create-user you@example.com 'password' 'Name'` | Make an account (closed sign-ups, first admin) |

## Security notes

- The browser never sees a Parse session token: it lives in an httpOnly cookie. Parse itself is never public; the app is its only client.
- The native app's API (`/api/native/v1/*`) takes the session token only as an `Authorization: Bearer` header, never the cookie, so a page can't use it with the browser's session. The app keeps the token in the Keychain; changing the password signs out the other devices.
- Sign-up, login (per IP and per account), password change, tickets, LLM and search are rate limited (Redis when present, else per process).
- Machine endpoints (`/api/embeddings`, `/api/admin/search/*`) answer 404 until their token env var is set, and compare tokens in constant time.
- `/api/llm/chat` needs a signed-in user unless `LLM_PUBLIC=true`; browsers cannot choose the model beyond `LITELLM_ALLOWED_MODELS` or inject `system` messages.
- Bank connections are read-only (Enable Banking's account information API; there is no payment code). The Trade Republic sidecar only exposes reads, is reachable only on the compose network with `TR_SIDECAR_SECRET`, and never keeps a PIN. Every query on accounts, movements and connections filters by owner; the bank session id and Enable Banking keys are stored sealed, and IBANs are kept as their last four digits.
- Not included: email verification and password reset (both need a Parse mail adapter and a public Parse URL, which this setup avoids on purpose).

## Tests

`bun test` covers the CLI (against mock Dokploy and HelpBites servers), role and peer handling, failover, and the Meilisearch/embedding connectors.

## Licence

[MIT](LICENSE): the web app, the server, the CLI and the Apple app in `apple/`.
