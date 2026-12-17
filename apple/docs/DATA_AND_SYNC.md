# FinanceData: where the data lives, and how it syncs

The user picks one **data location** in onboarding (DESIGN.md):

- **En este dispositivo (iCloud).** Everything is stored with SwiftData and synced through the user's private CloudKit
  database. No account and no server. AI runs on Apple Intelligence or the user's own AI (AI.md).
- **En mi servidor de FinBites.** The user's own Nuxt + Parse server is the source of truth (SERVER_API.md). The
  app keeps a local cache so it opens instantly and works offline, and queues edits made offline.

The rest of the app never knows which one it is: every screen talks to the `FinanceStore` protocol.

```swift
@MainActor
public protocol FinanceStore: AnyObject, Observable {
  var payslips: [Payslip] { get }          // sorted with byPeriod (FinanceCore)
  var profiles: [TaxProfile] { get }
  var cards: [Card]? { get }               // nil = DEFAULT_CARDS
  var dashboards: [Dashboard] { get }
  var chats: [ChatSummary] { get }         // id, title, updatedAt
  var status: SyncStatus { get }           // .idle, .syncing, .offline(pending: Int), .error(String), .signedOut

  func ingest(pdf: URL, using: AIEngine, progress: @escaping (ReadingProgress) -> Void) async throws -> [Payslip]
  func importJSON(_ data: Data) async throws -> (imported: Int, skipped: Int)
  func update(_ p: Payslip) async throws
  func delete(payslip id: String) async throws
  func pdf(for id: String) async throws -> URL           // a local file URL (downloaded on demand in server mode)
  func replacePDF(_ id: String, with pdf: URL, readings: [JSONValue]?) async throws -> Payslip
  func save(profile: TaxProfile) async throws
  func save(cards: [Card]?) async throws
  func chat(_ id: String) async throws -> Chat
  func save(chat: Chat) async throws -> Chat
  func delete(chat id: String) async throws
  func save(dashboard: Dashboard) async throws -> Dashboard
  func delete(dashboard id: String) async throws
  func refresh() async                                   // pull to refresh, scene activation
  func eraseAll() async throws                           // "Borrar todos mis datos" / account deletion
}
```

There are three implementations:

- `DeviceStore`: SwiftData + CloudKit.
- `ServerStore`: `FinanceServer` API client + a local SwiftData cache + an outbox.
- `DemoStore`: in memory, filled from `demoPayslips()`, never saved.

The app holds one at a time in an `AppModel` that the root view injects with `.environment`.

Each keeps the memories (`memories`, `change(memory:)`; `shared/utils/memories.ts`) where the web would: the server's
user in server mode, iCloud's key-value store next to the cards (key `memories`) on the device, memory in the demo.
The ESPP discount there values every share lot (`AppModel.lots`), as the web's `useShares` does.

## The SwiftData schema

The same `@Model` classes back the iCloud store and the server cache, so the mapping code is written once. CloudKit
imposes rules on them. Follow them in **both** stores, because a cached server object may later be migrated into
iCloud:

- every attribute is optional or has a default value;
- no `@Attribute(.unique)` and no `#Unique`;
- every relationship is optional and has an inverse;
- no `.deny` delete rule;
- once the CloudKit schema is deployed to production, changes are **additive only**: new optional attributes and new
  models. Never rename or remove one. Write the schema as `VersionedSchema` from day one.

```swift
@Model final class PayslipRecord {
  var id: String = UUID().uuidString        // server objectId in server mode
  var year: Int = 0
  var month: Int = 0
  var kind: String?
  var itemsData: Data = Data()              // JSON [PayslipItem] (unkeyed rows), order matters
  var employerData: Data = Data()           // JSON [[label, amount]]
  var gross: Double = 0
  var ded: Double = 0
  var net: Double = 0
  var rate: Double = 0
  var ssbase: Double = 0
  var ssacc: Double = 0
  var taxbaseacc: Double = 0
  var taxacc: Double = 0
  var pensionMonthly: Double = 0
  var status: String = "review"             // computed with check(), never typed in
  var note: String?
  var createdAt: Date = Date.now
  var updatedAt: Date = Date.now
  @Relationship(inverse: \StoredPDF.payslips) var pdf: StoredPDF?
}

@Model final class StoredPDF {               // one file can hold several payslips (ordinaria + extra, a whole year)
  var sha256: String = ""
  var fileName: String?
  @Attribute(.externalStorage) var data: Data?     // a CKAsset in CloudKit; nil in the server cache (file in Caches)
  @Relationship(deleteRule: .nullify) var payslips: [PayslipRecord]? = []
}

@Model final class TaxProfileRecord {
  var year: Int = 0
  var json: Data = Data()                    // TaxProfile: facts, items, next, summary
  var updatedAt: Date = Date.now
}

@Model final class ChatRecord {
  var id: String = UUID().uuidString
  var title: String = ""
  var createdAt: Date = Date.now
  var updatedAt: Date = Date.now
  @Relationship(deleteRule: .cascade, inverse: \ChatTurnRecord.chat) var turns: [ChatTurnRecord]? = []
}

@Model final class ChatTurnRecord {          // one record per turn, so two devices' turns merge instead of overwriting
  var id: String = UUID().uuidString
  var at: Date = Date.now                    // order
  var role: String = "user"
  var content: String = ""
  var stepsData: Data?                       // JSON: context, reasoning, tool events (AssistantSteps)
  @Attribute(.externalStorage) var filesData: Data?   // JSON [{name, type, url?, text?}]; images as data URLs
  var chat: ChatRecord?
}

@Model final class DashboardRecord {
  var id: String = UUID().uuidString
  var title: String = ""
  var updatedAt: Date = Date.now
  @Relationship(deleteRule: .cascade, inverse: \WidgetRecord.dashboard) var widgets: [WidgetRecord]? = []
}

@Model final class WidgetRecord {
  var id: String = UUID().uuidString
  var order: Double = 0                      // fractional, so inserts don't rewrite siblings
  var title: String = ""
  var prompt: String = ""
  var body: String = ""                      // ≤ 20 kB (cleanDashboard)
  var wide: Bool = false
  var dashboard: DashboardRecord?
}
```

Why these choices:

- **Items as JSON `Data`, not a relationship.** A payslip's lines are read and written together, their order matters,
  and they are small (200 rows at most). One attribute keeps that atomic and keeps CloudKit from syncing 30 records
  per payslip. `PayslipRecord` exposes `items: [PayslipItem]` as a computed property, and `Payslip(record)` /
  `record.apply(payslip)` convert to and from the FinanceCore value.
- **PDF in its own model.** `externalStorage` becomes a `CKAsset`, so a payslip's fields sync without moving the
  file, and a file holding 12 payslips is stored once. The server works the same way (`storePdf` once,
  `attachPdf` to each payslip).
- **Turns and widgets as records.** These are the objects two devices most often change at the same time: a question
  on the Mac while the iPhone finishes an answer, or a widget added on each. Separate records merge. A single blob
  would lose one side, because CloudKit through SwiftData resolves conflicts last-writer-wins per record.
- CloudKit records are limited to about 1 MB without assets. Chat files go in an `externalStorage` attribute for
  that reason; widget bodies are capped at 20 kB.

**Accounts and movements** (SchemaV2, a lightweight migration from V1): `AccountRecord` and `TransactionRecord`, each
the whole `Account` or `Txn` as JSON, with the movement's `account`, `externalId` and `bookingDate` as columns to
fetch by. `MoneyBook` (FinanceData) does what the web's manual-account, edit and import routes do, on arrays; the
device store writes back only what it changed. Server mode keeps the synced accounts and movements in the same models
(SERVER_API.md, "Sync") and sends writes to the web's routes. Two new CloudKit record types: deploy the schema to
production (after `-FBInitCloudKitSchema`) before a build with them ships.

**Small settings** go in `NSUbiquitousKeyValueStore` (1 MB, 1,024 keys; never sensitive data):

| Key | Value |
|---|---|
| `cards` | JSON `[Card]`, or absent for the defaults (≤ 12 cards) |
| `ticker` | the company's ticker, e.g. `IBM` |
| `ai` | `AIPreferences` without any key: engine order, PCC and fallback switches, the custom provider, URL and models |
| `trend.metrics` | TrendChart's chosen metrics |

Device-only, in `UserDefaults`: theme, "Ocultar cifras", the selected year, the app lock, the onboarding state.

## Device mode: SwiftData + CloudKit

Setup:

- the iCloud capability with CloudKit, container `iCloud.<bundle id>`;
- Background Modes › Remote notifications;
- `ModelConfiguration("financeBites", schema:, cloudKitDatabase: .private("iCloud.<bundle id>"))`.

SwiftData only offers the private database, which is what is wanted: the data is the user's alone, and it counts
against their iCloud storage, not the developer's.

**Before the first TestFlight build, and after every schema change:**

- create the whole development schema: a signed debug build launched with `-FBInitCloudKitSchema YES`
  (`DeviceStore.initializeCloudKitSchema`, Apple's `initializeCloudKitSchema()`). Using the app isn't enough:
  CloudKit only creates a field when a record has a value for it, so assets (`CD_data_ckAsset`, `CD_filesData_ckAsset`)
  and optionals that stayed nil (`CD_stepsData`) would be missing, and production can't gain them later. On the Mac:
  `FinBites.app/Contents/MacOS/FinBites -FBInitCloudKitSchema YES`, which prints each CloudKit event and quits;
- check it in the CloudKit Console;
- deploy it to production (Deploy Schema Changes…).

After that, schema changes are additive only (above).

### Duplicates

There are no unique constraints, and two devices can import the same PDF before either has synced. Run a
`Deduplicator` after every remote change and once at launch:

- on OS 27, `HistoryObserver`;
- on 26, `NotificationCenter` `.NSPersistentStoreRemoteChange`, debounced 2 s, then a fetch of the history since the
  last token.

Rules, all deterministic, so every device reaches the same result:

- `StoredPDF` with the same `sha256`: keep the one with the smallest `sha256 + persistentModelID` string, move the
  payslips to it, delete the rest.
- `TransactionRecord`s with the same `account` and `externalId` (one statement imported on two devices): keep the
  smallest `id`.
- `PayslipRecord`s that are the same payslip (`sameSlip`: same year, month and kind, with gross and net within 0.05 €):
  - keep the earliest `createdAt`, ties broken by `id`;
  - take a PDF from the others if it has none;
  - delete the others.
- `TaxProfileRecord`s for the same `year`: merge them into the earliest.
  - `facts`: the union, in order of first appearance.
  - `items`, `next` and `summary`: from the most recent `updatedAt`.
- Chats and dashboards have random ids and are never duplicates.

The same `sameSlip` check runs **before** saving a new reading, so a single device never makes a duplicate. The
`Deduplicator` is only for the race between devices.

### iCloud state

Check `CKContainer.default().accountStatus()` at launch and on `.CKAccountChanged`:

- `.available`: normal.
- `.noAccount`: banner "No has iniciado sesión en iCloud: tus datos se guardan solo en este dispositivo." The data
  stays local and syncs once the user signs in.
- `.restricted` or `.temporarilyUnavailable`: the same banner, with "iCloud no está disponible ahora".
- A different iCloud account than before: SwiftData's store follows the account. Say "Has cambiado de cuenta de
  iCloud" and show what is there.

Show the last sync time in Ajustes › Datos. SwiftData has no public sync-event API, so take it from the last remote
change you saw. Treat `NSPersistentCloudKitContainer.eventChangedNotification` through SwiftData as *unconfirmed*:
show it only if it arrives.

### Deleting everything

"Borrar todos mis datos" deletes every record; CloudKit then deletes them on every device. Confirm with a destructive
alert:

- title: "¿Borrar tus nóminas de todos tus dispositivos?";
- message: "Se borran de iCloud y de todos tus dispositivos. No se puede deshacer.";
- before deleting, offer "Exportar copia" (the web's JSON export format).

## Server mode: cache + outbox

### The cache

- A SwiftData store with `cloudKitDatabase: .none`, one per server account:
  `Application Support/financeBites/servers/<sha256(baseURL + userId)>.store`.
- Signing out keeps it until the user chooses "Borrar los datos de este dispositivo". Switching servers never mixes
  data.
- PDFs are fetched on demand with `GET payslips/:id/pdf` into `Caches/pdf/<sha256>.pdf`, using the `ETag` to skip a
  download. The cache can be cleared by the system and is re-downloaded when needed.
  `StoredPDF.data` stays `nil` here.
- File protection: `.completeUntilFirstUserAuthentication` on the store and the PDFs.

### Sync

`ServerStore.refresh()` runs `GET /api/native/v1/sync?since=…` and applies it in one transaction, exactly as
SERVER_API.md describes. Before pulling, it pushes the outbox.

Triggers:

- launch;
- `scenePhase` becoming `.active`;
- after each write;
- pull to refresh;
- on iOS, an optional `BGAppRefreshTask` every 15 minutes or so;
- on macOS, a 15-minute timer while a window is open.

### The outbox

Writes go to the cache first, so the UI updates at once, and to an `OutboxOp` record:

```swift
@Model final class OutboxOp {
  var seq: Int = 0                 // order
  var kind: String = ""            // updatePayslip, deletePayslip, putRenta, putCards, putChat, deleteChat, putDashboard, deleteDashboard, uploadPDF
  var targetId: String = ""
  var payload: Data = Data()       // the request body; for uploadPDF a file URL + readings JSON
  var baseUpdatedAt: Date?         // what the edit was made on (Conflicts)
  var attempts: Int = 0
  var lastError: String?
}
```

The `Flusher` runs ops in `seq` order, one at a time, while the network is up (`NWPathMonitor`):

| Result | What it does |
|---|---|
| 2xx | Apply the answer (the new `updatedAt`, a server id for a created object), delete the op |
| 401 | Stop. Status `.signedOut`, ops kept for after sign-in |
| 409 | Run the conflict policy (below), then delete or rewrite the op |
| Other 4xx | Drop the op and show the server's message in a toast; refresh to get back the server's copy |
| 5xx, network | Retry with backoff (5 s, 30 s, 2 min, 10 min), keep the order |

Objects created offline (a chat, a dashboard) carry a local id until their POST answers. The flusher then rewrites
later ops that target the local id.

**PDF uploads offline:**

- If the user reads payslips with Apple Intelligence or their own AI, the reading happens offline. The op uploads
  the PDF with its `readings` later. The payslip shows "Pendiente de subir".
- With "La IA de tu servidor" the PDF can't be read offline: the upload sheet says "Sin conexión: se leerá cuando
  vuelvas a tener conexión" and keeps it queued.

**Statements, broker PDFs and work documents offline** (`UploadQueue.swift`): when the server doesn't answer the
import's preview, "Importar" queues the file as a `PendingUpload` (in the meta file; the bytes in
`<cache>.uploads/<id>`), and so does every such file shared from another app (below). A queued file is tried at once
and with each sync, after the outbox: a statement to `/api/imports/commit` with the fields chosen (a new account's
`name`, `type`, `currency` and `institution`), a broker PDF to its preview then commit (`account`, `name`), a work
document's JSON (`{ kind, name, text }`, its text read here) to `POST /api/native/v1/workdocs`. Offline or signed
out, they wait; a 5xx is tried 3 times; a refusal drops the file. Each result is a toast, and the import sheets list
what's waiting ("Por importar"). Uploads wait up to 10 minutes for an answer (a PDF read by the server's AI); a
timeout is its own error, not "offline".

**Payee profiles and contacts** (`Profiles.swift`): with a server they're its `PayeeProfile` objects (`/api/profiles`,
the owner's only). A contact the user keeps off the server (Ajustes › Contactos › «Guardar en tu servidor» off), and
every profile without a server, is kept in `payee-profiles.json` in Application Support, on this device only. Turning
the switch back on uploads those contacts. Contacts are read on the device (`CNContactStore`, with the user's
permission); only a linked contact's name and a 96 px JPEG of its photo leave it. ponytail: without a server profiles
don't sync between devices and nothing names them by AI; add them to the CloudKit store if that's wanted.

**Files shared from other apps** (the Share extension): the extension never uses the network. Up to 20 PDFs or
CSVs, each with what it is (Nómina, a bank or card statement, a broker's or share plan's statement, a work document)
and where it goes (an account, or a new one with its name, bank, type and currency; a work document's kind) chosen
there, from the accounts the app lists for it (`share.json` in the App Group, `ShareContext`, written whenever they
change). Each file is left in the App Group's `Inbox` as `<id>_<name>` with its choices in `<id>.share.json`
(`ShareManifest`, written first). When the app comes to the front, `takeInbox` files them: payslips to the upload
sheet, the rest to `PendingUpload` with a server. On the device (no server) a statement opens "Importar extracto"
with the file and its choices, one at a time (the next waits in the inbox), and a work document is kept here; the
extension doesn't offer what needs a server (a PDF statement, a broker's PDF). A file without a manifest is a payslip,
as before.

### Conflicts

Every op that edits an existing payslip, chat or dashboard sends `baseUpdatedAt`. On 409 the server returns its copy
in `data.current`. Resolve it as SERVER_API.md says:

- **Payslip.** Keep both copies and badge the payslip "Cambiada en otro dispositivo". Its detail view then shows the
  two versions side by side, each in a column, with "Usar esta". The choice re-sends the PUT with the new
  `baseUpdatedAt`, or drops the op.
- **Chat.** Merge automatically: the server's turns, then the local turns after the common prefix (compare
  `role + content`). PUT again.
- **Dashboard.** Take the server's copy and re-apply the local change by widget id (add, remove, replace, resize,
  rename). PUT again.
- **Renta and cards.** Last write wins, no 409.

## Moving between modes

Ajustes › Datos › "Dónde se guardan tus datos" lets the user move later. It is a guided copy, never a silent switch.

### Device → server

1. Connect and sign in or create an account (the onboarding's server steps).
2. Upload, with a progress sheet ("Copiando 23 de 41 nóminas…"):
   - each `StoredPDF` with its payslips' data as `readings` (`POST payslips`, multipart `file` + `readings`). The
     server cleans and checks them again; it does not re-read them, so no AI is needed;
   - payslips without a PDF through `POST payslips/import`;
   - each profile with `PUT renta/:year`, then the cards;
   - each chat with `POST chats`, each dashboard with `POST dashboards`.
3. 409 "ya está subido" counts as done: the server already has that file.
4. Switch the app to `ServerStore`. Ask: "¿Borrar la copia de iCloud?". The default is to keep it.

### Server → device

1. Full `sync` without `since`, then fetch each chat.
2. Download every PDF.
3. Write it all into the iCloud store, running `sameSlip` against what's already there.
4. Switch to `DeviceStore`. The server account stays, and so does the option to sign out or delete it.

### JSON copy, in both modes

- **Export** writes the web's format: a `Payslip` array with indent 1, named `nominas.json`. It also writes CSV
  (`nominas.csv`): UTF-8 with BOM, `;` separator, decimal comma, header
  `Año;Mes;Tipo;Bruto;Deducciones;Líquido;IRPF %;Estado`.
- **Import** accepts the same two shapes as the web: a `Payslip` array, or `{ years: { "2025": [...] } }`. It skips
  duplicates by year, month, gross and net.

## Demo

"Ver una demo" (onboarding, and Ajustes when there's no data) switches to `DemoStore`:

- `demoPayslips()`, with profiles empty and the default cards;
- every screen works, including AI on the demo data;
- nothing is saved. A banner "Modo demo · Salir" stays on top, and the Más/Ajustes row shows it.

Leaving returns to the previous store as it was.

## Security on the device

- **Bloqueo con Face ID / Touch ID** (Ajustes › Privacidad, off by default):
  - `LAContext.evaluatePolicy(.deviceOwnerAuthentication)` at launch and after 5 minutes in the background;
  - the content is replaced by a lock screen until it succeeds.
- **App switcher privacy.** When `scenePhase != .active`, overlay `.ultraThinMaterial` with the app icon, so amounts
  don't show in the app switcher. Always on.
- **Ocultar cifras.** The same as the web's privacy mode: amounts blurred (DESIGN.md), stored per device.
- **Keychain.**
  - Server tokens: service `financeBites.server`, `AfterFirstUnlockThisDeviceOnly`, not synced. A new device signs
    in again.
  - The custom AI key: service `financeBites.ai`, synchronizable.
- **Logs.** Never write payslip data, amounts, tokens or AI prompts to `Logger`, or mark them `.private`. Crash
  reports must not include them.

## Tests

- **Mapping:** `Payslip` → `PayslipRecord` → `Payslip` round-trips every fixture payslip exactly. Same for profiles,
  chats and dashboards.
- **`Deduplicator`:** two in-memory stores (`isStoredInMemoryOnly`) seeded with the same import in different
  orders end up with identical contents.
- **`ServerStore`:** run against `apple/contract/fake-parse.ts` plus the Nuxt server (AGENTS.md has the commands), or
  against a `URLProtocol` stub with recorded answers:
  - sync from empty;
  - incremental sync with deletions;
  - offline edit, then flush;
  - 409 on each kind;
  - 401 in the middle of a flush.
- **Migration:** device → server → device with the demo data gives the same payslips, profiles, chats and dashboards.
