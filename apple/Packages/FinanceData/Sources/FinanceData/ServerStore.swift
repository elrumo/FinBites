import CryptoKit
import FinanceCore
import FinanceServer
import Foundation
import Network
import Observation
import SwiftData

/// Server mode (DATA_AND_SYNC.md, "Server mode"): a FinBites server is the truth, and a local SwiftData cache
/// (never synced to iCloud) keeps the last sync so the app opens and reads offline.
/// Writes go to the cache at once and to the outbox (Outbox.swift), which sends them when the server can be reached.
@MainActor @Observable
public final class ServerStore: FinanceStore {
  public private(set) var payslips: [Payslip] = []
  public private(set) var profiles: [TaxProfile] = []
  public internal(set) var cards: [Card]?
  public private(set) var memories: [Memory] = []
  public internal(set) var chats: [ChatSummary] = []
  public internal(set) var dashboards: [Dashboard] = []
  public private(set) var accounts: [Account] = []
  public private(set) var transactions: [Txn] = []
  public internal(set) var status: SyncStatus = .idle
  /// Payslips edited here and on another device: the server's copy, by id. The cache keeps this device's.
  public internal(set) var conflicts: [String: Payslip] = [:]
  public private(set) var lastSync: Date?
  public private(set) var user: ServerUser

  public let client: APIClient
  public let container: ModelContainer
  /// Called on any 401 (password changed elsewhere, session revoked): show the sign-in sheet. The cache stays.
  @ObservationIgnored public var onUnauthorized: (@MainActor () -> Void)?

  var context: ModelContext { container.mainContext }
  /// `since`, cards, memories and the user, next to the store (`<name>.meta.json`); nil in memory.
  @ObservationIgnored let meta: URL?
  @ObservationIgnored private var since: String?
  @ObservationIgnored private var running: Task<Void, Never>?
  @ObservationIgnored var outbox: [OutboxOp] = []
  /// Ops the server refused, by `seq`, for the write that queued them.
  @ObservationIgnored var rejections: [Int: APIError] = [:]
  /// `local-…` ids of objects made offline → the server's, once their POST answered.
  @ObservationIgnored var aliases: [String: String] = [:]
  @ObservationIgnored var flushing: Task<Void, Never>?
  /// A refused write: the next sync is a full one, to get the server's copy back (an incremental one wouldn't resend it).
  @ObservationIgnored var needsFullSync = false
  @ObservationIgnored private var monitor: NWPathMonitor?
  /// Statements and broker PDFs to import once the server is reachable (UploadQueue.swift).
  public internal(set) var uploads: [PendingUpload] = []
  @ObservationIgnored var sendingUploads = false
  /// What became of a queued upload, for the app to say: the text, and whether it failed.
  @ObservationIgnored public var onUploaded: (@MainActor (String, Bool) -> Void)?

  /// One cache per server account: `Application Support/financeBites/servers/<sha256(baseURL + userId)>.store`.
  public static func cacheURL(base: URL, userId: String) -> URL {
    let hash = SHA256.hash(data: Data((base.absoluteString + userId).utf8)).map { String(format: "%02x", $0) }.joined()
    return URL.applicationSupportDirectory.appending(path: "financeBites/servers/\(hash).store")
  }

  /// `cache` nil keeps everything in memory (tests, previews).
  public init(client: APIClient, user: ServerUser, cache: URL?) {
    self.client = client
    self.user = user
    let schema = currentSchema
    var status = SyncStatus.idle
    var container: ModelContainer
    if let cache {
      let dir = cache.deletingLastPathComponent()
      try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      #if os(iOS)
      try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: dir.path)
      #endif
      meta = cache.deletingPathExtension().appendingPathExtension("meta.json")
      do {
        container = try ModelContainer(for: schema, migrationPlan: FinanceMigrations.self, configurations: ModelConfiguration("server", schema: schema, url: cache, cloudKitDatabase: .none))
      } catch {
        // The cache is only a copy: run on an empty one, and the next sync fills it.
        container = try! ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        status = .error(String(localized: "No se pudo abrir la copia local: \(error.localizedDescription)"))
      }
    } else {
      meta = nil
      container = try! ModelContainer(for: schema, configurations: ModelConfiguration(UUID().uuidString, schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }
    self.container = container
    self.status = status
    readMeta()
    reload()
    if cache != nil {
      // Back online: send what's queued and pull.
      let monitor = NWPathMonitor()
      monitor.pathUpdateHandler = { [weak self] path in
        guard path.status == .satisfied else { return }
        Task { @MainActor in if let self, !self.outbox.isEmpty || !self.uploads.isEmpty { await self.refresh() } }
      }
      monitor.start(queue: .main)
      self.monitor = monitor
    }
  }

  public var pending: Int { outbox.count + uploads.count }

  // MARK: Reading

  /// The cache again. Each list is set only when it changed (DeviceStore.reload): a sync with nothing new re-renders
  /// nothing.
  func reload() {
    let records = (try? context.fetch(FetchDescriptor<PayslipRecord>())) ?? []
    let payslips = stableSorted(records.map(Payslip.init), by: byPeriod)
    if payslips != self.payslips { self.payslips = payslips }
    let stored = (try? context.fetch(FetchDescriptor<TaxProfileRecord>(sortBy: [SortDescriptor(\.year)]))) ?? []
    let profiles = stored.compactMap(TaxProfile.init)
    if profiles != self.profiles { self.profiles = profiles }
    let accounts = ((try? context.fetch(FetchDescriptor<AccountRecord>(sortBy: [SortDescriptor(\.id)]))) ?? []).compactMap(\.account)
    if accounts != self.accounts { self.accounts = accounts }
    let transactions = ((try? context.fetch(FetchDescriptor<TransactionRecord>())) ?? []).compactMap(\.txn).sorted(by: newestFirst)
    if transactions != self.transactions { self.transactions = transactions }
  }

  private func readMeta() {
    guard let meta, let data = try? Data(contentsOf: meta), let j = try? JSONValue.parse(data) else { return }
    since = j["since"]?.string
    cards = j["cards"].flatMap { $0.isNull ? nil : cleanCards($0) }
    memories = cleanMemories(j["memories"])
    lastSync = j["lastSync"]?.string.flatMap(parseISODate)
    chats = Self.summaries(j["chats"])
    dashboards = (j["dashboards"]?.array ?? []).map(Self.dashboard)
    if let u = j["user"], u["objectId"]?.string == user.objectId { user = ServerUser(u) }
    outbox = (j["outbox"]?.array ?? []).compactMap(OutboxOp.init)
    uploads = (j["uploads"]?.array ?? []).compactMap(PendingUpload.init)
    for (id, v) in j["conflicts"]?.object ?? JSONObject() {
      if let p = try? JSONDecoder().decode(Payslip.self, from: Data(v.stringify().utf8)) { conflicts[id] = p }
    }
  }

  /// Applies one memory change (guardar_memoria on this device's AI) and replaces the list on the server
  /// (`PUT /memories`). Not queued: offline it throws, and the assistant says it couldn't save it.
  public func change(memory c: MemoryChange) async throws -> [Memory] {
    let out = try await call { try await client.send("PUT", "memories", json: .array(mergeMemory(memories, c).map(\.json))) }
    memories = cleanMemories(out)
    writeMeta()
    return memories
  }

  func writeMeta() {
    guard let meta else { return }
    let j: JSONValue = [
      "since": since.map(JSONValue.string), "cards": cards.map { .array($0.map(\.json)) } ?? .null,
      "memories": .array(memories.map(\.json)), "lastSync": lastSync.map { .string(isoString($0)) },
      "chats": .array(chats.map { ["id": .string($0.id), "title": .string($0.title), "updatedAt": .string(isoString($0.updatedAt))] }),
      "dashboards": .array(dashboards.map { d in ["id": .string(d.id), "title": .string(d.title), "widgets": .array(d.widgets.map(\.json)), "updatedAt": d.updatedAt.map(JSONValue.string)] }),
      "user": ["objectId": .string(user.objectId), "email": .string(user.email), "username": .string(user.username), "name": .string(user.name)],
      "outbox": .array(outbox.map(\.json)),
      "uploads": .array(uploads.map(\.json)),
      "conflicts": .object(JSONObject(conflicts.map { ($0.key, $0.value.json) })),
    ]
    try? Data(j.stringify().utf8).write(to: meta, options: .atomic)
  }

  // MARK: Sync

  /// `GET sync?since=` applied in one transaction (SERVER_API.md, "Sync"). Overlapping calls share one run.
  public func refresh() async {
    if let running { return await running.value }
    let task = Task { await sync() }
    running = task
    await task.value
    running = nil
  }

  private func sync() async {
    await flush()
    await sendUploads()
    if !outbox.isEmpty { return } // offline, or signed out: `flush` set the status
    if needsFullSync { since = nil; needsFullSync = false }
    status = .syncing
    do {
      let j = try await call { try await client.sync(since: since) }
      try apply(j)
      lastSync = .now
      status = .idle
      writeMeta()
    } catch let e as APIError {
      if e == .offline { status = .offline(pending: 0) } else if !e.isUnauthorized { status = .error(e.message) }
    } catch {
      status = .error(error.localizedDescription)
    }
  }

  /// One sync answer into the cache. Not private: tests feed it directly.
  func apply(_ j: JSONValue) throws {
    if j["user"]?["objectId"] != nil { user = ServerUser(j["user"]) }
    // 1. Upserts. The server's copy wins, except over an edit still queued or in conflict.
    let queued = Set(outbox.map(\.target))
    for v in j["payslips"]?["changed"]?.array ?? [] {
      let p = try JSONDecoder().decode(Payslip.self, from: Data(v.stringify().utf8))
      if conflicts[p.id] != nil { conflicts[p.id] = p } else if !queued.contains(p.id) { upsert(p) }
    }
    // 2. Everything the server has now: what's not listed was deleted elsewhere.
    if let ids = j["payslips"]?["ids"]?.array {
      let keep = Set(ids.compactMap(\.string))
      for r in try context.fetch(FetchDescriptor<PayslipRecord>()) where !keep.contains(r.id) { drop(r); conflicts[r.id] = nil }
    }
    // 3. Dashboards upserted and pruned like payslips; chats as the whole list without turns (fetched when opened).
    // ponytail: dashboards and the chat list live in the meta file, not SwiftData; fine for dozens, not thousands.
    for v in j["dashboards"]?["changed"]?.array ?? [] {
      let d = Self.dashboard(v)
      if !queued.contains(d.id) { dashboards = [d] + dashboards.filter { $0.id != d.id } }
    }
    if let ids = j["dashboards"]?["ids"]?.array {
      let keep = Set(ids.compactMap(\.string))
      dashboards.removeAll { !keep.contains($0.id) && !$0.id.hasPrefix("local-") }
    }
    dashboards.sort { ($0.updatedAt ?? "") > ($1.updatedAt ?? "") }
    if let c = j["chats"] {
      chats = (Self.summaries(c) + chats.filter { $0.id.hasPrefix("local-") }).sorted { $0.updatedAt > $1.updatedAt }
    }
    // 4. Renta: every profile, whole.
    if let renta = j["renta"] {
      for r in try context.fetch(FetchDescriptor<TaxProfileRecord>()) { context.delete(r) }
      for p in cleanProfiles(renta) {
        let r = TaxProfileRecord()
        r.apply(p)
        context.insert(r)
      }
    }
    // 7. Accounts, whole: one no longer listed goes with its movements.
    if let list = j["accounts"]?.array {
      let accounts: [Account] = list.compactMap { try? decodeJSON($0) }
      let keep = Set(accounts.map(\.id))
      var records = Dictionary(try context.fetch(FetchDescriptor<AccountRecord>()).map { ($0.id, $0) }) { a, _ in a }
      for (id, r) in records where !keep.contains(id) { context.delete(r); records[id] = nil }
      for a in accounts { (records[a.id] ?? { let r = AccountRecord(); context.insert(r); return r }()).apply(a) }
      for t in try context.fetch(FetchDescriptor<TransactionRecord>()) where !keep.contains(t.account) { context.delete(t) }
    }
    // 8. Movements: the changed ones upserted; from `window` on, the ones not in `ids` were deleted. A full sync has
    // every movement in `changed`, so it replaces them all.
    if let tx = j["transactions"] {
      let changed: [Txn] = (tx["changed"]?.array ?? []).compactMap { try? decodeJSON($0) }
      let ids = Set(changed.map(\.id)), idList = Array(ids)
      if j["full"]?.bool == true {
        for r in try context.fetch(FetchDescriptor<TransactionRecord>()) where !ids.contains(r.id) { context.delete(r) }
      } else if let window = tx["window"]?.string, let listed = tx["ids"]?.array {
        let keep = ids.union(listed.compactMap(\.string))
        for r in try context.fetch(FetchDescriptor<TransactionRecord>(predicate: #Predicate { $0.bookingDate >= window })) where !keep.contains(r.id) {
          context.delete(r)
        }
      }
      var records = Dictionary(try context.fetch(FetchDescriptor<TransactionRecord>(predicate: #Predicate { idList.contains($0.id) })).map { ($0.id, $0) }) { a, _ in a }
      for t in changed {
        let r = records[t.id] ?? { let r = TransactionRecord(); context.insert(r); records[t.id] = r; return r }()
        r.apply(t)
      }
    }
    // ponytail: `holdings` and `snapshots` aren't kept: Inversiones asks the server each time it opens.
    // 5–6. Cards (null = the defaults) and memories, whole.
    if let c = j["cards"] { cards = c.isNull ? nil : cleanCards(c) }
    if let m = j["memories"] { memories = cleanMemories(m) }
    try context.save()
    // 7. The next `since`, only once it's all stored.
    if let t = j["serverTime"]?.string { since = t }
    reload()
  }

  /// A payslip as the server has it. Its PDF is a record without data (the file is fetched on demand); a new version
  /// of the payslip forgets the file's ETag, in case the PDF was replaced.
  func upsert(_ p: Payslip) {
    let r = (try? record(p.id)) ?? {
      let r = PayslipRecord()
      context.insert(r)
      return r
    }()
    let changed = p.updatedAt.flatMap(parseISODate) != r.updatedAt
    r.apply(p)
    if p.hasPdf == true {
      let pdf = r.pdf ?? {
        let f = StoredPDF()
        f.id = "pdf-\(p.id)"
        context.insert(f)
        r.pdf = f
        return f
      }()
      pdf.fileName = p.fileName
      if changed { pdf.sha256 = "" }
    } else if let pdf = r.pdf {
      context.delete(pdf)
      r.pdf = nil
    }
  }

  private func drop(_ r: PayslipRecord) {
    if let pdf = r.pdf {
      if !pdf.sha256.isEmpty { try? FileManager.default.removeItem(at: Self.pdfFile(pdf.sha256)) }
      context.delete(pdf)
    }
    context.delete(r)
  }

  // MARK: FinanceStore

  public func importJSON(_ data: Data) async throws -> (imported: Int, skipped: Int) {
    guard let body = try? JSONValue.parse(data), body.array != nil || body["years"] != nil else {
      throw FinanceError(String(localized: "No hay nóminas en el JSON"))
    }
    let j = try await call { try await client.send("POST", "payslips/import", json: body) }
    await refresh()
    return (Int(j["imported"]?.number ?? 0), Int(j["skipped"]?.number ?? 0))
  }

  /// `PUT payslips/:id` on the version it was edited from. 409 (changed elsewhere) comes back as an `APIError` whose
  /// `data.current` is the server's copy; the side-by-side choice is M8.
  public func update(_ p: Payslip) async throws {
    guard case .object(var body) = p.json else { return }
    body["baseUpdatedAt"] = p.updatedAt.map(JSONValue.string)
    upsert(p)
    try context.save()
    reload()
    try await enqueue(.updatePayslip, p.id, .object(body))
  }

  public func delete(payslip id: String) async throws {
    if let r = try record(id) { drop(r) }
    conflicts[id] = nil
    outbox.removeAll { $0.target == id && $0.kind == .updatePayslip && $0.seq != outbox.first?.seq }
    try context.save()
    reload()
    try await enqueue(.deletePayslip, id, nil)
  }

  /// The PDF, from `Caches/pdf/<sha256>.pdf` when its ETag is known and the file is still there, else downloaded.
  public func pdf(for id: String) async throws -> URL? {
    guard let r = try record(id), let pdf = r.pdf else { return nil }
    if !pdf.sha256.isEmpty, FileManager.default.fileExists(atPath: Self.pdfFile(pdf.sha256).path) { return Self.pdfFile(pdf.sha256) }
    let (data, etag) = try await call { try await client.download("payslips/\(id)/pdf", ifNoneMatch: pdf.sha256.isEmpty ? nil : "\"\(pdf.sha256)\"") }
    let sha = etag.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"W/")) }.flatMap { $0.isEmpty ? nil : $0 } ?? id
    let url = Self.pdfFile(sha)
    if let data {
      try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    pdf.sha256 = sha
    try context.save()
    return url
  }

  static func pdfFile(_ name: String) -> URL { URL.cachesDirectory.appending(path: "pdf/\(name).pdf") }

  public func save(profile: TaxProfile) async throws {
    store(profile: profile)
    try await enqueue(.putRenta, String(profile.year), profile.json)
  }

  func store(profile p: TaxProfile) {
    let year = p.year
    for r in (try? context.fetch(FetchDescriptor<TaxProfileRecord>(predicate: #Predicate { $0.year == year }))) ?? [] { context.delete(r) }
    let r = TaxProfileRecord()
    r.apply(p)
    context.insert(r)
    try? context.save()
    reload()
  }

  public func save(cards: [Card]?) async throws {
    self.cards = cards
    writeMeta()
    try await enqueue(.putCards, "cards", ["cards": cards.map { .array($0.map(\.json)) } ?? .null])
  }

  /// This device's copy only: the account and its data stay on the server.
  public func eraseAll() async throws {
    for r in try context.fetch(FetchDescriptor<PayslipRecord>()) { drop(r) }
    for r in try context.fetch(FetchDescriptor<StoredPDF>()) { context.delete(r) }
    for r in try context.fetch(FetchDescriptor<TaxProfileRecord>()) { context.delete(r) }
    for r in try context.fetch(FetchDescriptor<ChatRecord>()) { context.delete(r) }
    for r in try context.fetch(FetchDescriptor<DashboardRecord>()) { context.delete(r) }
    for r in try context.fetch(FetchDescriptor<AccountRecord>()) { context.delete(r) }
    for r in try context.fetch(FetchDescriptor<TransactionRecord>()) { context.delete(r) }
    try context.save()
    since = nil
    cards = nil
    memories = []
    chats = []
    dashboards = []
    outbox = []
    conflicts = [:]
    lastSync = nil
    if let meta { try? FileManager.default.removeItem(at: meta) }
    reload()
  }

  // MARK: Uploads

  /// `POST payslips` with the readings made on this device; the server checks them again and stores the PDF once.
  public func add(pdf data: Data, fileName: String, readings: [Reading]) async throws -> [Payslip] {
    let body = JSONValue.array(readings.map(\.json)).stringify()
    let j = try await call { try await client.upload("POST", "payslips", fields: [("readings", body)], files: [("file", fileName, "application/pdf", data)]) }
    return try stored(j)
  }

  /// `PUT payslips/:id/pdf` with this device's readings.
  public func replacePDF(of id: String, pdf data: Data, fileName: String, readings: [Reading]) async throws -> Payslip {
    let body = JSONValue.array(readings.map(\.json)).stringify()
    let j = try await call { try await client.upload("PUT", "payslips/\(id)/pdf", fields: [("readings", body)], files: [("file", fileName, "application/pdf", data)]) }
    return try stored(j)[0]
  }

  /// `POST payslips`, or `PUT payslips/:id/pdf` with `replacing`, without readings: the server's AI reads it. `step`
  /// gets each progress event (SSE `step`).
  public func upload(pdf data: Data, fileName: String, replacing id: String? = nil, model: String? = nil,
                     step: @escaping @Sendable (JSONValue) -> Void) async throws -> [Payslip] {
    let events = try await call {
      try await client.stream(id == nil ? "POST" : "PUT", id.map { "payslips/\($0)/pdf" } ?? "payslips",
                              multipart: (fields: model.map { [("model", $0)] } ?? [], files: [("file", fileName, "application/pdf", data)]))
    }
    var progress = JSONValue.object(JSONObject())
    for try await e in events {
      switch e.type {
      case "step":
        // Each event patches the previous one.
        if case .object(var o) = progress, let patch = e.data.object { for (k, v) in patch { o[k] = v }; progress = .object(o) }
        step(progress)
      case "result": return try stored(e.data)
      case "error":
        let status = Int(e.data["statusCode"]?.number ?? 502)
        if status == 401 { status_signedOut() }
        throw APIError(status: status, message: e.data["message"]?.string.map(ServerMessages.localized) ?? String(localized: "No se pudo leer el PDF"), data: e.data["data"])
      default: continue
      }
    }
    throw APIError(status: 502, message: String(localized: "El servidor cortó la lectura antes de terminar"))
  }

  /// `POST payslips/:id/reparse`: the server's AI reads its PDF again.
  public func reparse(_ id: String, model: String? = nil) async throws {
    let j = try await call { try await client.send("POST", "payslips/\(id)/reparse", json: ["model": model.map(JSONValue.string)]) }
    upsert(try JSONDecoder().decode(Payslip.self, from: Data(j.stringify().utf8)))
    try context.save()
    reload()
  }

  /// The payslips an upload stored, now in the cache too.
  private func stored(_ j: JSONValue) throws -> [Payslip] {
    let ps = try JSONDecoder().decode([Payslip].self, from: Data((j.array != nil ? j : .array([j])).stringify().utf8))
    for p in ps { upsert(p) }
    try context.save()
    reload()
    return ps
  }

  private func status_signedOut() {
    status = .signedOut
    onUnauthorized?()
  }

  // MARK: Conversations and dashboards

  static func summaries(_ v: JSONValue?) -> [ChatSummary] {
    (v?.array ?? []).compactMap { c in
      guard let id = c["id"]?.string else { return nil }
      return ChatSummary(id: id, title: c["title"]?.string ?? "Conversación", updatedAt: c["updatedAt"]?.string.flatMap(parseISODate) ?? .distantPast)
    }
  }

  static func dashboard(_ v: JSONValue) -> Dashboard {
    let c = cleanDashboard(v)
    return Dashboard(id: v["id"]?.string ?? "", title: c.title, widgets: c.widgets, updatedAt: v["updatedAt"]?.string)
  }

  /// `GET chats/:id`. ponytail: not cached, so a conversation opens only online.
  public func chat(_ id: String) async throws -> Chat {
    let id = aliases[id] ?? id
    // Saved offline and not sent yet: the queued copy.
    let queued = outbox.last { $0.kind == .putChat && $0.target == id }?.body
    let j = if let queued { queued } else { try await call { try await client.send("GET", "chats/\(id)") } }
    let turns = (j["messages"]?.array ?? []).map { m in
      ChatTurn(role: m["role"]?.string ?? "user", content: m["content"]?.string ?? "",
               files: (m["files"]?.array ?? []).map { f in ChatFile(name: f["name"]?.string ?? "archivo", type: f["type"]?.string ?? "", url: f["url"]?.string, text: f["text"]?.string) },
               steps: m["steps"])
    }
    return Chat(id: id, title: j["title"]?.string ?? "", messages: turns, updatedAt: j["updatedAt"]?.string.flatMap(parseISODate))
  }

  public func save(chat c: Chat) async throws -> Chat {
    var c = try cleanChat(c)
    c.id = c.id.isEmpty ? "local-\(UUID().uuidString)" : aliases[c.id] ?? c.id
    let known = chats.first { $0.id == c.id }
    let body: JSONValue = ["title": .string(c.title), "messages": .array(c.messages.map(\.json)),
                           "baseUpdatedAt": c.id.hasPrefix("local-") ? nil : known.map { .string(isoString($0.updatedAt)) }]
    // The list shows it at once; its `updatedAt` stays the server's until the PUT answers.
    chats = [ChatSummary(id: c.id, title: c.title, updatedAt: known?.updatedAt ?? .now)] + chats.filter { $0.id != c.id }
    let local = c.id
    try await enqueue(.putChat, c.id, body)
    c.id = aliases[local] ?? local
    c.updatedAt = chats.first { $0.id == c.id }?.updatedAt
    return c
  }

  public func delete(chat id: String) async throws {
    let id = aliases[id] ?? id
    chats.removeAll { $0.id == id }
    outbox.removeAll { $0.target == id && $0.seq != outbox.first?.seq }
    writeMeta()
    if !id.hasPrefix("local-") { try await enqueue(.deleteChat, id, nil) }
  }

  public func save(dashboard d: Dashboard) async throws -> Dashboard {
    let id = aliases[d.id] ?? d.id
    let known = dashboards.first { $0.id == id }
    let target = known == nil ? "local-\(UUID().uuidString)" : id
    let body: JSONValue = ["title": .string(d.title), "widgets": .array(d.widgets.map(\.json)),
                           "baseUpdatedAt": target.hasPrefix("local-") ? nil : known?.updatedAt.map(JSONValue.string)]
    let c = cleanDashboard(body)
    dashboards = [Dashboard(id: target, title: c.title, widgets: c.widgets, updatedAt: known?.updatedAt)] + dashboards.filter { $0.id != target }
    try await enqueue(.putDashboard, target, body)
    let now = aliases[target] ?? target
    return dashboards.first { $0.id == now } ?? Dashboard(id: now, title: c.title, widgets: c.widgets, updatedAt: nil)
  }

  public func delete(dashboard id: String) async throws {
    let id = aliases[id] ?? id
    dashboards.removeAll { $0.id == id }
    outbox.removeAll { $0.target == id && $0.seq != outbox.first?.seq }
    writeMeta()
    if !id.hasPrefix("local-") { try await enqueue(.deleteDashboard, id, nil) }
  }

  // MARK: Accounts and movements (the web's own routes, with the bearer token; online only)

  public func save(account body: JSONValue, id: String?) async throws -> Account {
    let j = try await web(id == nil ? "POST" : "PUT", id.map { "/api/accounts/\($0)" } ?? "/api/accounts", json: body)
    await refresh()
    return try decodeJSON(j)
  }

  public func delete(account id: String) async throws {
    try await web("DELETE", "/api/accounts/\(id)")
    await refresh()
  }

  public func edit(transactions ids: [String], _ body: JSONValue) async throws -> JSONValue {
    guard case .object(var o) = body else { throw FinanceError(String(localized: "Nada que cambiar")) }
    o["ids"] = .array(ids.map(JSONValue.string))
    let j = try await web("PUT", "/api/transactions", json: .object(o))
    await refresh()
    return j
  }

  public func previewImport(_ r: ImportRequest) async throws -> ImportPreview { ImportPreview(try await upload("/api/imports/preview", r)) }

  public func commitImport(_ r: ImportRequest) async throws -> ImportResult {
    let out = ImportResult(try await upload("/api/imports/commit", r))
    await refresh()
    return out
  }

  public func backwardsImports() async throws -> [BackwardsImport] { try decodeJSON(try await web("GET", "/api/imports/backwards")) }

  /// 500 at a time, the most the server takes at once; it files everything again after each.
  public func flip(transactions ids: [String]) async throws -> Int {
    var n = 0
    for i in stride(from: 0, to: ids.count, by: 500) {
      let j = try await web("POST", "/api/transactions/flip", json: ["ids": .array(ids[i..<min(i + 500, ids.count)].map(JSONValue.string))])
      n += Int(j["flipped"]?.number ?? 0)
    }
    await refresh()
    return n
  }

  private func upload(_ path: String, _ r: ImportRequest) async throws -> JSONValue {
    let type = r.data.starts(with: Data("%PDF-".utf8)) ? "application/pdf" : "application/octet-stream"
    return try await web(upload: path, fields: r.fields, files: [("file", r.fileName, type, r.data)])
  }

  /// A multipart `POST` to one of the web's routes (a broker's PDFs for Inversiones).
  public func web(upload path: String, fields: [(String, String)] = [], files: [(String, String, String, Data)]) async throws -> JSONValue {
    try await call { try await client.upload("POST", path, fields: fields, files: files) }
  }

  /// One of the web's routes (`/api/accounts`, `/api/analysis`, `/api/investments`, `/api/banking/…`): the live
  /// screens (net worth with rates, bank connections, Análisis, Inversiones) ask the server each time they open.
  @discardableResult
  public func web(_ method: String, _ path: String, json: JSONValue? = nil) async throws -> JSONValue {
    try await call { try await client.send(method, path, json: json) }
  }

  // MARK: Plumbing

  /// A server call; a 401 signs the user out of this store (the cache stays readable) and tells the app.
  func call<T>(_ op: () async throws -> T) async throws -> T {
    do {
      return try await op()
    } catch let e as APIError where e.isUnauthorized {
      status = .signedOut
      onUnauthorized?()
      throw e
    }
  }

  private func record(_ id: String) throws -> PayslipRecord? {
    try context.fetch(FetchDescriptor<PayslipRecord>(predicate: #Predicate { $0.id == id })).first
  }
}
