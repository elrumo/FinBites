# financeBites for iPhone, iPad and Mac

A native SwiftUI app that does everything the financeBites web app does, with two places for the data:

- **On the device**, synced with iCloud. No account. AI runs on Apple Intelligence (on device, or Private Cloud
  Compute) or on your own AI endpoint.
- **On your own financeBites server**, the one you use on the web. Same payslips, same totals, same conversations.

## Status

| Milestone | State |
|---|---|
| Native API on the server (`server/api/native/`) | Done, covered by `tests/native.test.ts` and `contract/smoke.ts` |
| Parity fixtures and generated resources | Done (`fixtures/`, `bun test tests/apple-fixtures.test.ts`) |
| Guide for building the app (`AGENTS.md`, `docs/`) | Done |
| M0: project and CI | Done: `project.yml`, `Config/`, the five packages, the app on iOS and macOS, `.github/workflows/apple.yml` |
| M1: FinanceCore at parity | Done: every fixture passes on macOS and Linux; FinanceAI's prompts equal `prompts.json`, and the PDFKit layout passes the structural check |
| M2: data and read-only screens | Done: SwiftData store with CloudKit (local when unsigned), demo, JSON/CSV import and export, the deduplicator; Resumen, Nóminas, Desglose, Renta, Buscar and Ajustes on iPhone, iPad and Mac. Two-device iCloud sync is tested with two in-memory stores, not yet on real devices (needs a signed build) |
| M3–M9 | Not started: see `AGENTS.md` |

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
| `contract/smoke.ts` | The native API's contract, end to end (50 checks) |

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
