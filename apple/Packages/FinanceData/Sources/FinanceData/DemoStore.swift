import FinanceCore
import FinanceServer
import Foundation
import Observation

/// "Ver una demo": the demo payslips in memory. Every screen works on them; nothing is saved.
@MainActor @Observable
public final class DemoStore: FinanceStore {
  public private(set) var payslips = stableSorted(demoPayslips(), by: byPeriod)
  public private(set) var profiles: [TaxProfile] = []
  public private(set) var cards: [Card]?
  public private(set) var memories: [Memory] = []
  public private(set) var chats: [ChatSummary] = []
  public private(set) var dashboards: [Dashboard] = []
  private var turns: [String: Chat] = [:]
  public private(set) var book = MoneyBook.demo() { didSet { transactions = book.txns.sorted(by: newestFirst) } }
  public var accounts: [Account] { book.accounts }
  /// Sorted once per change of the book, not on every read (Movimientos and Inicio read it on each render).
  public private(set) var transactions: [Txn] = []
  public let status = SyncStatus.idle
  public let lastSync: Date? = nil

  public init() { transactions = book.txns.sorted(by: newestFirst) }

  public func importJSON(_ data: Data) async throws -> (imported: Int, skipped: Int) {
    let (new, skipped) = try importReadings(data, existing: payslips)
    let now = isoString(.now)
    payslips = stableSorted(payslips + new.map { $0.payslip(id: UUID().uuidString, createdAt: now) }, by: byPeriod)
    return (new.count, skipped)
  }

  public func update(_ p: Payslip) async throws {
    guard let i = payslips.firstIndex(where: { $0.id == p.id }) else { throw FinanceError(String(localized: "Nómina no encontrada")) }
    payslips[i] = checked(p)
    payslips = stableSorted(payslips, by: byPeriod)
  }

  public func delete(payslip id: String) async throws { payslips.removeAll { $0.id == id } }
  public func pdf(for id: String) async throws -> URL? { nil }

  public func save(profile: TaxProfile) async throws {
    profiles = (profiles.filter { $0.year != profile.year } + [profile]).sorted { $0.year < $1.year }
  }

  public func save(cards: [Card]?) async throws { self.cards = cards }
  public func change(memory c: MemoryChange) async throws -> [Memory] { memories = mergeMemory(memories, c); return memories }
  public func refresh() async {}
  public func replacePDF(of id: String, pdf: Data, fileName: String, readings: [Reading]) async throws -> Payslip {
    guard let i = payslips.firstIndex(where: { $0.id == id }), let r = readingFor(readings, payslips[i]) else {
      throw APIError(status: 422, message: String(localized: "Este PDF es de otro periodo"))
    }
    payslips[i] = r.payslip(id: id, createdAt: payslips[i].createdAt, fileName: fileName, hasPdf: false)
    return payslips[i]
  }

  public func chat(_ id: String) async throws -> Chat {
    guard let c = turns[id] else { throw APIError(status: 404, message: String(localized: "Conversación no encontrada")) }
    return c
  }
  public func save(chat c: Chat) async throws -> Chat {
    var c = try cleanChat(c)
    if c.id.isEmpty { c.id = newId() }
    c.updatedAt = .now
    turns[c.id] = c
    chats = [ChatSummary(id: c.id, title: c.title, updatedAt: .now)] + chats.filter { $0.id != c.id }
    return c
  }
  public func delete(chat id: String) async throws { turns[id] = nil; chats.removeAll { $0.id == id } }
  public func save(dashboard d: Dashboard) async throws -> Dashboard {
    let clean = cleanDashboard(DeviceStore.dashboardJSON(d))
    let next = Dashboard(id: d.id.isEmpty ? newId() : d.id, title: clean.title, widgets: clean.widgets, updatedAt: isoString(.now))
    dashboards = [next] + dashboards.filter { $0.id != next.id }
    return next
  }
  public func delete(dashboard id: String) async throws { dashboards.removeAll { $0.id == id } }

  /// The demo keeps readings, not files.
  public func add(pdf: Data, fileName: String, readings: [Reading]) async throws -> [Payslip] {
    let now = isoString(.now)
    let new = readings.map { $0.payslip(id: UUID().uuidString, createdAt: now, fileName: fileName, hasPdf: false) }
    payslips = stableSorted(payslips + new, by: byPeriod)
    return new
  }

  public func save(account body: JSONValue, id: String?) async throws -> Account { try book.save(account: body, id: id) }
  public func delete(account id: String) async throws { book.delete(account: id) }
  public func edit(transactions ids: [String], _ body: JSONValue) async throws -> JSONValue { ["updated": JSONValue(try book.edit(ids, body))] }
  public func previewImport(_ r: ImportRequest) async throws -> ImportPreview { try book.preview(r) }
  public func commitImport(_ r: ImportRequest) async throws -> ImportResult { try book.commit(r) }
  public func backwardsImports() async throws -> [BackwardsImport] { book.backwards() }
  public func flip(transactions ids: [String]) async throws -> Int { try book.flip(ids) }

  public func eraseAll() async throws {
    book = MoneyBook()
    payslips = []
    profiles = []
    cards = nil
    memories = []
    chats = []
    turns = [:]
    dashboards = []
  }
}
