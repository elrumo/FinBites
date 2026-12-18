# Native API (server mode)

The contract between the Swift app and a FinBites server, for **"Mi servidor"** mode. It is served by this repo's
Nuxt server under `/api/native/*` (`server/api/native/`, helpers in `server/utils/native.ts`) and works against the
same Parse data the web app uses, so someone who already uses the web app sees all their data in the native app.

- Executable spec: `apple/contract/smoke.ts` runs every flow below against a built server (see its header).
- Local server without Docker: `apple/contract/fake-parse.ts` is an in-memory stand-in for Parse (dev only).
- A change to a route needs this file changed in the same commit. Anything that would break an installed app
  needs a new version (`/api/native/v2`) instead. `NATIVE_API_VERSIONS` in `server/utils/native.ts` lists the
  versions the server serves.

## Conventions

| | |
|---|---|
| Base URL | What the user typed in onboarding, normalised: `https://` added if missing, trailing `/` removed. Only `https` is allowed, except `http://localhost`, `http://127.0.0.1` and `*.local` in debug builds (ATS). |
| Auth | `Authorization: Bearer <token>` on every `/api/native/v1/*` call except login and signup. The token is a Parse session token (`r:…`). Keep it in the Keychain (`kSecClassGenericPassword`, service `financeBites.server`, account = base URL, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`). The browser cookie is never accepted on these routes. |
| Bodies | JSON (`Content-Type: application/json`) unless stated. Upload routes use `multipart/form-data`. |
| Dates | ISO 8601 strings with milliseconds, UTC (`2026-03-01T10:00:00.000Z`). Decode them with `.iso8601` and fractional seconds. |
| Money | JSON numbers in euros, already rounded to cents. Decode as `Double` and keep cents arithmetic in the domain layer (see PARITY.md). |
| Language | Error messages (`statusMessage`) are user-facing Spanish, apart from a few auth ones still in English (see Errors). Show them through `ServerMessages.localized`, which `APIClient` already does for its errors. |
| Rate limits | 429 with `data.retryAfter` in seconds. Login: 10 per 5 min per IP and 20 per 15 min per email. AI routes: `LLM_RATE_LIMIT_PER_MINUTE` (20) per user. Uploads: 500 per hour per user. Market: 60 per minute per user. |

### Errors

Every failure has an HTTP status and a JSON body like this:

```json
{ "error": true, "statusCode": 409, "statusMessage": "Se cambió en otro dispositivo mientras lo editabas", "message": "…", "data": { "current": { } } }
```

| Status | Meaning in the app |
|---|---|
| 400 | Bad input. Show `statusMessage`. |
| 401 | Token missing, expired or revoked (password changed on another device, account deleted). Clear the Keychain token and show the sign-in sheet. Keep the local cache so data is still visible read-only. |
| 403 | Sign-ups closed or invite-only. |
| 404 | Not found, or not the user's. Treat it as deleted and drop the local copy. |
| 409 | Conflict. On an edit, `data.current` holds the server's copy: see Conflicts. On an upload, the PDF is already stored. |
| 413 | PDF over 10 MB. |
| 422 | The payslip's period can't be read, or a PDF doesn't belong to that payslip. |
| 429 | Rate limited. Retry after `data.retryAfter` seconds. |
| 502 / 503 | The server, its AI or Parse is unavailable. 503 on an AI route means "this server has no AI": offer Apple Intelligence or the user's own AI. |

Every message is a key of the String Catalog, translated like the app's own text: `ServerMessages.localized`
(FinanceServer) looks it up, the English ones through their Spanish ("Invalid email or password" → "El email o la
contraseña no son correctos"), and those built with values through a pattern (`%@ ya tiene PDF`). It's the same list as
the web's `app/utils/serverErrors.ts`, and `tests/server-errors.test.ts` fails on a server message either app can't
translate (docs/I18N.md).

### Server-sent events

AI routes and uploads can stream. Send `Accept: text/event-stream`; the response is then `text/event-stream` with
blocks like `event: <type>\ndata: <json>\n\n`. Lines starting with `:` are heartbeats (sent every 8 s): ignore them.
Read the stream with `URLSession.bytes(for:)` and split on blank lines. `apple/contract/smoke.ts` and
`app/composables/useLlmStream.ts` (`sseEvents`) are reference parsers. A stream can still end in an `error` event
after a 200 status.

## Discovery

### `GET /api/native/info` (public, no auth)

The first call in onboarding, after the user types an address.

```json
{
  "app": "financeBites",
  "mode": "full",
  "api": [1],
  "minimumBuild": 1,
  "version": "a1b2c3d",
  "setupNeeded": false,
  "signup": "open",
  "ai": { "server": true },
  "serverTime": "2026-12-15T10:00:00.000Z"
}
```

- `app !== "financeBites"` or a non-JSON answer: "Esto no parece un servidor de FinBites".
- `mode: "lite"` (`api: []`): a lite image keeps its data in the browser and has no accounts, so the app can't use it.
  Say so, and offer on-device mode.
- `api` doesn't include `1`: the server is too old or too new for this app. Tell the user which one to update.
- `minimumBuild` greater than the app's `CFBundleVersion`: ask the user to update the app.
- `setupNeeded`: no account exists yet. The first one (the admin) is made in the browser: open `<base>/setup` in
  `SFSafariViewController` / the default browser, then try again.
- `signup`: `open` shows "Crear cuenta", `invite` shows it with "Solo con invitación", `closed` hides it.
- `ai.server`: whether "La IA de tu servidor" can be offered (see AI.md).
- `serverTime`: warn if the device clock is more than 5 minutes off; sync still works either way.

## Account

| Method and path | Body | Answer |
|---|---|---|
| `POST /api/native/v1/auth/login` | `{ email, password }` | `{ user, token }` |
| `POST /api/native/v1/auth/signup` | `{ email, password, name? }` | `{ user, token }` |
| `POST /api/native/v1/auth/logout` | none | `{ ok: true }`. Always succeeds, so call it, then drop the token. |
| `POST /api/native/v1/auth/password` | `{ current, next }` | `{ token }`. Replace the stored token. Other devices are signed out. |
| `GET /api/native/v1/me` | none | `{ user }`. Call at launch to check the token. |
| `DELETE /api/native/v1/account` | `{ password }` | `{ ok: true }`. Deletes everything: see below. |

`user` is `{ objectId, email, username, name }`. The email is the username and is lowercased.

**Account deletion** (App Store guideline 5.1.1(v)) removes every payslip and its PDF, every conversation,
dashboard and renta profile, every session and the user (with its cards and memories). The admin made in `/setup` can't be deleted from the app
(409 with an explanation). Put it in Ajustes › Cuenta › "Eliminar cuenta", ask for the password again, and confirm
with a destructive alert that says what is deleted. After a 200, wipe the local cache and Keychain entries and go back
to onboarding.

## Sync

### `GET /api/native/v1/sync?since=<serverTime>`

Without `since`, it returns everything. With `since` set to the `serverTime` of the last sync, it returns what
changed since then.

```json
{
  "serverTime": "2026-12-15T10:00:00.000Z",
  "full": false,
  "user": { "objectId": "…", "email": "…", "username": "…", "name": "…" },
  "payslips":   { "changed": [ "<Payslip>" ], "ids": [ "…" ] },
  "dashboards": { "changed": [ "<Dashboard>" ], "ids": [ "…" ] },
  "chats": [ { "id": "…", "title": "…", "updatedAt": "…" } ],
  "renta": [ "<TaxProfile>" ],
  "cards": null,
  "memories": [ "<Memory>" ],
  "accounts": [ "<Account>" ],
  "holdings": [ "<Holding>" ],
  "transactions": { "changed": [ "<Txn>" ], "window": "2026-09-16", "ids": [ "…" ] },
  "snapshots": [ { "id": "…", "account": "…", "date": "2026-12-01", "balance": 120000, "balances": [ "<Money>" ], "holdingsValue": 0 } ]
}
```

How to apply it, in one SwiftData transaction:

1. `payslips.changed` and `dashboards.changed`: upsert by `id` (server copy wins unless the local copy has a pending
   outbox edit; see Conflicts).
2. `payslips.ids` and `dashboards.ids` hold every id the server has now. Delete local server-mode objects whose id is
   not listed (they were deleted elsewhere). Don't delete objects still waiting in the outbox to be created.
3. `chats`: the whole list, without messages. Upsert titles. For each chat whose `updatedAt` is newer than the local
   one, fetch `GET chats/:id` (lazily when opened, or in the background on Wi-Fi). Delete local chats not listed.
4. `renta`: every profile, whole. Replace by `year`.
5. `cards`: the whole list, or `null` for the defaults (`DEFAULT_CARDS`, see PARITY.md).
6. `memories`: the whole list. Replace it.
7. `accounts`: the whole list. Replace it; drop local movements of an account no longer listed. `holdings` (the whole
   list) and `snapshots` aren't kept by the app yet: Inversiones asks `/api/investments`.
8. `transactions.changed`: upsert by `id`. A movement can be deleted (a bank re-reads a period, an account goes), so
   `ids` lists every movement booked on or after `window` (90 days before `since`): delete local movements from
   `window` on that aren't listed. A full sync has no `window` or `ids`: replace everything.
9. `snapshots`: the balances changed since `since`, oldest first.
10. Store `serverTime` as the next `since`.

`changed` can repeat objects the app already has, because the server overlaps the window by 2 minutes for clock skew.
Upserts are idempotent, so that's harmless. Sync on launch, on `scenePhase == .active`, after every write the app
makes, and on pull-to-refresh. There is no push: use a 15-minute `BGAppRefreshTask` on iOS if wanted.

## Money: accounts, movements, imports, analysis, investments

The app calls the web's own routes for these with its bearer token (`requireUser` takes `Authorization: Bearer r:…`
like the cookie), so their shapes are the web's: `shared/utils/money.ts`, `analysis.ts`, `investments.ts`. Amounts are
integer minor units with a currency; `+` is money in, `−` is money out, and liabilities are negative.

| Method and path | Body | Answer |
|---|---|---|
| `GET /api/accounts` | | `{ accounts, rates, netWorth, connections, banking }` |
| `POST /api/accounts` | `cleanAccount` fields | `Account` (manual) |
| `PUT /api/accounts/:id` | `cleanAccount` fields (partial); a bank's account takes only `customName`, `type` and the flags | `Account` |
| `DELETE /api/accounts/:id` | | 200; 409 for a connected account |
| `GET /api/transactions?page&account&from&to&q&status&kind&category` (a main or secondary category) | | `{ items, total, sums, eur, moved }`: `sums` and `eur` leave out money moved between the user's own accounts (filed `transferencias`, or a transfer), which `moved` (`{ in, out, count }`, euros) adds up apart |
| `GET /api/transactions/:id` | | `{ txn, pair, payee, txns, keys, profile }`: the movement, the other side when it's money moving between the user's accounts (or `null`), its payee's `PayeeHistory` and their movements, newest first (≤ 200), as `GET /api/payees/:key` |
| `GET /api/payees/:key` | | `{ payee, txns, keys, profile }` for a `payeeKey` (URL-encoded), with every payee of the same company (`companyKeys`: a one-word key and every key starting with it), contact or website (`keys`) and its profile (or `null`); 404 when no movement has it |
| `GET /api/categories` · `PUT /api/categories` | `[{ id?, label, icon?, color? }]`, the whole list | `[UserCategory]` as stored: the user's own categories, `{ id, label, icon, color? }`. A new one's id comes from its name (`categoryId`); send the id back to keep it through a rename, so its movements stay filed under it. `color` one of `CATEGORY_COLORS`. No id or name of `TXN_CATEGORIES` or of another one; ≤ 50. One left out is deleted: its movements keep its id until they're filed again |
| `PUT /api/transactions` | `{ ids, category?, subcategories? \| addSubcategories? \| removeSubcategories?, note?, tags?, kind?, similar?, suggest? }` | `{ updated, similar?, suggestions? }`; the edit is the user's (`categorySource: "user"`). `subcategories`: the secondary categories (ids like `category`'s; its money counts in `category` only), set, or one more or fewer on each movement. `suggest`: `suggestions`, the same payees' other movements (`payeeKeys`) not filed this way yet (≤ 200, newest first); when there are none, the category becomes the rule for their movements to come |
| `POST /api/imports/preview` | multipart: `file`, `account` (id or `new` + `name`, `type`, `currency`), `mapping?`, `pick?`, `replace?` (import ids being edited: their movements don't count in `duplicates`) | `{ format, header, mapping, accounts, statement, count, from, to, problems, duplicates, rows }` |
| `POST /api/imports/commit` | the same | `{ inserted, updated, removed, skipped, account, importId }` |
| `POST /api/imports/undo` | `{ account, ids }`: `importId`s | `{ removed }`: their movements deleted, and the account if one of them made it and it's left empty; 404 for someone else's account |
| `GET /api/analysis?period=YYYY-MM\|YYYY\|12m\|all` | | the web's `analyse` output, plus `categories` (the user's own). `summary.moved` and `summary.moves` are «Entre tus cuentas»: money that went to another of the user's accounts, to them by name, or to a card that's in the app; never income or spending. `all` has no usual (`base: null`) and every month |
| `GET /api/recurring` | | `{ items, monthly, upcoming, months, years, past, rules }`: the recurring payments, found (`source: 'auto'`) and marked by the user (`'user'`), most a month first; `monthly` their sum (euro cents); `upcoming` each due one in the next 90 days `{ date, key, payee, amount }`; `months` the last 24 and `years` every one `{ total, count }`; `past` the last year's charges; each item's `charges` every charge so far `{ date, amount }`, oldest first (its price over time), and `account` the one it comes out of (its last charge's, or the one said for one added by hand); `rules` the user's say by payee key (`every`, `null`: not recurring, or `{ every, amounts?, keys?, from? }`: only payments within 3 % of `amounts`, the payee keys in `keys` counted as this one, from the day `from`); `reminders` their reminders `{ app, email, all, keys, days, lang, canEmail }` (shared/utils/reminders.ts; `canEmail`: the server has Mailgun) |
| `PUT /api/recurring/reminders` | `{ app?, email?, all?, days?, keys? }` or `{ key, on }` | Reminders of the recurring payments to come, kept on the user: `app` a notification on each device with the app (scheduled by the app from `upcoming`), `email` an email from the server once a day (in the language of this request), `days` before (0–30, default 2), for every one (`all`, those to come too) or only `keys` (payee keys or `sub:<id>`). `{ key, on }` turns one on or off; off while `all` leaves every other one picked. Anything out of range is clamped. → `GET /api/recurring`'s answer |
| `PUT /api/recurring` | `{ key, every, amounts?, keys?, from? }` | `every`: `week`, `month`, `quarter` or `year` (recurring), `null` (it isn't) or `auto` (as the app finds it); `key` a payee's `merchantKey`. With `every`, what counts as it: `amounts` (euro cents, up to 20), `keys` (other payees' keys, which stop being recurring payments of their own) and `from` (`YYYY-MM-DD`); only those sent change, and `[]` or `null` takes one away. → `GET /api/recurring`'s answer. 400 for anything else |
| `GET /api/payslips/:id/deposit` | | The deposit that paid a payslip: `{ match: PayMatch \| null, manual, candidates: [{ id, date, amount, account, payee }] }`. `match` as in Análisis's `pay.matches` (null before the bank's data); `manual` when the user picked it; `candidates` the money in from its month to the end of the next, nearest its net first (≤ 40). 404 for another's payslip |
| `PUT /api/payslips/:id/deposit` | `{ txn: id \| null }` | Picks the deposit by hand (kept on the user as `payDeposits`, payslip id → movement id), or `null` to leave it to the matching again. A picked one wins over the one found and is filed as income like it; a movement since deleted is ignored. → as GET. 400 when the movement isn't theirs |
| `PUT /api/recurring/own` | `{ id?, name, amount, every, start, category?, domain?, account? }` or `{ id, remove: true }` | A recurring payment the user adds by hand, like a subscription (shared/utils/analysis.ts `Subscription`): `amount` euro cents, `start` its first charge (`YYYY-MM-DD`), `domain` its website for the logo, `account` the account it comes out of (kept when a change doesn't send it, `""` for none); new without `id`, changed with it. It shows in `GET /api/recurring` (and in Análisis's recurring) as `source: 'manual'`, key `sub:<id>`, with its charges since `start` in `past`, `months` and `years`. → `GET /api/recurring`'s answer. 400 when something's missing, or past 100 |
| `GET /api/profiles` | | `{ profiles, pending, ai, logoKey, search }`: who each payee is, by payee key (`{ key, name, kind: business\|person, domain?, logo?, photo?, contact?, source: ai\|user, categories?, applyAll? }`, shared/utils/profiles.ts); `pending` how many payees have none; `ai` the server can name them; `logoKey` logo.dev's publishable key (`LOGODEV_PUBLIC_KEY`, made for browsers; empty without one), for a logo's preview; `search` it can search logo.dev by name (`LOGODEV_PRIVATE_KEY`) |
| `PUT /api/profiles` | `{ key, name?, kind?, domain?, photo?, contact?, categories?, applyAll? }` or `{ key, reset: true }`, or a list of them (≤ 300) | Made if there's none, `source: 'user'` from then on; `null` takes a field away (a contact without a new photo takes its photo too); `photo` a JPEG or PNG data URL (≤ 60 000 chars); `reset` goes back to what the bank writes. `categories`: the payee's own (category ids, the first its main one; `null` or `[]` none). `applyAll`: its movements from every account, past and to come (each categorise run), get them: one without a category gets the first as main and the rest as secondary, one with a category keeps it and gets them as secondary (`merchantCategories`); changing the main one moves the movements it filed. → `GET /api/profiles`'s answer, plus `filed` (how many movements changed) when that ran. 400 without `key` |
| `POST /api/profiles/name` | `{ model? }` | The server's AI names the payees with no profile (the 120 with most movements): clean name, business or person, a well-known brand's website. → `{ named, …GET /api/profiles }`. 400 without server AI; 20 an hour |
| `GET /api/profiles/search?q=&key=` | | `[{ name, domain, logo?, pick? }]`, up to 8 businesses from logo.dev's search. With `key` (a payee's) the server's AI marks the one that payee is when it's fairly sure: `pick: true`, first (none without server AI or when it fails). 501 without `LOGODEV_PRIVATE_KEY` |
| `GET /api/analysis/items?period&bucket&category&key` | | `{ period, total, count, items }`: what one figure is made of. `bucket`: `income`, `spending`, `saving`, `fixed` or `moved`; `category`: an id, `-` for none; `key`: a payee's. Items are `Txn` plus `bucket` and `eur`, newest first (≤ 2000) |
| `GET /api/investments` | | `{ portfolios, totals, allocation, history, missing, connections, cashAccounts, can }` |
| `POST /api/investments/holdings` | `{ account: id \| 'new', name?, security, quantity, avgCost?, vests? }` | `{ account }` |
| `GET /api/investments/holdings/:id` | | A security's page (Inversiones › a row): `{ holding, portfolio, txns, stats }`: the `PortfolioHolding` plus `unvested` and `eur` (its value in euro cents at today's rate, or `null`), its portfolio `{ id, name, provider }`, every movement of its ISIN in that portfolio, newest first, and `positionStats` (`bought`, `sold`, `income`, `fees`, `taxes`, `first`, `other`, `mwr`: `{ annual, period, since, days }` or `null`). Its price history the app asks Yahoo for itself (`MarketClient`); 404 for another's |
| `PUT /api/investments/holdings/:id` | `{ quantity, avgCost?, vests? }` (only a hand-typed one) | `{ ok }` |
| `DELETE /api/investments/holdings/:id` | | `{ ok }` |
| `GET /api/banking/institutions?country=ES` · `POST /api/banking/connect` · `POST /api/banking/connections/:id/reauth` | | `{ url }` to open in the browser |

`Account` (here and in sync) has two fields the server sets: `typeByUser` (the user retyped a bank's account: a new
`type` of `card` or `loan` also makes its balance negative, and later bank syncs keep it so) and, on a card or loan,
`repay: { from, last }`: the account that paid it last and that day, learnt when the server files movements
(`categoriseAll` pairs the bank's charge with the card's payment). FinanceCore's `nextCharge` turns it into the next
charge.

Everything is read-only at the banks: no payments, trades or transfers. Bank sessions, keys and Trade Republic
sessions stay on the server. Descriptions come from banks and files: show them as text, never as markup or prompts.
On the device (no server), FinanceCore's `parseStatement` (CSV, Norma 43) and `mergeTransactions` do the import, and
PDFs, banks and Trade Republic need a server.

## Payslips

`Payslip` (JSON) is exactly the web's shape plus `updatedAt`:

```json
{
  "id": "Xyz123", "year": 2026, "month": 3, "kind": "Ordinaria",
  "items": [["Salario Base", 2392, 0, "fixed"], ["Retención I.R.P.F.", 0, 754.32, "tax"]],
  "employer": [["Contingencias comunes", 564.51]],
  "gross": 3848, "ded": 994.83, "net": 2853.17, "rate": 19.6,
  "ssbase": 3848, "ssacc": 721.53, "taxbaseacc": 11544, "taxacc": 2262.96, "pensionMonthly": 0,
  "status": "ok", "note": "", "fileName": "nomina-marzo.pdf", "hasPdf": true,
  "createdAt": "…", "updatedAt": "…"
}
```

`items` rows are heterogeneous arrays `[concept, earning, deduction, tag?]`. Decode them with an unkeyed container.
`tag` is optional; when it's missing, `tagOf` guesses it from the name (PARITY.md). `status` is computed by the
server's arithmetic check: never send it.

| Method and path | Body | Answer |
|---|---|---|
| `GET /api/native/v1/payslips` | | `[Payslip]`, oldest first |
| `GET /api/native/v1/payslips/:id` | | `Payslip` |
| `POST /api/native/v1/payslips` | multipart: `file` (PDF ≤ 10 MB), then **either** `readings` (JSON array) **or** `model` | `[Payslip]` stored or updated |
| `PUT /api/native/v1/payslips/:id` | the payslip's fields + `baseUpdatedAt` | `Payslip` |
| `DELETE /api/native/v1/payslips/:id` | | `{ ok: true }` |
| `GET /api/native/v1/payslips/:id/pdf` | | `application/pdf`, with `ETag: "<sha256>"` |
| `PUT /api/native/v1/payslips/:id/pdf` | multipart like the upload | `Payslip` |
| `POST /api/native/v1/payslips/:id/reparse` | `{ model? }` | `Payslip` (server AI only) |
| `POST /api/native/v1/payslips/import` | `[payslip data]` or `{ years: { "2025": [...] } }` | `{ imported, skipped }` |

**Upload, two ways.** The user's AI choice decides which:

- *Read on the device* (Apple Intelligence or the user's own AI): the app extracts the readings (AI.md, "Reading a
  payslip") and sends them as `readings`, a JSON array of objects shaped like a payslip without `id`, `status` or
  `note` (1 to 50). The server cleans each one the same way it cleans its own AI's output, matches it to a stored
  payslip of the same period (`sameSlip`), stores the PDF once, and computes `status`.
- *Read on the server*: send no `readings` and the server's AI reads the PDF; `model` is optional. 503 when the
  server has no AI.

Either way, with `Accept: text/event-stream` the answer streams `step` events (`Progress`, which patches the
previous value: `{ stage: "text" | "ai" | "save", pages?, split?, parts?, read?, retry? }`), then one `result` event
carrying the `[Payslip]`, or an `error` event `{ message, statusCode, data }`. A 502 `error` from the reader carries
`data.problems` (strings) and `data.answer` (the start of the model's reply) for a "Ver detalles" disclosure. Without
that header the route answers plain JSON once it's done, which can take minutes for a long PDF. Hanging up the stream
before its `save` step (the app's «Cancelar») stops it there: nothing read from that PDF is stored. Every route that
streams `step`s works this way (`withProgress`).

409 means "Este PDF ya está subido" (same SHA-256 for this user), or every payslip in it already has a PDF. To
replace one payslip's PDF, use `PUT :id/pdf`; the PDF must contain that payslip's period, or you get 422.

**Edit.** `PUT :id` takes the full set of editable fields (`year, month, kind, items, employer, gross, ded, net,
rate, ssbase, ssacc, taxbaseacc, taxacc, pensionMonthly`) plus `baseUpdatedAt`, the `updatedAt` the edit was made
on. It's used by the payslip editor and by "Volver a leer" done on the device (download the PDF, read it, PUT it).

**Reparse on the server** streams like the upload when asked to.

**Payslip concepts, explained.** `POST /api/native/v1/payslips/concepts` with `{ ai?: true, model? }` →
`{ descriptions, missing }`: a sentence for each concept of the account's payslips, by `"+Salario Base"` (earning) or
`"-Retención I.R.P.F."` (deduction), in the request's language. Without `ai` only those kept on the server; with it
the server's AI writes the missing ones (up to 80 a call) and keeps them (503 without server AI). With Apple
Intelligence or the user's own AI, the app asks its AI with `CONCEPTS_PROMPT` (prompts.json) and keeps them on the
device.

## Work documents

The person's contract, pay and benefits and collective agreement, as text, for the assistant to look things up in
(`buscar_documentos`, which the server's `ask` gets when there are documents). `kind` is one of `contrato`,
`retribucion`, `convenio`, `otro`. IBANs and ids are taken out before it's stored.

| Method and path | Body | Answer |
|---|---|---|
| `GET /api/native/v1/workdocs` | | `[{ id, kind, name, chars, createdAt }]`, oldest first, without their text |
| `POST /api/native/v1/workdocs` | `{ kind, name, text }` (read on the device with PDFKit), or multipart `file` (PDF ≤ 20 MB), `kind`, `name` | the stored document, `text: ""`; 400 with no text (a scan); 409 past 20 |
| `DELETE /api/native/v1/workdocs/:id` | | `{ ok: true }` |

On the device (no server) the documents stay in the app's Application Support folder and FinanceCore's `searchDocs`
answers `buscar_documentos` (PARITY.md).

## Renta, cards, memories, conversations, dashboards

| Method and path | Body | Answer |
|---|---|---|
| `GET /api/native/v1/renta` | | `[TaxProfile]` by year |
| `PUT /api/native/v1/renta/:year` | `{ facts, items, next, summary, links?, found?, skipped? }` | `TaxProfile` as stored (cleaned); `links`, `found` or `skipped` left out are taken off |
| `POST /api/native/v1/renta/wizard` | `{ year, answer?, model? }` | `TaxProfile`, stored (server AI) |
| `GET /api/native/v1/renta/moves?year=&ticker=` | | Renta › Lo que dicen tus cuentas, `TaxMoves` (shared/utils/taxable.ts): the year's `sales` with their FIFO gain, `gains`, `income` (dividends, interest, tax withheld abroad, and their movements), the AI's `found` with their movements, the payslips' share `lots` with the security each is, `company`, and the `securities` a lot or a bank sale can be linked to. A figure not known is `null`. `ticker`: the company's shares (Ajustes) |
| `POST /api/native/v1/renta/scan` | `{ year, model?, ticker? }` | `TaxProfile`, stored (server AI): it looks through the year's bank movements (not those in `skipped`) and puts what changes the return in `found` |
| `GET /api/native/v1/cards` | | `{ cards: [Card] \| null }` |
| `PUT /api/native/v1/cards` | `{ cards: [Card] \| null }` | `{ cards }` (`null` = back to the defaults) |
| `POST /api/native/v1/cards/ai` | `{ prompt, card?, year, model? }` | `Card`, not stored (server AI) |
| `GET /api/native/v1/memories` | | `[Memory]`, oldest first |
| `PUT /api/native/v1/memories` | `[Memory]` | `[Memory]` as stored (cleaned; last write wins) |
| `GET /api/native/v1/chats` | | `[{ id, title, updatedAt }]`, newest first |
| `POST /api/native/v1/chats` | `{ title?, messages }` | `{ id, updatedAt }` |
| `GET /api/native/v1/chats/:id` | | `{ id, title, messages, updatedAt }` |
| `PUT /api/native/v1/chats/:id` | `{ title?, messages, baseUpdatedAt? }` | `{ id, updatedAt }` |
| `DELETE /api/native/v1/chats/:id` | | `{ ok: true }` |
| `GET /api/native/v1/dashboards` | | `[Dashboard]` with widgets, newest first |
| `POST /api/native/v1/dashboards` | `{ title, widgets }` | `{ id, updatedAt }` |
| `GET /api/native/v1/dashboards/:id` | | `Dashboard` |
| `PUT /api/native/v1/dashboards/:id` | `{ title, widgets, baseUpdatedAt? }` | `{ id, updatedAt }` |
| `DELETE /api/native/v1/dashboards/:id` | | `{ ok: true }` |

Shapes (from `shared/utils`, the same in on-device mode):

- `TaxProfile = { year, facts: [String], items: [{ kind, label, amount, note }], next: { text, why, options, input: "text" | "number" } | null, summary }`.
  `kind` is one of `general, savings, expenses, reduction, family, extraDed, withheld`.
- `Memory = { id, text, key?, value?, updatedAt }`: what the assistant (`guardar_memoria`) or the user keeps for every
  AI to know. `key` is one of `MEMORY_KEYS` (`esppDiscount`: the ESPP plan's discount in %, which `lots` uses), with
  its number in `value`. Edit with `mergeMemory` and PUT the whole list. At most 100, one per key.
- `Card = { id, label, icon, value, hint, tone }`. `label`, `value`, `hint` and `tone` are templates with
  `{formula}` holes (PARITY.md, "Card formulas"). `icon` is a Lucide name (`i-lucide-wallet`): map it to an SF Symbol
  (DESIGN.md, "Icons").
- Chat `messages: [{ role: "user" | "assistant", content, files?: [{ name, type, url? (data: URL of an image), text? }], steps? }]`.
  At most 200 turns, 20,000 characters each, 10 files per turn; the whole chat must stay under 12 MB.
- `Dashboard = { id, title, widgets: [{ id, title, prompt, body, wide }], updatedAt }`. `body` is markdown from the AI
  (DESIGN.md, "AI markdown"). At most 40 widgets of 20 kB each.

## AI on the server

These routes need `info.ai.server` and return 503 without it. They use the server's LiteLLM and the server's copy of
the data. The app sends only the question.

| Method and path | Body | Answer |
|---|---|---|
| `GET /api/native/v1/models?for=payslips` | | `[String]`, default first (`[]` without server AI) |
| `POST /api/native/v1/ask` | `{ messages, model?, mode?: "dashboard" \| "widget", ticker? }` | SSE stream |

`ask` events, in order of arrival:

| Event | Data | What the app does |
|---|---|---|
| `reasoning` | `{ delta }` | Appends to the current "Razonamiento" step (collapsed by default). |
| `tool` | `{ id, name, args, result? }` | A tool call. The first event (no `result`) shows "Consultando…"; the second, with the same `id` and a `result`, completes the step. |
| `token` | `{ delta }` | Appends to the answer's markdown. |
| `renta` | `TaxProfile` | The assistant stored a renta profile (`guardar_renta`): replace it locally. |
| `memories` | `[Memory]` | The assistant stored, changed or removed a memory (`guardar_memoria`): replace the list locally. |
| `done` | `{ model }` | The model that answered. |
| `error` | `{ message, statusCode?, data? }` | Show `message` under the answer. |

`ticker` is the company's stock symbol for the shares section of the prompt. The web keeps it in a cookie; the app
keeps it in its settings and sends it with each question. The stream stops when the app cancels the request: map
the Stop button to `Task.cancel()`.

## Market data

| Method and path | Answer |
|---|---|
| `GET /api/native/v1/market/quote?symbol=IBM[&interval=1d\|1wk\|1mo&from=YYYY-MM-DD&to=YYYY-MM-DD]` | `Quote = { symbol, name, exchange, currency, price, eur, rate, time, points: [{ date, close, eur }] }` |
| `GET /api/native/v1/market/search?q=Apple` | `[{ symbol, name, exchange, type }]` |

Prices come from Yahoo Finance through the server, so the app needs no key. In on-device mode the app calls the same
public Yahoo endpoints directly (AI.md, "Market data"), with the same conversion to euros (`toQuote`, fixture
`shares.json › toQuote`).

## Conflicts

Edits to payslips, chats and dashboards can carry `baseUpdatedAt`. If the stored object changed since then, the
server answers 409 with the server's copy in `data.current` (the payslip, the whole conversation or the dashboard,
each with its `updatedAt`). The app then:

- **Payslip:** shows both versions side by side ("Este dispositivo" / "En el servidor") and lets the user keep one.
  "Keep mine" sends the PUT again with the new `baseUpdatedAt`.
- **Chat:** merges by appending: the server's turns, then the local turns made after the common prefix. Save again.
- **Dashboard:** keeps the server copy and re-applies the local change (add, remove or replace a widget by id).
- **Renta profile** and **cards:** last write wins. Profiles only gain facts, so this is safe in practice.

Without `baseUpdatedAt` the last write wins. Always send it from the outbox (DATA_AND_SYNC.md).
