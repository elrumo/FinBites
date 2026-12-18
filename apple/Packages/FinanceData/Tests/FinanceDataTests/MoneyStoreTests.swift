import FinanceCore
import FinanceServer
import Foundation
import SwiftData
import Testing
@testable import FinanceData

/// Made-up statement: three movements, one of them a café.
let moneyCSV = "Fecha;Concepto;Importe\n03/11/2026;MERCADONA;-12,30\n05/11/2026;NOMINA ACME;2.200,00\n05/11/2026;CAFE BAR PEPE;-1,50\n"

@MainActor @Suite struct MoneyStoreTests {
  func request(_ text: String = moneyCSV, account: String = "new") -> ImportRequest {
    var r = ImportRequest(data: Data(text.utf8), fileName: "noviembre.csv")
    r.account = account
    r.name = "Cuenta Demo"
    return r
  }

  @Test func importOnceIntoANewAccount() async throws {
    let store = DeviceStore(inMemory: true)
    let p = try await store.previewImport(request())
    #expect(p.format == "csv" && p.count == 3 && p.duplicates == 0 && p.rows.first?.amount == -1230 && p.from == "2026-11-03")
    let out = try await store.commitImport(request())
    #expect(out.inserted == 3 && out.skipped == 0)
    let id = try #require(out.account?.id)
    #expect(store.accounts.map(\.name) == ["Cuenta Demo"] && store.transactions.map(\.bookingDate) == ["2026-11-05", "2026-11-05", "2026-11-03"])
    #expect(try await store.previewImport(request(account: id)).duplicates == 3)
    let again = try await store.commitImport(request(account: id))
    #expect(again.inserted == 0 && again.skipped == 3 && store.transactions.count == 3)
    #expect(store.accounts[0].imports?.map(\.imported) == [0, 3])
  }

  @Test func editsAreTheUsersAndSurviveAnotherImport() async throws {
    let store = DeviceStore(inMemory: true)
    let id = try #require(try await store.commitImport(request()).account?.id)
    let cafe = try #require(store.transactions.first { $0.description == "CAFE BAR PEPE" })
    #expect(try await store.edit(transactions: [cafe.id], ["category": "Restaurantes", "note": "con Luis", "tags": ["viaje", "viaje"]])["updated"] == 1)
    var t = try #require(store.transactions.first { $0.id == cafe.id })
    #expect(t.category == "restaurantes" && t.categorySource == "user" && t.note == "con Luis" && t.tags == ["viaje"])
    _ = try await store.commitImport(request(account: id))
    t = try #require(store.transactions.first { $0.id == cafe.id })
    #expect(t.categorySource == "user" && t.note == "con Luis")
    await #expect(throws: FinanceError.self) { try await store.edit(transactions: ["nope"], ["note": "x"]) }
    // Secondary categories: one more, then one fewer, keeping the rest.
    _ = try await store.edit(transactions: [cafe.id], ["addSubcategories": ["tech", "trabajo"]])
    _ = try await store.edit(transactions: [cafe.id], ["removeSubcategories": ["tech"]])
    #expect(store.transactions.first { $0.id == cafe.id }?.subcategories == ["trabajo"])
    try await store.delete(account: id)
    #expect(store.accounts.isEmpty && store.transactions.isEmpty)
  }

  @Test func manualAccounts() async throws {
    let store = DeviceStore(inMemory: true)
    let a = try await store.save(account: ["name": "Efectivo", "type": "cash", "currency": "eur", "balance": 5000], id: nil)
    #expect(a.currency == "EUR" && a.balance == 5000 && a.provider == "manual")
    let b = try await store.save(account: ["balance": 7000], id: a.id)
    #expect(b.balance == 7000 && b.balanceAt != nil && b.name == "Efectivo")
    await #expect(throws: FinanceError("Tipo de cuenta no válido")) { try await store.save(account: ["name": "X", "type": "moon"], id: nil) }
    await #expect(throws: FinanceError("Solo una cartera de inversión tiene cuenta de efectivo")) { try await store.save(account: ["cashAccount": .string(a.id)], id: a.id) }
  }

  /// A bank's account keeps the bank's name and balance, but the user can retype it: a card owes, so it turns negative.
  @Test func retypeABanksAccount() throws {
    var amex = Account(id: "amex", name: "Cuenta Amex", balance: 41_580)
    amex.provider = "enablebanking"
    var book = MoneyBook(accounts: [amex])
    #expect(try book.save(account: ["type": "checking", "name": "Otra"], id: "amex") == book.accounts[0])
    #expect(book.accounts[0].typeByUser == nil && book.accounts[0].name == "Cuenta Amex")
    let card = try book.save(account: ["type": "card", "balance": 1], id: "amex")
    #expect(card.type == .card && card.balance == -41_580 && card.typeByUser == true)
  }

  @Test func pdfsNeedAServer() async {
    let store = DeviceStore(inMemory: true)
    await #expect(throws: FinanceError.self) { try await store.previewImport(ImportRequest(data: Data("%PDF-1.7".utf8), fileName: "x.pdf")) }
  }

  @Test func norma43SetsTheBalance() async throws {
    let fx = try JSONValue.parse(Data(contentsOf: fixtures.appending(path: "statements.json")))
    let text = try #require(fx["norma43"]?[0]?["text"]?.string)
    let store = DeviceStore(inMemory: true)
    var r = ImportRequest(data: Data(text.utf8), fileName: "n43.txt")
    r.pick = fx["norma43"]?[0]?["pick"]?.string
    let out = try await store.commitImport(r)
    let a = try #require(out.account)
    #expect(a.balance == fx["norma43"]?[0]?["output"]?["account"]?["closing"]?.number.map { Int($0) } && a.mask != nil && a.balanceAt != nil)
  }

  /// A store made by a build without money (SchemaV1) opens, keeps its payslips, and takes accounts.
  @Test func oldStoreMigratesAndKeepsEverything() async throws {
    let url = URL.temporaryDirectory.appending(path: "money-\(UUID().uuidString)/test.store")
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    do {
      let v1 = Schema(versionedSchema: SchemaV1.self)
      let old = try ModelContainer(for: v1, configurations: ModelConfiguration("financeBites", schema: v1, url: url, cloudKitDatabase: .none))
      let r = PayslipRecord()
      r.apply(demoPayslips()[0])
      old.mainContext.insert(r)
      try old.mainContext.save()
    }
    do {
      let store = DeviceStore(url: url, sync: false, kvs: nil)
      #expect(store.status == .idle && store.payslips.count == 1)
      _ = try await store.commitImport(request())
    }
    let again = DeviceStore(url: url, sync: false, kvs: nil)
    #expect(again.payslips.count == 1 && again.accounts.count == 1 && again.transactions.count == 3)
  }

  @Test func oneStatementOnTwoDevicesFolds() async throws {
    let store = DeviceStore(inMemory: true)
    _ = try await store.commitImport(request())
    // The other device's copy of the same three movements, with its own ids.
    for t in store.transactions {
      var copy = t
      copy.id = "other-" + t.id
      let r = TransactionRecord()
      r.apply(copy)
      store.context.insert(r)
    }
    try store.context.save()
    #expect(try deduplicate(store.context))
    store.reload()
    #expect(store.transactions.count == 3 && store.transactions.allSatisfy { !$0.id.hasPrefix("other-") })
  }

  @Test func demoHasMoney() async throws {
    let demo = DemoStore()
    #expect(demo.accounts.count == 5 && !demo.transactions.isEmpty)
    #expect(netWorth(demo.accounts, ["USD": 0.92]).debts == -32_050)
    _ = try await demo.commitImport(request())
    #expect(demo.accounts.count == 6)
  }
}

extension ServerStoreTests {
  func txn(_ id: String, _ account: String, _ day: String, note: String = "") -> JSONValue {
    var t = Txn(id: id, account: account, Incoming(externalId: id, amount: -100, bookingDate: day, description: "COMPRA \(id)"))
    t.note = note
    return try! encodeJSON(t)
  }

  func account(_ id: String) -> JSONValue { try! encodeJSON(Account(id: id, name: "Cuenta \(id)")) }

  func money(_ base: JSONValue, full: Bool, accounts: [String], transactions: JSONValue) -> JSONValue {
    guard case .object(var o) = base else { return base }
    o["full"] = .bool(full)
    o["accounts"] = .array(accounts.map(account))
    o["transactions"] = transactions
    o["holdings"] = []
    o["snapshots"] = []
    return .object(o)
  }

  @Test func moneySyncReplacesThenPrunesByWindow() async throws {
    let a1 = money(syncAnswer(changed: [], ids: [], time: "2026-12-15T10:00:00.000Z"), full: true, accounts: ["a1", "a2"],
                   transactions: ["changed": [txn("t1", "a1", "2026-12-01"), txn("t2", "a1", "2026-10-01"), txn("t3", "a2", "2026-12-02")]])
    StubProtocol.handler = { _ in (200, a1) }
    await store.refresh()
    #expect(store.accounts.map(\.id) == ["a1", "a2"] && store.transactions.map(\.id) == ["t3", "t1", "t2"])
    // a2 went (and t3 with it); t1 changed; from the window on only t1 is left, and t2 is older than the window.
    let a2 = money(syncAnswer(changed: [], ids: [], time: "2026-12-15T11:00:00.000Z"), full: false, accounts: ["a1"],
                   transactions: ["changed": [txn("t1", "a1", "2026-12-01", note: "cena")], "window": "2026-11-01", "ids": ["t1"]])
    StubProtocol.handler = { _ in (200, a2) }
    await store.refresh()
    #expect(store.accounts.map(\.id) == ["a1"] && store.transactions.map(\.id) == ["t1", "t2"] && store.transactions[0].note == "cena")
    // A deletion inside the window.
    let a3 = money(syncAnswer(changed: [], ids: [], time: "2026-12-15T12:00:00.000Z"), full: false, accounts: ["a1"],
                   transactions: ["changed": [], "window": "2026-09-01", "ids": ["t2"]])
    StubProtocol.handler = { _ in (200, a3) }
    await store.refresh()
    #expect(store.transactions.map(\.id) == ["t2"])
  }

  @Test func moneyEditsGoToTheWebRoutes() async throws {
    let sync = money(syncAnswer(changed: [], ids: [], time: "2026-12-15T10:00:00.000Z"), full: true, accounts: ["a1"], transactions: ["changed": [txn("t1", "a1", "2026-12-01")]])
    StubProtocol.handler = { req in req.url?.path() == "/api/transactions" ? (200, ["updated": 1]) : (200, sync) }
    #expect(try await store.edit(transactions: ["t1"], ["category": "ocio"])["updated"] == 1)
    let put = try #require(StubProtocol.requests.first { $0.url?.path() == "/api/transactions" })
    #expect(put.httpMethod == "PUT" && put.value(forHTTPHeaderField: "Authorization") == "Bearer r:abc")
    #expect(StubProtocol.bodies[StubProtocol.requests.firstIndex(of: put)!]?["ids"] == ["t1"])
    #expect(store.transactions.map(\.id) == ["t1"], "and then a sync")
  }
}
