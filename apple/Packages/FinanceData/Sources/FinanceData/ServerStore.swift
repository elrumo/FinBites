import CryptoKit
import FinanceCore
import FinanceServer
import Foundation
import Observation
import SwiftData

/// Server mode (DATA_AND_SYNC.md, "Server mode"): a financeBites server is the truth, and a local SwiftData cache
/// (never synced to iCloud) keeps the last sync so the app opens and reads offline.
/// ponytail: no outbox yet; writes go straight to the server and fail offline. The outbox and conflict UI are M8.
@MainActor @Observable
public final class ServerStore: FinanceStore {
  public private(set) var payslips: [Payslip] = []
  public private(set) var profiles: [TaxProfile] = []
  public private(set) var cards: [Card]?
  public private(set) var memories: [Memory] = []
  public private(set) var chats: [ChatSummary] = []
  public private(set) var dashboards: [Dashboard] = []
  public private(set) var status: SyncStatus = .idle
  public private(set) var lastSync: Date?
  public private(set) var user: ServerUser

  public let client: APIClient
  public let container: ModelContainer
  /// Called on any 401 (password changed elsewhere, session revoked): show the sign-in sheet. The cache stays.
  @ObservationIgnored public var onUnauthorized: (@MainActor () -> Void)?

  var context: ModelContext { container.mainContext }
  /// `since`, cards, memories and the user, next to the store (`<name>.meta.json`); nil in memory.
  @ObservationIgnored private let meta: URL?
  @ObservationIgnored private var since: String?
  @ObservationIgnored private var running: Task<Void, Never>?

  /// One cache per server account: `Application Support/financeBites/servers/<sha256(baseURL + userId)>.store`.
  public static func cacheURL(base: URL, userId: String) -> URL {
    let hash = SHA256.hash(data: Data((base.absoluteString + userId).utf8)).map { String(format: "%02x", $0) }.joined()
    return URL.applicationSupportDirectory.appending(path: "financeBites/servers/\(hash).store")
  }

  /// `cache` nil keeps everything in memory (tests, previews).
  public init(client: APIClient, user: ServerUser, cache: URL?) {
    self.client = client
    self.user = user
    let schema = Schema(versionedSchema: SchemaV1.self)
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
        container = try ModelContainer(for: schema, configurations: ModelConfiguration("server", schema: schema, url: cache, cloudKitDatabase: .none))
      } catch {
        // The cache is only a copy: run on an empty one, and the next sync fills it.
        container = try! ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        status = .error("No se pudo abrir la copia local: \(error.localizedDescription)")
      }
    } else {
      meta = nil
      container = try! ModelContainer(for: schema, configurations: ModelConfiguration(UUID().uuidString, schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }
    self.container = container
    self.status = status
    readMeta()
    reload()
  }

  // MARK: Reading

  func reload() {
    let records = (try? context.fetch(FetchDescriptor<PayslipRecord>())) ?? []
    payslips = stableSorted(records.map(Payslip.init), by: byPeriod)
    let stored = (try? context.fetch(FetchDescriptor<TaxProfileRecord>(sortBy: [SortDescriptor(\.year)]))) ?? []
    profiles = stored.compactMap(TaxProfile.init)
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
  }

  private func writeMeta() {
    guard let meta else { return }
    let j: JSONValue = [
      "since": since.map(JSONValue.string), "cards": cards.map { .array($0.map(\.json)) } ?? .null,
      "memories": .array(memories.map(\.json)), "lastSync": lastSync.map { .string(isoString($0)) },
      "chats": .array(chats.map { ["id": .string($0.id), "title": .string($0.title), "updatedAt": .string(isoString($0.updatedAt))] }),
      "dashboards": .array(dashboards.map { d in ["id": .string(d.id), "title": .string(d.title), "widgets": .array(d.widgets.map(\.json)), "updatedAt": d.updatedAt.map(JSONValue.string)] }),
      "user": ["objectId": .string(user.objectId), "email": .string(user.email), "username": .string(user.username), "name": .string(user.name)],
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
    // 1. Upserts. The server's copy wins (no outbox yet).
    for v in j["payslips"]?["changed"]?.array ?? [] {
      let p = try JSONDecoder().decode(Payslip.self, from: Data(v.stringify().utf8))
      upsert(p)
    }
    // 2. Everything the server has now: what's not listed was deleted elsewhere.
    if let ids = j["payslips"]?["ids"]?.array {
      let keep = Set(ids.compactMap(\.string))
      for r in try context.fetch(FetchDescriptor<PayslipRecord>()) where !keep.contains(r.id) { drop(r) }
    }
    // 3. Dashboards upserted and pruned like payslips; chats as the whole list without turns (fetched when opened).
    // ponytail: dashboards and the chat list live in the meta file, not SwiftData; fine for dozens, not thousands.
    for v in j["dashboards"]?["changed"]?.array ?? [] {
      let d = Self.dashboard(v)
      dashboards = [d] + dashboards.filter { $0.id != d.id }
    }
    if let ids = j["dashboards"]?["ids"]?.array {
      let keep = Set(ids.compactMap(\.string))
      dashboards.removeAll { !keep.contains($0.id) }
    }
    dashboards.sort { ($0.updatedAt ?? "") > ($1.updatedAt ?? "") }
    if let c = j["chats"] { chats = Self.summaries(c) }
    // 4. Renta: every profile, whole.
    if let renta = j["renta"] {
      for r in try context.fetch(FetchDescriptor<TaxProfileRecord>()) { context.delete(r) }
      for p in cleanProfiles(renta) {
        let r = TaxProfileRecord()
        r.apply(p)
        context.insert(r)
      }
    }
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
  private func upsert(_ p: Payslip) {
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
      throw FinanceError("No hay nóminas en el JSON")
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
    let j = try await call { try await client.send("PUT", "payslips/\(p.id)", json: .object(body)) }
    upsert(try JSONDecoder().decode(Payslip.self, from: Data(j.stringify().utf8)))
    try context.save()
    reload()
  }

  public func delete(payslip id: String) async throws {
    do {
      try await call { try await client.send("DELETE", "payslips/\(id)") }
    } catch let e as APIError where e.status == 404 {
      // Already gone on the server.
    }
    if let r = try record(id) { drop(r) }
    try context.save()
    reload()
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
    let j = try await call { try await client.send("PUT", "renta/\(profile.year)", json: profile.json) }
    let p = try cleanProfile(j)
    let year = p.year
    for r in try context.fetch(FetchDescriptor<TaxProfileRecord>(predicate: #Predicate { $0.year == year })) { context.delete(r) }
    let r = TaxProfileRecord()
    r.apply(p)
    context.insert(r)
    try context.save()
    reload()
  }

  public func save(cards: [Card]?) async throws {
    let j = try await call { try await client.send("PUT", "cards", json: ["cards": cards.map { .array($0.map(\.json)) } ?? .null]) }
    self.cards = j["cards"].flatMap { $0.isNull ? nil : cleanCards($0) }
    writeMeta()
  }

  /// This device's copy only: the account and its data stay on the server.
  public func eraseAll() async throws {
    for r in try context.fetch(FetchDescriptor<PayslipRecord>()) { drop(r) }
    for r in try context.fetch(FetchDescriptor<StoredPDF>()) { context.delete(r) }
    for r in try context.fetch(FetchDescriptor<TaxProfileRecord>()) { context.delete(r) }
    for r in try context.fetch(FetchDescriptor<ChatRecord>()) { context.delete(r) }
    for r in try context.fetch(FetchDescriptor<DashboardRecord>()) { context.delete(r) }
    try context.save()
    since = nil
    cards = nil
    memories = []
    chats = []
    dashboards = []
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
        throw APIError(status: status, message: e.data["message"]?.string ?? "No se pudo leer el PDF", data: e.data["data"])
      default: continue
      }
    }
    throw APIError(status: 502, message: "El servidor cortó la lectura antes de terminar")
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
    let j = try await call { try await client.send("GET", "chats/\(id)") }
    let turns = (j["messages"]?.array ?? []).map { m in
      ChatTurn(role: m["role"]?.string ?? "user", content: m["content"]?.string ?? "",
               files: (m["files"]?.array ?? []).map { f in ChatFile(name: f["name"]?.string ?? "archivo", type: f["type"]?.string ?? "", url: f["url"]?.string, text: f["text"]?.string) },
               steps: m["steps"])
    }
    return Chat(id: id, title: j["title"]?.string ?? "", messages: turns, updatedAt: j["updatedAt"]?.string.flatMap(parseISODate))
  }

  public func save(chat c: Chat) async throws -> Chat {
    var c = try cleanChat(c)
    let body: JSONValue = ["title": .string(c.title), "messages": .array(c.messages.map(\.json)),
                           "baseUpdatedAt": c.id.isEmpty ? nil : c.updatedAt.map { .string(isoString($0)) }]
    let j = try await call { try await c.id.isEmpty ? client.send("POST", "chats", json: body) : client.send("PUT", "chats/\(c.id)", json: body) }
    c.id = j["id"]?.string ?? c.id
    c.updatedAt = j["updatedAt"]?.string.flatMap(parseISODate) ?? .now
    chats = [ChatSummary(id: c.id, title: c.title, updatedAt: c.updatedAt!)] + chats.filter { $0.id != c.id }
    writeMeta()
    return c
  }

  public func delete(chat id: String) async throws {
    do { try await call { _ = try await client.send("DELETE", "chats/\(id)") } } catch let e as APIError where e.status == 404 {}
    chats.removeAll { $0.id == id }
    writeMeta()
  }

  public func save(dashboard d: Dashboard) async throws -> Dashboard {
    let known = dashboards.first { $0.id == d.id }
    let body: JSONValue = ["title": .string(d.title), "widgets": .array(d.widgets.map(\.json)),
                           "baseUpdatedAt": known?.updatedAt.map(JSONValue.string)]
    let j = try await call { try await known == nil ? client.send("POST", "dashboards", json: body) : client.send("PUT", "dashboards/\(d.id)", json: body) }
    let c = cleanDashboard(body)
    let next = Dashboard(id: j["id"]?.string ?? d.id, title: c.title, widgets: c.widgets, updatedAt: j["updatedAt"]?.string)
    dashboards = [next] + dashboards.filter { $0.id != next.id && $0.id != d.id }
    writeMeta()
    return next
  }

  public func delete(dashboard id: String) async throws {
    do { try await call { _ = try await client.send("DELETE", "dashboards/\(id)") } } catch let e as APIError where e.status == 404 {}
    dashboards.removeAll { $0.id == id }
    writeMeta()
  }

  // MARK: Plumbing

  /// A server call; a 401 signs the user out of this store (the cache stays readable) and tells the app.
  private func call<T>(_ op: () async throws -> T) async throws -> T {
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
