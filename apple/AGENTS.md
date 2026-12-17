# Building FinBites for iPhone, iPad and Mac

You are building the native **FinBites** app (the target, scheme and display name): SwiftUI, one multiplatform target for iOS, iPadOS and macOS. It lives in
this folder, `apple/`, inside the web app's repository. That's on purpose: the Swift code is checked against the same
TypeScript the web and the server run.

The app does everything the web app does (`app/`, `shared/`, `server/`). It offers two places for the data:

- **On the device, synced with iCloud.** SwiftData + CloudKit, no account. AI runs on Apple Intelligence (on device,
  or Private Cloud Compute) or the user's own AI endpoint.
- **On the user's own FinBites server**, the one they already use on the web. It uses the native API in
  `server/api/native/` and, optionally, the server's AI.

This file is the plan and the rules. The details are in `docs/`. Read them in this order before writing code:

| Doc | What it covers |
|---|---|
| `docs/PARITY.md` | FinanceCore, the Swift port of `shared/utils`: types, JavaScript semantics to copy, fixtures |
| `docs/SERVER_API.md` | Every `/api/native` endpoint, its shapes and errors, sync, uploads, streaming, conflicts |
| `docs/DATA_AND_SYNC.md` | The SwiftData schema, iCloud sync and dedupe, the server cache and outbox, moving between modes |
| `docs/AI.md` | The four AI engines, routing, reading payslips on device, the Asistente's tools, PCC, privacy |
| `docs/DESIGN.md` | Navigation, onboarding, every screen, Mac and iPad specifics, accessibility, icons |

## Ground rules

1. **Parity is tested, not reviewed.**
   - Figures and texts must equal the web's: FinanceCore passes every fixture in `apple/fixtures/`.
   - Prompts sent to remote AI must equal the server's: they're checked against `fixtures/prompts.json`.
   - Never edit `fixtures/*.json`, `Packages/FinanceCore/Sources/FinanceCore/Resources/laws.json` or
     `Packages/FinanceAI/Sources/FinanceAI/Resources/prompts.json` by hand. Change the TypeScript, then run
     `bun apple/fixtures/generate.ts`. The fixtures diff tells you what to change in Swift.
2. **Never use serif fonts.** Use the system font through text styles only. No bundled fonts.
3. **Spanish first.** `es` is the development language and every string lives in the String Catalog, using the web's
   wording. The other languages (docs/I18N.md) are translations of it.
4. **Privacy:**
   - Nothing leaves the device unless the user's choice of data location and AI says so (AI.md, "Privacy").
   - IBAN, DNI and NAF are redacted before any text goes to an AI.
   - Tokens and keys live in the Keychain only.
   - No analytics, no third-party SDKs, and no payslip data in logs.
   - Crash and hang reports go to Bugsink (HelpBites' FinBites project) from MetricKit, with no SDK, and only when the
     person shares analytics with developers: `App/Shell/CrashReports.swift`, DSN in `FB_BUGSINK_DSN` (Local.xcconfig).
5. **No third-party Swift packages**, except Apple's own `swift-markdown` (for the Markdown renderer) if you want
   it. Bundle the Vue runtime (`vue.global.prod.js`, MIT) for AI components; never load it from a CDN.
6. **Swift 6 language mode with strict concurrency.**
   - FinanceCore types are `Sendable` values.
   - Stores and view models are `@MainActor @Observable`.
   - Engines and API clients are actors or `Sendable` structs.
7. **Minimum OS: iOS 26.4 and macOS 26.4.**
   - 26 brings Foundation Models, Liquid Glass and `RecognizeDocumentsRequest`.
   - 26.4 adds `tokenCount(for:)`, which the AI router needs, and `tabViewBottomAccessory(isEnabled:)`.
   - OS 27 features (Private Cloud Compute, `Attachment`, `HistoryObserver`) go behind `if #available(iOS 27, macOS
     27, *)`.
8. **Server changes.** If the app needs something new from the server:
   - add it under `server/api/native/v1/` (or `v2` for a breaking change) with a test in `tests/`;
   - update `docs/SERVER_API.md`;
   - make `apple/contract/smoke.ts` cover it.

   Never change the web app's own routes (`/api/*` outside `native`) for the app.
9. **Don't port** the web's Docker update banner, ChatGPT-plan sign-in, IBM Bob, or the server setup page
   (`/setup`). Admins configure the server on the web; the app links to it.

## Repository layout

```
apple/
  AGENTS.md                this file
  README.md
  project.yml              XcodeGen spec → FinBites.xcodeproj (generated, not committed)
  Config/
    Base.xcconfig          FB_BUNDLE_ID, FB_TEAM_ID placeholders, Swift settings
    Local.xcconfig         your team and bundle id (git-ignored)
  App/                     the screens and model both apps share; FinBitesApp.swift is iPhone and iPad's entry
    FinBitesApp.swift      scenes: WindowGroup, WindowGroup(for: Payslip.ID)
    AppModel.swift         the current FinanceStore, AIRouter, selected year/tab, onboarding state
    Onboarding/ Resumen/ Nominas/ Upload/ Desglose/ Renta/ Asistente/ Tableros/ Buscar/ Ajustes/
    Resources/             Assets.xcassets (AccentColor, chart1…chart10, AppIcon), Localizable.xcstrings,
                           vue/ (vue.global.prod.js + host.html for AI components), PrivacyInfo.xcprivacy
    FinBites.entitlements, Info.plist
  Mac/                     the Mac app (FinBitesMac): its entry, window, sidebar, menus and Settings; App/ is shared
  Extensions/              M9: Widgets/, Share/
  Packages/
    FinanceCore/           pure Swift: the domain (PARITY.md). Resources/laws.json is generated
    FinanceAI/             engines, router, prompts, tools, PDF reading (AI.md). Resources/prompts.json is generated
    FinanceServer/         API client, SSE reader, Keychain (SERVER_API.md)
    FinanceData/           SwiftData models, DeviceStore, ServerStore, DemoStore, outbox, dedupe (DATA_AND_SYNC.md)
    FinanceUI/             design system: AmountText, StatCard, charts, Markdown renderer, Lucide → SF Symbols
  fixtures/                GENERATED by generate.ts from build.ts: inputs + TypeScript outputs
  contract/                fake-parse.ts (in-memory Parse) and smoke.ts (the API's contract, end to end)
  docs/
```

**Dependencies between packages:**

- `FinanceCore` depends on nothing.
- `FinanceAI` and `FinanceServer` depend on `FinanceCore`.
- `FinanceData` depends on `FinanceCore` and `FinanceServer`.
- `FinanceUI` depends on `FinanceCore`.
- The app target depends on all five.

Keep SwiftUI out of every package but `FinanceUI`, and SwiftData out of every package but `FinanceData`.

A package manifest to start from:

```swift
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "FinanceCore",
  defaultLocalization: "es",
  platforms: [.iOS("26.4"), .macOS("26.4")],
  products: [.library(name: "FinanceCore", targets: ["FinanceCore"])],
  targets: [
    .target(name: "FinanceCore", resources: [.process("Resources")]),
    .testTarget(name: "FinanceCoreTests", dependencies: ["FinanceCore"],
                resources: [.copy("Fixtures")])   // a symlink to ../../../../fixtures, or a build-phase copy
  ]
)
```

FinanceCore uses Foundation only. Keep it building on Linux (`swift test` in a `swift:6.2` container). Its tests then
run on cheap CI too, and nothing in it can depend on Apple-only APIs by accident. That's why the euro formatter is
hand-written (PARITY.md).

**XcodeGen.** A YAML spec is easier for an agent to edit and review than a `.pbxproj`. Pin the XcodeGen version in
`README.md`. Two app targets with the same bundle id, so they're one App Store app: `FinBites` (iPhone and iPad,
`supportedDestinations: [iOS]`) and `FinBitesMac` (a native macOS app, `App/` without its iOS entry plus `Mac/`),
each with the five local packages under `packages:`. Add `*.xcodeproj` and `Config/Local.xcconfig` to `apple/.gitignore`.

## Capabilities and Info.plist

| What | Why |
|---|---|
| iCloud › CloudKit, container `iCloud.$(FB_BUNDLE_ID)` | Device mode sync |
| iCloud › Key-value storage | Cards, ticker, AI preferences |
| Background Modes › Remote notifications | CloudKit pushes changes |
| Keychain Sharing, group `$(AppIdentifierPrefix)$(FB_BUNDLE_ID)` | The token and the AI key, shared with extensions |
| App Groups `group.$(FB_BUNDLE_ID)` | Widgets and Share extension read the store (M9) |
| `com.apple.developer.private-cloud-compute` | **Managed**: granted to team UC3T83K9FR and on the App ID; goes with `FB_PCC` (AI.md) |
| `BGTaskSchedulerPermittedIdentifiers` | `<id>.refresh` (server sync), `<id>.reading` (`BGContinuedProcessingTask`) |
| `NSCameraUsageDescription` | "Para escanear tus nóminas en papel." |
| `NSFaceIDUsageDescription` | "Para bloquear FinBites con Face ID." |
| `NSLocalNetworkUsageDescription` | "Para conectarte a tu servidor de FinBites en tu red." |
| `NSAppTransportSecurity › NSAllowsLocalNetworking` | Plain http only to local servers |
| `CFBundleDevelopmentRegion = es`, `ITSAppUsesNonExemptEncryption = NO` | |
| `PrivacyInfo.xcprivacy` | Tracking false; no collected data types; required-reason APIs: UserDefaults `CA92.1`, file timestamps `C617.1` if used |

## Milestones

Work in this order. Each milestone ends with its acceptance criteria met, its tests green in CI, and a short note in
`apple/README.md` under "Status". Open one pull request per milestone, or smaller.

### M0: Project and CI

- [x] `project.yml`, `Config/*.xcconfig`, the five package skeletons, the app showing "FinBites" on iOS and macOS.
- [x] `apple/.gitignore`.
- [x] `.github/workflows/apple.yml` with these jobs:
  - `fixtures` (ubuntu): `bun install`, then `bun test tests/apple-fixtures.test.ts tests/native.test.ts`;
  - `core-linux` (ubuntu, `swift:6.2` container): `swift test --package-path apple/Packages/FinanceCore`;
  - `apple` (macos-26 runner): `xcodegen`, then `xcodebuild test` for each package and for the app on an iOS
    simulator and on macOS;
  - `contract` (macos or ubuntu): start `fake-parse.ts` and the built Nuxt server, then run `smoke.ts` and the Swift
    `ContractTests` (M3) against them. The commands are under "Running the server locally".

**Done when** CI is green on an empty app. (Green on 45c0db1: all four jobs.)

### M1: FinanceCore at parity

- [x] Port `payroll`, `rentaLaw` (from `laws.json`), `renta`, `cards` (formula language), `trends`, `shares` and
      `market` (`toQuote`, `closes`), `dashboards` and `demo`, with `JS.swift`, `JSONValue.swift` and `Format.swift`.
- [x] `FinanceCoreTests` loads every fixture and asserts each value. Numbers are compared exactly: the same operations
      in the same order give the same doubles. Text is compared exactly.
- [x] Prompt builders in FinanceAI (`PayslipPrompts`, `CardPrompts`, `RentaPrompts`, `AskPrompts`) equal
      `prompts.json`.
- [x] `layoutPages` (PDFKit) and `redactIds` pass the structural and exact checks in `extraction.json`, on Apple
      platforms.

**Done when** every fixture passes on macOS and Linux (except PDFKit, Apple only).

### M2: Data and read-only screens

- [x] FinanceData: the SwiftData models (versioned schema), `DeviceStore` with CloudKit, `DemoStore`, JSON import and
      export (both of the web's shapes), CSV export, the `Deduplicator`.
- [x] FinanceUI:
  - `AmountText` with privacy blur;
  - `StatCard`;
  - the chart views: gross bar, Mes a mes, Evolución, donut, Tipo de retención;
  - the colours;
  - the Lucide → SF Symbols map.
- [x] Screens with real data and no AI: Resumen (cards read-only), Nóminas + detail (PDF in Quick Look), Desglose,
      Renta (hero, Tus datos, Tramos, Normativa; no wizard), Buscar. Also the year selection, "Ocultar cifras", the
      empty states, and Ajustes › Datos and General.
- [x] The navigation shell from DESIGN.md on iPhone, iPad and Mac.

**Done when:**

- importing `nominas.json` exported from the web shows the same totals on every screen as the web, for every year;
- the same import made on two devices signed into the same iCloud account ends up as one copy on both.

### M3: Server mode and onboarding

- [x] FinanceServer:
  - `APIClient` with bearer auth, decoding the error shape, and the 401 → sign-in flow;
  - `SSEReader` over `URLSession.bytes`;
  - `Keychain`.
- [x] `ServerStore`: the cache, `sync`, payslip delete and PDF download; the outbox and conflicts come in M8.
- [x] Onboarding complete (DESIGN.md), both paths. Sign up, sign in, password change, sign out, and **account
      deletion**.
- [x] `ContractTests` (in FinanceServer, enabled when `FB_SERVER_URL` is set) runs the same flow as `smoke.ts`
      through `APIClient`.

**Done when:**

- signing in to a server that has data shows it, matching the web;
- deleting a payslip on the web and refreshing the app removes it;
- contract tests are green.

### M4: Reading payslips

- [x] PDF text: `layoutPages` port, scanned detection, Vision OCR rebuilt into rows, `redactIds`.
- [x] Engines: `CustomEndpoint` (OpenAI-compatible + Anthropic, `complete` only for now), `ServerAI` (upload without
      readings, SSE progress), `AppleOnDevice` (guided generation, compact prompt, chunked reading). Plus `AIRouter`
      and the onboarding and Ajustes AI choice.
- [x] The pipeline: split, read, `clean` + `check`, retry, the sha256 duplicate check, `sameSlip` matching, storing
      locally or uploading with `readings`.
- [x] The upload sheet and queue (DESIGN.md), the bottom accessory, `BGContinuedProcessingTask`, "Releer",
      "Reemplazar PDF", "Añadir PDF", and the iOS scanner.
      Status: done. `BGContinuedProcessingTask` is wired (one identifier per run under `upload.*`) but untested: the
      simulator answers "not available on this platform", so it needs a real iPhone.

**Done when:**

- `sample-payslip.pdf` reads correctly on each engine;
- a scanned PDF never sends unredacted text;
- uploading the same PDF twice says "Este PDF ya está subido";
- on a device with 8K context, at least 90 % of a 20-payslip eval set add up.

### M5: Renta wizard and cards

- [ ] The renta wizard on every engine. On device, the per-topic `normativa` tool.
      Status: the wizard works on every engine with the full prompt. On device, the Asistente's `renta` tool returns
      the rules of a topic (`normativa`); the wizard itself doesn't use it yet.
- [x] Cards: edit mode, reorder, remove, reset, the card editor with live preview, formula help and the AI.

**Done when** a card made in the app shows the same text on the web for the same year (server mode), and the wizard's
items change the estimate exactly as on the web.

### M6: The Asistente

- [x] `ToolRunner` (OpenAI and Anthropic streaming with tools), `MarketClient` (Yahoo), the four tools, `ServerAI`
      streaming, the on-device compact prompt and retrieval tools.
      Status: done (`FinanceAI.ask`). Your own AI gets the full prompt and the web's tools in up to 6 rounds; on
      device, the compact prompt and five tools. The on-device model answers, but its sums are often wrong (AI.md).
      Images in attachments go as their text only. Memories live in the store: the server's, or iCloud's key-value
      store on the device (DATA_AND_SYNC.md).
- [x] The Markdown renderer with ` ```chart ` → Swift Charts and ` ```vue ` → the sandboxed web view.
      Status: done (`AIComponentView`). Checked on the iPhone simulator and the Mac with `-FBSampleVue YES` (a debug
      board): `data`, `quote()` and the theme work, and `fetch` is blocked. `vue.global.prod.js` is a copy of the
      web's `node_modules/vue/dist/` (3.5.47); copy it again when the web updates Vue.
- [x] Conversations: storage, history (sheet on iPhone, sidebar on iPad and Mac), regenerate, stop, attachments,
      steps.
      Status: done: a sheet on iPhone, a sidebar on iPad and Mac. Continuing on another device needs a server or
      iCloud, and hasn't been tried.

**Done when:**

- the web's five suggestions give sensible answers on each engine;
- a renta fact the assistant saves appears in Renta;
- a conversation started on the iPhone continues on the Mac.

### M7: Tableros

- [x] Boards and widgets: create from a prompt (a board or one widget), "Rehacer con los datos de hoy", wide or
      narrow, reorder, delete with undo, rename, delete a board.

**Done when** the web's four suggestions build boards on each engine, and boards sync in both modes.

### M8: Settings, moving data, the Mac

- [x] Ajustes complete: Inteligencia, Cuenta, Privacidad (Face ID lock, app-switcher blur).
- [x] Moving between modes, both ways, with progress.
- [x] The outbox and the conflict UI. Offline use in server mode.
      Status: edits, deletes, renta, cards, chats and boards queue offline and go out in order when the network is
      back; a payslip conflict shows both versions; chats merge; a board conflict keeps this device's board whole.
      PDF uploads are not queued: offline they fail with the connection error.
- [ ] The Mac: menus and shortcuts, `Table`s, payslip windows, drag & drop, Services, the Settings scene.
      Status: menus, shortcuts, drag & drop, payslip windows ("Abrir en una ventana nueva", iPad too) and the
      Settings scene are done. Nóminas is a sortable `Table` with the payslip in an `.inspector` (Mac and iPad);
      the other tables (Desglose per year, a payslip's concepts, IRPF brackets) are still `Grid`s and lists.
      Finder's Servicios menu has "Leer nóminas con FinBites" for PDFs (checked with `NSPerformService`). Debug builds take `-FBDemo YES -FBTab nominas -FBPayslip last` to open the demo.
- [ ] Private Cloud Compute on OS 27 (`FB_PCC` builds): availability, quota UI, fallback.
      Status: PCC is first with Apple chosen, the device's model the fallback (no network, quota, service down;
      `AIRouter.fallback`); a reached quota makes PCC not ready. Entitlement granted and on the App ID. Left: the
      quota button (`limitIncreaseSuggestion.show()`), PCC running the Asistente's tools.

**Done when:**

- moving device → server → device keeps everything;
- an edit made offline syncs when back online;
- a conflicting edit shows the comparison;
- every Mac menu item works.

### M9: Extras and release

- [x] Widgets ("Líquido del mes", "Renta estimada", "Este año") reading the shared store through the App Group, with
      `.privacySensitive()`.
      Status: they read a small JSON snapshot (`App/Shared/Snapshot.swift`) that the app writes into the App Group,
      not the store itself. Unsigned builds have no App Group, so the widgets ask you to open the app.
- [x] App Intents and Shortcuts ("Subir nómina", "¿Cuánto he cobrado en {año}?", "Abrir la última nómina"),
      Spotlight entities.
      Status: the three intents and their phrases are done ("¿Cuánto he cobrado?" takes the year as a
      parameter). Payslips go to Spotlight as `PayslipEntity` (period and kind, never amounts) with an
      "Abrir nómina" intent; untested, since the simulator refuses donations from unsigned builds.
- [x] A Share extension for PDFs, which hands off to the app's queue.
      Status: checked in the simulator with three PDFs from Files: "Listo: abre FinBites…", then the app's upload
      sheet has all three. It needs the App Group, so a build signed without it (no Xcode account) says so instead.
      Not a document type ("Abrir en FinBites"): iOS hands that only one file of several, and with the extension
      installed the share sheet uses the extension anyway.
- [ ] An accessibility audit (VoiceOver walk-through of each screen, AX5, Audio Graphs) and a Spanish copy review.
      Status: AX5 checked in the simulator on Resumen, Nóminas, a payslip and Renta. Rows with an amount stack at
      accessibility sizes (`FlexStack`), figures never split across lines, and the large figures scale with
      `@ScaledMetric`. Every icon-only button has a spoken label. Still to do: a VoiceOver pass on a device, Audio
      Graphs (Swift Charts provides them; not checked), and the copy review.
- [ ] The release checklist below.

## Running the server locally

The Swift contract tests and server mode need a running server. Without MongoDB or Docker, use the in-memory Parse
stand-in:

```bash
bun install
bun --no-env-file apple/contract/fake-parse.ts &
bun run build
env -i PATH="$PATH" PORT=3100 PARSE_URL=http://localhost:4999/parse PARSE_ID=app PARSE_MASTER_KEY=mk bun --no-env-file .output/server/index.mjs &
BASE=http://localhost:3100 bun --no-env-file apple/contract/smoke.ts      # 60 checks; all must say ok
# restart the server here: login is rate limited (10 per 5 minutes per IP)
FB_SERVER_URL=http://localhost:3100 swift test --package-path apple/Packages/FinanceServer --filter ContractTests
```

`--no-env-file` and `env -i` keep the repo's own `.env` (invite-only sign-ups, server AI) out of the test server. A
fresh fake-parse server answers `setupNeeded: true`, so the app's onboarding won't connect to it until `/setup` is
done in the browser; the contract tests sign up directly.

Login is rate-limited per IP (10 every 5 minutes): restart the server between runs. For a server with AI, also set
`LITELLM_API_BASE_URL`, `LITELLM_API_KEY` and `LITELLM_DEFAULT_MODEL`; `/api/native/info` then says `ai.server: true`.
For the iOS simulator, `http://localhost:3100` works with `NSAllowsLocalNetworking`. For a device, use the Mac's
`.local` name.

When `shared/utils/*.ts` or a prompt in `server/utils/*.ts` changes:

```bash
bun apple/fixtures/generate.ts
```

```bash
bun test tests
```

## Definition of done, for every pull request

- Tests are green: FinanceCore fixtures, the package tests and the app's unit tests. `bun test tests` too if TS
  changed.
- New views have `#Preview`s with `DemoStore`, in light and dark, at a large accessibility text size, and with
  "Ocultar cifras" on.
- Screenshots from the iOS simulator and the Mac (light and dark) are attached to the PR for UI changes.
- Strings are in the catalog. No serif fonts, no hard-coded colours outside the asset catalog, and no `print` of
  user data.
- Docs in `apple/docs/` are updated when behaviour or an API changes.

## Release checklist

- [x] CloudKit schema deployed to **production** in the CloudKit Console (2026-12-16, after `-FBInitCloudKitSchema`:
      all seven record types, with the same field counts as Development; SchemaV2's `AccountRecord` and `TransactionRecord`
      on 2026-12-17, before build 5). After that, schema changes are additive only.
- [x] PCC entitlement approved (2026-12-16) and on the App ID; the app target has it with `FB_PCC`. Never ship
      `FB_PCC` without the entitlement: it crashes on the first prompt.
- [x] `PrivacyInfo.xcprivacy` complete. App Privacy answers: no data collected by the developer. In server mode data
      goes to the user's own server; in AI mode to the provider the user picked. Say so in the description.
      Status: the app's only required-reason API is `UserDefaults` (CA92.1); the widgets and the Share extension use
      none (checked December 2026). The App Privacy answers and the description are for App Store Connect.
- [ ] Account deletion reachable in Ajustes › Cuenta (guideline 5.1.1(v)). Test it against a server.
      Status: "Eliminar cuenta" is in Ajustes › Cuenta; not yet tried against a server.
- [ ] App Review notes:
  - how to try the app without a server: onboarding › "Ver una demo";
  - a demo server URL and account if server mode is to be reviewed;
  - that AI features need Apple Intelligence or a user-supplied key.
- [ ] Screenshots from `DemoStore` only (iPhone 6.9", iPad 13", Mac), in Spanish.
- [ ] Category Finance. Age rating questionnaire. Support and privacy policy URLs. Privacy policy (drafted in
      HelpBites, project FinBites; linked from Ajustes › General once published):
      https://helpbites.app/legal/pk_3a053991e0197609803e5b62/privacy
- [ ] `NATIVE_MIN_BUILD` in `server/utils/native.ts` raised only when an old build would misbehave against the new
      server, and released **after** the app update is live.
- [ ] TestFlight on a device without Apple Intelligence (the router must hide it), one with 4K and one with 8K
      context, and a Mac.
