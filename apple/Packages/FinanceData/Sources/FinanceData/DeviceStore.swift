import CoreData
import FinanceCore
import Foundation
import Observation
import SwiftData

/// Device mode: SwiftData, synced through the user's private CloudKit database. No account, no server.
@MainActor @Observable
public final class DeviceStore: FinanceStore {
  public private(set) var payslips: [Payslip] = []
  public private(set) var profiles: [TaxProfile] = []
  public private(set) var cards: [Card]?
  public private(set) var status: SyncStatus = .idle
  public private(set) var lastSync: Date?

  public let container: ModelContainer
  var context: ModelContext { container.mainContext }
  /// The cards live in iCloud's key-value store; nil keeps them in memory (tests, previews).
  @ObservationIgnored private let kvs: NSUbiquitousKeyValueStore?
  @ObservationIgnored private var memoryCards: [Card]?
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
    let schema = Schema(versionedSchema: SchemaV1.self)
    let inMemory = url == nil && !sync
    let configuration = inMemory
      ? ModelConfiguration(UUID().uuidString, schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
      : url.map { ModelConfiguration("financeBites", schema: schema, url: $0, cloudKitDatabase: sync ? .automatic : .none) }
        ?? ModelConfiguration("financeBites", schema: schema, cloudKitDatabase: sync ? .automatic : .none)
    var status = SyncStatus.idle
    if sync && configuration.cloudKitContainerIdentifier == nil {
      status = .localOnly("Esta versión de la app no puede usar iCloud: tus datos se guardan solo en este dispositivo.")
    }
    var container: ModelContainer
    do {
      container = try ModelContainer(for: schema, configurations: configuration)
    } catch {
      // Never wipe a store that won't open: run on an empty one and say so.
      container = try! ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
      status = .error("No se pudieron abrir tus datos: \(error.localizedDescription)")
    }
    self.container = container
    self.status = status
    self.kvs = kvs
    if let kvs {
      kvs.synchronize()
      observers.append(NotificationCenter.default.addObserver(
        forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: kvs, queue: .main) { [weak self] _ in
          MainActor.assumeIsolated { self?.cards = self?.readCards() }
        })
    }
    if !inMemory {
      observers.append(NotificationCenter.default.addObserver(forName: .NSPersistentStoreRemoteChange, object: nil, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.remoteChanged() }
      })
    }
    _ = try? deduplicate(context)
    reload()
  }

  deinit { observers.forEach(NotificationCenter.default.removeObserver) }

  // MARK: Reading

  func reload() {
    let records = (try? context.fetch(FetchDescriptor<PayslipRecord>())) ?? []
    payslips = stableSorted(records.map(Payslip.init), by: byPeriod)
    var years = Set<Int>()
    let stored = (try? context.fetch(FetchDescriptor<TaxProfileRecord>(sortBy: [SortDescriptor(\.year)]))) ?? []
    profiles = stored.compactMap(TaxProfile.init).filter { years.insert($0.year).inserted }
    cards = readCards()
  }

  private func readCards() -> [Card]? {
    guard let kvs else { return memoryCards }
    guard let text = kvs.string(forKey: "cards"), let v = try? JSONValue.parse(text) else { return nil }
    return cleanCards(v)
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
    guard let r = try record(p.id) else { throw FinanceError("Nómina no encontrada") }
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
    try context.save()
    try await save(cards: nil)
    reload()
  }

  private func record(_ id: String) throws -> PayslipRecord? {
    try context.fetch(FetchDescriptor<PayslipRecord>(predicate: #Predicate { $0.id == id })).first
  }
}
