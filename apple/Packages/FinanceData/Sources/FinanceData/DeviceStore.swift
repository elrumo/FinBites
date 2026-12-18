import CloudKit
import CoreData
import CryptoKit
import FinanceCore
import FinanceServer
import Foundation
import Observation
import SwiftData

/// What iCloud's account state means for `status`: "Sin iCloud" when there's no account (or it's restricted), idle again
/// when it's back. Errors and local-only stay as they are.
/// ponytail: `.temporarilyUnavailable` isn't shown (CloudKit retries on its own), and there's no banner: Ajustes shows it.
func iCloudStatus(_ state: CKAccountStatus, _ current: SyncStatus) -> SyncStatus {
  switch (state, current) {
  case (.available, .signedOut): return .idle
  case (.noAccount, .idle), (.restricted, .idle): return .signedOut
  default: return current
  }
}

/// Device mode: SwiftData, synced through the user's private CloudKit database. No account, no server.
@MainActor @Observable
public final class DeviceStore: FinanceStore {
  public private(set) var payslips: [Payslip] = []
  public private(set) var profiles: [TaxProfile] = []
  public private(set) var cards: [Card]?
  public private(set) var memories: [Memory] = []
  public private(set) var chats: [ChatSummary] = []
  public private(set) var dashboards: [Dashboard] = []
  public private(set) var accounts: [Account] = []
  public private(set) var transactions: [Txn] = []
  public private(set) var status: SyncStatus = .idle
  public private(set) var lastSync: Date?

  public let container: ModelContainer
  var context: ModelContext { container.mainContext }
  /// The cards and memories live in iCloud's key-value store; nil keeps them in memory (tests, previews).
  @ObservationIgnored private let kvs: NSUbiquitousKeyValueStore?
  @ObservationIgnored private var memoryCards: [Card]?
  @ObservationIgnored private var memoryMemories: [Memory] = []
  @ObservationIgnored private var debounce: Task<Void, Never>?
  @ObservationIgnored nonisolated(unsafe) private var observers: [any NSObjectProtocol] = []

  /// The app's store, synced through the CloudKit container in the app's entitlements (`iCloud.<bundle id>`). An
  /// unsigned build has none: the data then stays on this device and `status` says so. (`.private(id)` without the
  /// entitlement traps inside CloudKit, so the container is never named here: `.automatic` reads the entitlements.)
  public convenience init() {
    self.init(url: nil, sync: true, kvs: .default)
  }

  /// An empty store in memory, never synced: tests and previews.
  public convenience init(inMemory: Bool) {
    self.init(url: inMemory ? nil : URL.applicationSupportDirectory.appending(path: "financeBites.store"), sync: false, kvs: nil)
  }

  /// `url` nil and no sync: in memory.
  init(url: URL?, sync: Bool, kvs: NSUbiquitousKeyValueStore?) {
    let schema = currentSchema
    let inMemory = url == nil && !sync
    let configuration = inMemory
      ? ModelConfiguration(UUID().uuidString, schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
      : url.map { ModelConfiguration("financeBites", schema: schema, url: $0, cloudKitDatabase: sync ? .automatic : .none) }
        ?? ModelConfiguration("financeBites", schema: schema, cloudKitDatabase: sync ? .automatic : .none)
    var status = SyncStatus.idle
    if sync && configuration.cloudKitContainerIdentifier == nil {
      status = .localOnly(String(localized: "Esta versión de la app no puede usar iCloud: tus datos se guardan solo en este dispositivo."))
    }
    var container: ModelContainer
    do {
      container = try ModelContainer(for: schema, migrationPlan: FinanceMigrations.self, configurations: configuration)
    } catch {
      // Never wipe a store that won't open: run on an empty one and say so.
      container = try! ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
      status = .error(String(localized: "No se pudieron abrir tus datos: \(error.localizedDescription)"))
    }
    self.container = container
    self.status = status
    self.kvs = kvs
    if let kvs {
      kvs.synchronize()
      observers.append(NotificationCenter.default.addObserver(
        forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: kvs, queue: .main) { [weak self] _ in
          MainActor.assumeIsolated { self?.readKVS() }
        })
    }
    if !inMemory {
      observers.append(NotificationCenter.default.addObserver(forName: .NSPersistentStoreRemoteChange, object: nil, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.remoteChanged() }
      })
    }
    if let id = configuration.cloudKitContainerIdentifier {
      observers.append(NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.checkAccount(id) }
      })
      checkAccount(id)
    }
    _ = try? deduplicate(context)
    reload()
  }

  deinit { observers.forEach(NotificationCenter.default.removeObserver) }

  // MARK: Reading

  /// Everything again from the store. Each list is set only when it changed: every assignment to an observed property
  /// re-renders whoever reads it, and a reload (coming back to the app, a burst from iCloud) mostly brings the same data.
  func reload() {
    let records = (try? context.fetch(FetchDescriptor<PayslipRecord>())) ?? []
    let payslips = stableSorted(records.map(Payslip.init), by: byPeriod)
    if payslips != self.payslips { self.payslips = payslips }
    var years = Set<Int>()
    let stored = (try? context.fetch(FetchDescriptor<TaxProfileRecord>(sortBy: [SortDescriptor(\.year)]))) ?? []
    let profiles = stored.compactMap(TaxProfile.init).filter { years.insert($0.year).inserted }
    if profiles != self.profiles { self.profiles = profiles }
    readKVS()
    let cs = (try? context.fetch(FetchDescriptor<ChatRecord>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))) ?? []
    let chats = cs.map { ChatSummary(id: $0.id, title: $0.title, updatedAt: $0.updatedAt) }
    if chats != self.chats { self.chats = chats }
    let ds = (try? context.fetch(FetchDescriptor<DashboardRecord>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))) ?? []
    let dashboards = ds.map(Dashboard.init)
    if dashboards != self.dashboards { self.dashboards = dashboards }
    // Ids from `newId()` start with the time, so by id is the order they were made in.
    let accounts = ((try? context.fetch(FetchDescriptor<AccountRecord>(sortBy: [SortDescriptor(\.id)]))) ?? []).compactMap(\.account)
    if accounts != self.accounts { self.accounts = accounts }
    let transactions = ((try? context.fetch(FetchDescriptor<TransactionRecord>())) ?? []).compactMap(\.txn).sorted(by: newestFirst)
    if transactions != self.transactions { self.transactions = transactions }
  }

  private func readKVS() {
    let cards = readCards()
    if cards != self.cards { self.cards = cards }
    let memories = kvs.map { cleanMemories($0.string(forKey: "memories").flatMap { try? JSONValue.parse($0) }) } ?? memoryMemories
    if memories != self.memories { self.memories = memories }
  }

  private func readCards() -> [Card]? {
    guard let kvs else { return memoryCards }
    guard let text = kvs.string(forKey: "cards"), let v = try? JSONValue.parse(text) else { return nil }
    return cleanCards(v)
  }

  /// iCloud's account, at launch and whenever it changes (DATA_AND_SYNC.md).
  private func checkAccount(_ id: String) {
    Task {
      guard let state = try? await CKContainer(identifier: id).accountStatus() else { return }
      status = iCloudStatus(state, status)
    }
  }

  /// Changes from iCloud come in bursts: wait for a quiet 2 s, then fold duplicates and reload.
  private func remoteChanged() {
    debounce?.cancel()
    debounce = Task {
      try? await Task.sleep(for: .seconds(2))
      guard !Task.isCancelled else { return }
      _ = try? deduplicate(context)
      reload()
      lastSync = .now
    }
  }

  // MARK: FinanceStore

  public func importJSON(_ data: Data) async throws -> (imported: Int, skipped: Int) {
    let (new, skipped) = try importReadings(data, existing: payslips)
    let now = isoString(.now)
    for r in new {
      let record = PayslipRecord()
      record.apply(r.payslip(id: record.id, createdAt: now))
      context.insert(record)
    }
    try context.save()
    reload()
    return (new.count, skipped)
  }

  public func update(_ p: Payslip) async throws {
    guard let r = try record(p.id) else { throw FinanceError(String(localized: "Nómina no encontrada")) }
    r.apply(p)
    r.updatedAt = .now
    try context.save()
    reload()
  }

  public func delete(payslip id: String) async throws {
    guard let r = try record(id) else { return }
    // A file kept only for this payslip goes with it (iCloud storage is the user's).
    if let pdf = r.pdf, (pdf.payslips ?? []).allSatisfy({ $0.id == id }) { context.delete(pdf) }
    context.delete(r)
    try context.save()
    reload()
  }

  public func pdf(for id: String) async throws -> URL? {
    guard let r = try record(id), let pdf = r.pdf, let data = pdf.data else { return nil }
    let dir = URL.temporaryDirectory.appending(path: "pdf/\(pdf.sha256.isEmpty ? pdf.id : pdf.sha256)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let name = pdf.fileName.flatMap { $0.isEmpty ? nil : ($0 as NSString).lastPathComponent } ?? "Nómina \(periodLabel(year: r.year, month: r.month)).pdf"
    let url = dir.appending(path: name)
    try data.write(to: url, options: .atomic)
    return url
  }

  public func save(profile: TaxProfile) async throws {
    let year = profile.year
    let r = try context.fetch(FetchDescriptor<TaxProfileRecord>(predicate: #Predicate { $0.year == year })).first ?? {
      let r = TaxProfileRecord()
      context.insert(r)
      return r
    }()
    r.apply(profile)
    try context.save()
    reload()
  }

  public func save(cards: [Card]?) async throws {
    if let kvs {
      if let cards { kvs.set(JSONValue.array(cards.map(\.json)).stringify(), forKey: "cards") } else { kvs.removeObject(forKey: "cards") }
    } else {
      memoryCards = cards
    }
    self.cards = readCards()
  }

  public func change(memory c: MemoryChange) async throws -> [Memory] {
    let next = mergeMemory(memories, c)
    if let kvs { kvs.set(JSONValue.array(next.map(\.json)).stringify(), forKey: "memories") } else { memoryMemories = next }
    readKVS()
    return memories
  }

  public func refresh() async {
    _ = try? deduplicate(context)
    reload()
  }

  /// Every record, one by one so CloudKit deletes them on every device too.
  public func eraseAll() async throws {
    for r in try context.fetch(FetchDescriptor<PayslipRecord>()) { context.delete(r) }
    for r in try context.fetch(FetchDescriptor<StoredPDF>()) { context.delete(r) }
    for r in try context.fetch(FetchDescriptor<TaxProfileRecord>()) { context.delete(r) }
    for r in try context.fetch(FetchDescriptor<ChatRecord>()) { context.delete(r) }
    for r in try context.fetch(FetchDescriptor<DashboardRecord>()) { context.delete(r) }
    for r in try context.fetch(FetchDescriptor<AccountRecord>()) { context.delete(r) }
    for r in try context.fetch(FetchDescriptor<TransactionRecord>()) { context.delete(r) }
    try context.save()
    try await save(cards: nil)
    kvs?.removeObject(forKey: "memories")
    memoryMemories = []
    reload()
  }

  // MARK: Accounts and movements

  public func save(account body: JSONValue, id: String?) async throws -> Account { try change { try $0.save(account: body, id: id) } }
  public func delete(account id: String) async throws { try change { $0.delete(account: id) } }
  public func edit(transactions ids: [String], _ body: JSONValue) async throws -> JSONValue { ["updated": JSONValue(try change { try $0.edit(ids, body) })] }
  public func previewImport(_ r: ImportRequest) async throws -> ImportPreview { try MoneyBook(accounts: accounts, txns: transactions).preview(r) }
  public func commitImport(_ r: ImportRequest) async throws -> ImportResult { try change { try $0.commit(r) } }
  public func backwardsImports() async throws -> [BackwardsImport] { MoneyBook(accounts: accounts, txns: transactions).backwards() }
  public func flip(transactions ids: [String]) async throws -> Int { try change { try $0.flip(ids) } }

  /// `op` on the stored accounts and movements; then only what it changed is written, record by record.
  private func change<T>(_ op: (inout MoneyBook) throws -> T) throws -> T {
    let before = MoneyBook(accounts: accounts, txns: transactions)
    var after = before
    let out = try op(&after)
    let accountsBefore = Dictionary(before.accounts.map { ($0.id, $0) }) { a, _ in a }
    let accountsAfter = Dictionary(after.accounts.map { ($0.id, $0) }) { a, _ in a }
    if accountsBefore != accountsAfter {
      var records = Dictionary(try context.fetch(FetchDescriptor<AccountRecord>()).map { ($0.id, $0) }) { a, _ in a }
      for (id, r) in records where accountsAfter[id] == nil { context.delete(r); records[id] = nil }
      for a in after.accounts where accountsBefore[a.id] != a {
        let r = records[a.id] ?? { let r = AccountRecord(); context.insert(r); return r }()
        r.apply(a)
      }
    }
    let txnsBefore = Dictionary(before.txns.map { ($0.id, $0) }) { a, _ in a }
    let txnsAfter = Dictionary(after.txns.map { ($0.id, $0) }) { a, _ in a }
    let changed = after.txns.filter { txnsBefore[$0.id] != $0 }
    let gone = Set(txnsBefore.keys.filter { txnsAfter[$0] == nil })
    if !changed.isEmpty || !gone.isEmpty {
      let touched = Array(gone.union(changed.map(\.id)))
      var records = Dictionary(try context.fetch(FetchDescriptor<TransactionRecord>(predicate: #Predicate { touched.contains($0.id) })).map { ($0.id, $0) }) { a, _ in a }
      for id in gone { if let r = records.removeValue(forKey: id) { context.delete(r) } }
      for t in changed {
        let r = records[t.id] ?? { let r = TransactionRecord(); context.insert(r); return r }()
        r.apply(t)
      }
    }
    try context.save()
    reload()
    return out
  }

  // MARK: Conversations and dashboards

  public func chat(_ id: String) async throws -> Chat {
    guard let r = try chatRecord(id) else { throw APIError(status: 404, message: String(localized: "Conversación no encontrada")) }
    return Chat(r)
  }

  /// Turns are records of their own, upserted by id, so two devices adding turns merge instead of overwriting.
  public func save(chat c: Chat) async throws -> Chat {
    let c = try cleanChat(c)
    let r = try (c.id.isEmpty ? nil : chatRecord(c.id)) ?? {
      let r = ChatRecord()
      if !c.id.isEmpty { r.id = c.id }
      context.insert(r)
      return r
    }()
    r.title = c.title
    r.updatedAt = .now
    var old = Dictionary((r.turns ?? []).map { ($0.id, $0) }) { a, _ in a }
    let start = Date.now
    for (i, m) in c.messages.enumerated() {
      let t = old.removeValue(forKey: m.id) ?? {
        let t = ChatTurnRecord()
        t.id = m.id
        t.at = start.addingTimeInterval(Double(i) / 1000)
        t.chat = r
        context.insert(t)
        return t
      }()
      t.role = m.role
      t.content = m.content
      t.stepsData = m.steps.map { Data($0.stringify().utf8) }
      t.filesData = m.files.isEmpty ? nil : Data(JSONValue.array(m.files.map(\.json)).stringify().utf8)
    }
    for t in old.values { context.delete(t) }
    try context.save()
    reload()
    return Chat(r)
  }

  public func delete(chat id: String) async throws {
    if let r = try chatRecord(id) { context.delete(r) }
    try context.save()
    reload()
  }

  public func save(dashboard d: Dashboard) async throws -> Dashboard {
    let clean = cleanDashboard(Self.dashboardJSON(d))
    let id = d.id
    let r = try context.fetch(FetchDescriptor<DashboardRecord>(predicate: #Predicate { $0.id == id })).first ?? {
      let r = DashboardRecord()
      r.id = id.isEmpty ? newId() : id
      context.insert(r)
      return r
    }()
    r.title = clean.title
    r.updatedAt = .now
    var old = Dictionary((r.widgets ?? []).map { ($0.id, $0) }) { a, _ in a }
    for (i, w) in clean.widgets.enumerated() {
      let x = old.removeValue(forKey: w.id) ?? {
        let x = WidgetRecord()
        x.id = w.id
        x.dashboard = r
        context.insert(x)
        return x
      }()
      x.order = Double(i)
      x.title = w.title
      x.prompt = w.prompt
      x.body = w.body
      x.wide = w.wide ?? false
    }
    for x in old.values { context.delete(x) }
    try context.save()
    reload()
    return Dashboard(r)
  }

  public func delete(dashboard id: String) async throws {
    for r in try context.fetch(FetchDescriptor<DashboardRecord>(predicate: #Predicate { $0.id == id })) { context.delete(r) }
    try context.save()
    reload()
  }

  static func dashboardJSON(_ d: Dashboard) -> JSONValue { ["title": .string(d.title), "widgets": .array(d.widgets.map(\.json))] }

  private func chatRecord(_ id: String) throws -> ChatRecord? {
    try context.fetch(FetchDescriptor<ChatRecord>(predicate: #Predicate { $0.id == id })).first
  }

  public func hasPDF(sha256: String) -> Bool {
    ((try? context.fetchCount(FetchDescriptor<StoredPDF>(predicate: #Predicate { $0.sha256 == sha256 }))) ?? 0) > 0
  }

  public func add(pdf data: Data, fileName: String, readings: [Reading]) async throws -> [Payslip] {
    guard !readings.isEmpty else { throw APIError(status: 422, message: String(localized: "No se encontró ninguna nómina en el PDF")) }
    let sha = sha256Hex(data)
    if hasPDF(sha256: sha) { throw APIError(status: 409, message: String(localized: "Este PDF ya está subido")) }
    let todo = readings.map { ($0, sameSlip(payslips, $0)) }.filter { $0.1?.hasPdf != true }
    guard !todo.isEmpty else {
      let periods = localizedPeriods(readings.map { ($0.year, $0.month) })
      throw APIError(status: 409, message: readings.count > 1 ? String(localized: "\(periods) ya tienen PDF") : String(localized: "\(periods) ya tiene PDF"))
    }
    let file = StoredPDF()
    file.sha256 = sha
    file.fileName = fileName
    file.data = data
    context.insert(file)
    var ids: [String] = []
    let now = isoString(.now)
    for (reading, same) in todo {
      let r = try same.flatMap { try record($0.id) } ?? {
        let r = PayslipRecord()
        context.insert(r)
        return r
      }()
      r.apply(reading.payslip(id: r.id, createdAt: same?.createdAt ?? now, fileName: fileName, hasPdf: true))
      r.updatedAt = .now
      r.pdf = file
      ids.append(r.id)
    }
    try context.save()
    reload()
    return payslips.filter { ids.contains($0.id) }
  }

  /// Every stored file with the payslips it holds, for moving to a server.
  public func files() throws -> [(data: Data, fileName: String, ids: [String])] {
    try context.fetch(FetchDescriptor<StoredPDF>(sortBy: [SortDescriptor(\.id)])).compactMap { f in
      guard let data = f.data, let ps = f.payslips, !ps.isEmpty else { return nil }
      return (data, f.fileName ?? "nomina.pdf", ps.map(\.id))
    }
  }

  public func replacePDF(of id: String, pdf data: Data, fileName: String, readings: [Reading]) async throws -> Payslip {
    guard let r = try record(id), let p = payslips.first(where: { $0.id == id }) else { throw APIError(status: 404, message: String(localized: "No existe esa nómina")) }
    guard let reading = readingFor(readings, p) else {
      let found = localizedPeriods(readings.map { ($0.year, $0.month) }), mine = localizedPeriods([(p.year, p.month)])
      throw APIError(status: 422, message: found.isEmpty ? String(localized: "Este PDF es de otro periodo, no de \(mine)")
        : String(localized: "Este PDF es de \(found), no de \(mine)"))
    }
    let sha = sha256Hex(data)
    let same = try context.fetch(FetchDescriptor<StoredPDF>(predicate: #Predicate { $0.sha256 == sha }))
    if same.contains(where: { ($0.payslips ?? []).contains { $0.id != id } }) { throw APIError(status: 409, message: String(localized: "Este PDF ya está subido")) }
    let old = r.pdf
    let file = same.first ?? {
      let f = StoredPDF()
      f.sha256 = sha
      f.fileName = fileName
      f.data = data
      context.insert(f)
      return f
    }()
    r.apply(reading.payslip(id: id, createdAt: p.createdAt, fileName: fileName, hasPdf: true))
    r.updatedAt = .now
    r.pdf = file
    if let old, old !== file, (old.payslips ?? []).allSatisfy({ $0.id == id }) { context.delete(old) }
    try context.save()
    reload()
    return payslips.first { $0.id == id }!
  }

  private func record(_ id: String) throws -> PayslipRecord? {
    try context.fetch(FetchDescriptor<PayslipRecord>(predicate: #Predicate { $0.id == id })).first
  }
}

/// A file's SHA-256 in hex (the duplicate check, and the server's ETag).
/// FinanceCore's `periodsLabel` in the person's language: the month names are the app's keys (App/Shell/Localized.swift).
/// The year goes as text, since an Int would be grouped ("2,026") in some languages.
func localizedPeriods(_ ps: [(year: Int, month: Int)]) -> String {
  var seen = Set<String>()
  return ps.map { String(localized: "\(String(localized: String.LocalizationValue(MONTHS[$0.month - 1]))) \(String($0.year))") }
    .filter { seen.insert($0).inserted }.joined(separator: ", ")
}

func sha256Hex(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

extension Chat {
  init(_ r: ChatRecord) {
    let turns = (r.turns ?? []).sorted { $0.at < $1.at }.map { t in
      ChatTurn(id: t.id, role: t.role, content: t.content,
               files: t.filesData.flatMap { try? JSONValue.parse($0) }?.array?.map { f in
                 ChatFile(name: f["name"]?.string ?? "archivo", type: f["type"]?.string ?? "", url: f["url"]?.string, text: f["text"]?.string)
               } ?? [],
               steps: t.stepsData.flatMap { try? JSONValue.parse($0) })
    }
    self.init(id: r.id, title: r.title, messages: turns, updatedAt: r.updatedAt)
  }
}

extension Dashboard {
  init(_ r: DashboardRecord) {
    let ws = (r.widgets ?? []).sorted { $0.order < $1.order }.map { Widget(id: $0.id, title: $0.title, prompt: $0.prompt, body: $0.body, wide: $0.wide) }
    self.init(id: r.id, title: r.title, widgets: ws, updatedAt: isoString(r.updatedAt))
  }
}

#if DEBUG
extension DeviceStore {
  /// Every record type and field of the schema in CloudKit's development environment, with Apple's
  /// `initializeCloudKitSchema()`: one made-up record of each model, every field set, then deleted. A field CloudKit has
  /// never seen a value for (an asset, an optional always nil) exists only after this, and production can't gain it later.
  /// Run before deploying the schema (DATA_AND_SYNC.md): a signed debug build launched with `-FBInitCloudKitSchema YES`.
  public static func initializeCloudKitSchema() throws {
    guard let id = Bundle.main.bundleIdentifier,
      let model = NSManagedObjectModel.makeManagedObjectModel(for: SchemaV2.models) else { return }
    let description = NSPersistentStoreDescription(url: URL.temporaryDirectory.appending(path: "schema-\(UUID().uuidString).store"))
    description.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: "iCloud.\(id)")
    description.shouldAddStoreAsynchronously = false
    let container = NSPersistentCloudKitContainer(name: "schema", managedObjectModel: model)
    container.persistentStoreDescriptions = [description]
    // The empty store first downloads the zone's records (PDFs too); the schema request waits only 30 s behind that,
    // so wait for the download to end first.
    nonisolated(unsafe) var failure: (any Error)?
    nonisolated(unsafe) var downloaded = false
    let observer = NotificationCenter.default.addObserver(
      forName: NSPersistentCloudKitContainer.eventChangedNotification, object: container, queue: .main
    ) { note in
      guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey] as? NSPersistentCloudKitContainer.Event,
        event.endDate != nil else { return }
      print("CloudKit \(event.type == .setup ? "setup" : event.type == .import ? "import" : "export"): \(event.error.map { "\($0)" } ?? "ok")")
      if event.type == .import || event.error != nil { downloaded = true }
    }
    defer { NotificationCenter.default.removeObserver(observer) }
    container.loadPersistentStores { _, error in failure = error }
    if let failure { throw failure }
    let deadline = Date.now.addingTimeInterval(900)
    while !downloaded, Date.now < deadline { RunLoop.main.run(until: .now.addingTimeInterval(0.5)) }
    try container.initializeCloudKitSchema()
    for store in container.persistentStoreCoordinator.persistentStores { try container.persistentStoreCoordinator.remove(store) }
  }
}
#endif
