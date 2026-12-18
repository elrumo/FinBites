# FinBites for iPhone, iPad and Mac

FinBites is a native SwiftUI app that does everything the FinBites web app does, with two places for the data:

- **On the device**, synced with iCloud. No account. AI runs on Apple Intelligence (on device, or Private Cloud
  Compute) or on your own AI endpoint.
- **On your own FinBites server**, the one you use on the web. Same payslips, same totals, same conversations.

## Status

| Milestone | State |
|---|---|
| Native API on the server (`server/api/native/`) | Done, covered by `tests/native.test.ts` and `contract/smoke.ts` |
| Parity fixtures and generated resources | Done (`fixtures/`, `bun test tests/apple-fixtures.test.ts`) |
| Guide for building the app (`AGENTS.md`, `docs/`) | Done |
| M0: project and CI | Done: `project.yml`, `Config/`, the five packages, the app on iOS and macOS, `.github/workflows/apple.yml` |
| M1: FinanceCore at parity | Done: every fixture passes on macOS and Linux; FinanceAI's prompts equal `prompts.json`, and the PDFKit layout passes the structural check |
| M2: data and read-only screens | Done: SwiftData store with CloudKit (local when unsigned), demo, JSON/CSV import and export, the deduplicator; Resumen, Nóminas, Desglose, Renta, Buscar and Ajustes on iPhone, iPad and Mac. Two-device iCloud sync is tested with two in-memory stores, not yet on real devices (needs a signed build) |
| M3: server mode and onboarding | Done: `APIClient`, `SSEReader`, Keychain, `ServerStore`, both onboarding paths, the account screens; `ContractTests` pass against a local server |
| M4: reading payslips | Done: layout and OCR text with ids redacted, `CustomEndpoint`, `AppleOnDevice` (compact prompt, chunked reading), `AIRouter`, the upload sheet and queue, Releer / Reemplazar / Añadir PDF, the scanner. `sample-payslip.pdf` reads and adds up on Apple Intelligence. `BGContinuedProcessingTask` is wired but needs a real iPhone to test |
| M5: renta wizard and cards | Done on every engine with the full prompt; the wizard doesn't use the on-device `renta` tool's rules yet |
| M6: Asistente | Done. Conversations, history (a sidebar on iPad and Mac), steps, attachments, regenerate and stop. Answers through your server, your own AI (the web's tools, up to 6 rounds) or Apple Intelligence (a compact prompt and five lookup tools; its sums are often wrong). Markdown with ` ```chart ` as Swift Charts and ` ```vue ` in a web view with no network |
| M7: Tableros | Done: boards from a prompt, a widget or a chart, Rehacer, wide or narrow, drag to reorder, delete with undo, rename, delete a board |
| M8: settings, moving, the Mac | Ajustes, Face ID lock, moving device ↔ server with progress, Mac menus and shortcuts. The outbox (offline edits, sent in order) and the payslip conflict view. Payslip windows, and Nóminas as a sortable `Table` with an inspector. "Leer nóminas con FinBites" in Finder's Services. The Mac is its own native app (`FinBitesMac`) with a sidebar window, Movimientos as a `Table` and Settings panes. Still to do: queued PDF uploads, the other `Table`s, the PCC quota UI |
| M9: extras | Widgets (from a snapshot in the App Group), three App Intents with Siri phrases, a Share extension for PDFs (iOS), payslips in Spotlight (period only, no amounts). Still to do: the accessibility audit, the release checklist |
| Redesign: Inicio and the new navigation | Done: Inicio (net worth, this month, to review, upcoming payments, latest movements, accounts, pay, renta, a question for the Asistente), «Resumen» is now Sueldo, the tab bar is Inicio · Movimientos · Análisis · Sueldo · Asistente with the rest pushed, sidebar groups «Tu dinero», «Sueldo e impuestos» and «Con IA», and one «Añadir» menu. Checked on the iPhone simulator; iPad and Mac build but weren't looked at |

## What's here

| Path | What it is |
|---|---|
| `AGENTS.md` | The plan, the rules, the milestones and the release checklist. Start here |
| `docs/SERVER_API.md` | The native API the app uses in server mode |
| `docs/PARITY.md` | Porting `shared/utils` to Swift with the same numbers and texts |
| `docs/DATA_AND_SYNC.md` | SwiftData + iCloud, the server cache and outbox, moving between modes |
| `docs/AI.md` | Apple Intelligence, Private Cloud Compute, the server's AI and your own AI |
| `docs/DESIGN.md` | Navigation, onboarding and every screen on iPhone, iPad and Mac |
| `fixtures/` | Inputs and the TypeScript's outputs, for the Swift tests. **Generated** |
| `Packages/*/Resources/*.json` | The tax law and the prompts, bundled into the app. **Generated** |
| `contract/fake-parse.ts` | An in-memory stand-in for Parse Server, for running the server locally without MongoDB |
| `contract/smoke.ts` | The native API's contract, end to end (62 checks) |

## Commands

Regenerate the fixtures and resources after changing `shared/utils/*.ts` or a prompt in `server/utils/*.ts`. The
test fails until you do:

```bash
bun apple/fixtures/generate.ts
```

```bash
bun test tests
```

Run the server without MongoDB or Docker, and check the native API (`AGENTS.md` has more):

```bash
bun apple/contract/fake-parse.ts &
bun run build
PORT=3100 PARSE_URL=http://localhost:4999/parse PARSE_ID=app PARSE_MASTER_KEY=mk bun .output/server/index.mjs &
BASE=http://localhost:3100 bun apple/contract/smoke.ts
```

Make the Xcode project with [XcodeGen](https://github.com/yonaskolb/XcodeGen) **2.46.0** (the version CI uses), then
open it. Put your team and bundle id in `Config/Local.xcconfig` (git-ignored; `Config/Base.xcconfig` says how):

```bash
cd apple && xcodegen && open FinBites.xcodeproj
```

Package tests run with `swift test --package-path apple/Packages/FinanceCore` (also on Linux) or `xcodebuild test
-scheme <Package>` inside the package's folder.

Upload a TestFlight build from the shell (raise `CURRENT_PROJECT_VERSION` in `Config/Base.xcconfig` first). It signs in
the cloud with the App Store Connect API key `asc` uses, so it needs no Xcode account: the key file goes in
`~/.appstoreconnect/private_keys/AuthKey_<key id>.p8` (the script says what else it reads):

```bash
apple/testflight.sh
```
