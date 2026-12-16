import CloudKit
import FinanceCore
import FinanceServer
import Foundation
import SwiftData
import Testing
@testable import FinanceData

let fixtures = URL(fileURLWithPath: #filePath)
  .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  .deletingLastPathComponent().deletingLastPathComponent()
  .appending(path: "fixtures")
func fixture(_ name: String) -> JSONValue { try! JSONValue.parse(Data(contentsOf: fixtures.appending(path: "\(name).json"))) }
func decode<T: Decodable>(_ v: JSONValue?) -> T { try! JSONDecoder().decode(T.self, from: Data(v!.stringify().utf8)) }

let fixturePayslips: [Payslip] = decode(fixture("payroll")["payslips"])
let fixtureProfiles = cleanProfiles(fixture("renta")["cleanProfiles"]![1])

@MainActor @Suite struct MappingTests {
  @Test func payslipsRoundTrip() {
    for var p in fixturePayslips {
      p.updatedAt = "2026-12-01T10:00:00.000Z"
      let r = PayslipRecord()
      r.apply(p)
      #expect(Payslip(r) == p, "\(p.id)")
    }
  }

  @Test func profilesRoundTrip() {
    for p in fixtureProfiles {
      let r = TaxProfileRecord()
      r.apply(p)
      #expect(TaxProfile(r) == p)
    }
  }

  @Test func storedPayslipsComeBackChecked() async throws {
    let store = DeviceStore(inMemory: true)
    let data = exportJSON(fixturePayslips)
    let (imported, skipped) = try await store.importJSON(data)
    #expect(imported == fixturePayslips.count && skipped == 0)
    #expect(store.payslips.map(\.status) == stableSorted(fixturePayslips, by: byPeriod).map(\.status))
    var p = store.payslips[0]
    p.net += 100
    try await store.update(p)
    #expect(store.payslips.first { $0.id == p.id }?.status == .review)
    try await store.delete(payslip: p.id)
    #expect(store.payslips.count == fixturePayslips.count - 1)
  }
}

@MainActor @Suite struct ImportTests {
  @Test func bothShapes() async throws {
    let demo = demoPayslips()
    let store = DeviceStore(inMemory: true)
    #expect(try await store.importJSON(exportJSON(demo)) == (demo.count, 0))
    #expect(try await store.importJSON(exportJSON(demo)) == (0, demo.count))
    let byYear: JSONValue = ["years": ["2026": .array(demo.filter { $0.year == 2026 }.map(\.json)),
                                       "2025": .array(demo.filter { $0.year == 2025 }.map(\.json))]]
    let other = DemoStore()
    try await other.eraseAll()
    #expect(try await other.importJSON(Data(byYear.stringify().utf8)) == (demo.count, 0))
    #expect(other.payslips.map(\.year) == store.payslips.map(\.year))
    #expect(other.payslips.map(\.net) == store.payslips.map(\.net))
  }

  @Test func refusals() async {
    let store = DemoStore()
    for bad in ["[]", "{}", "nada", #"{"years":{}}"#] {
      await #expect(throws: FinanceError("No hay nóminas en el JSON")) { try await store.importJSON(Data(bad.utf8)) }
    }
    await #expect(throws: FinanceError("No se reconoce el periodo de la nómina")) {
      try await store.importJSON(Data(#"[{"year":2026,"month":3},{"year":2026,"month":13}]"#.utf8))
    }
    #expect(store.payslips.count == demoPayslips().count)
  }
}

@Suite struct ExportTests {
  @Test func csv() {
    let text = String(decoding: exportCSV(demoPayslips().reversed()), as: UTF8.self)
    #expect(text.hasPrefix("\u{FEFF}Año;Mes;Tipo;Bruto;Deducciones;Líquido;IRPF %;Estado\n"))
    let lines = text.split(separator: "\n")
    #expect(lines.count == demoPayslips().count + 1)
    let first = stableSorted(demoPayslips(), by: byPeriod)[0]
    #expect(lines[1] == "\(first.year);\(first.month);\(first.kind ?? "");\(jsToFixed(first.gross, 2).replacingOccurrences(of: ".", with: ","));\(jsToFixed(first.ded, 2).replacingOccurrences(of: ".", with: ","));\(jsToFixed(first.net, 2).replacingOccurrences(of: ".", with: ","));\(jsToFixed(first.rate, 2).replacingOccurrences(of: ".", with: ","));ok")
  }

  @Test func json() throws {
    let data = exportJSON(demoPayslips())
    #expect(String(decoding: data, as: UTF8.self).hasPrefix("[\n {\n  \"id\": \"demo-2025-1\""))
    let back: [Payslip] = decode(try JSONValue.parse(data))
    #expect(back == demoPayslips())
  }
}

@MainActor @Suite struct DeduplicatorTests {
  /// What one device's import made: its own ids and times.
  func records(_ device: String, _ ps: [Payslip], at: Date) -> [PayslipRecord] {
    ps.map { p in
      let r = PayslipRecord()
      var p = p
      p.id = "\(device)-\(p.id)"
      p.createdAt = isoString(at)
      r.apply(p)
      return r
    }
  }

  func contents(_ store: DeviceStore) -> [String] { store.payslips.map { "\($0.id) \($0.hasPdf == true)" } }

  @Test func twoDevicesConverge() throws {
    let demo = demoPayslips()
    let t = Date(timeIntervalSince1970: 1_790_000_000)
    let stores = [DeviceStore(inMemory: true), DeviceStore(inMemory: true)]
    for (i, store) in stores.enumerated() {
      // Both devices' records reach each store, in opposite orders; device B's PDF too.
      var a = records("a", demo, at: t), b = records("b", demo.reversed(), at: t.addingTimeInterval(-1))
      if i == 1 { swap(&a, &b) }
      for r in a + b { store.context.insert(r) }
      let pdf = StoredPDF()
      pdf.id = "pdf-b"
      pdf.sha256 = "abc"
      store.context.insert(pdf)
      (a + b).first { $0.id == "b-demo-2025-3" }!.pdf = pdf
      let copy = StoredPDF()
      copy.id = "pdf-a"
      copy.sha256 = "abc"
      store.context.insert(copy)
      (a + b).first { $0.id == "a-demo-2025-4" }!.pdf = copy
      try store.context.save()
      #expect(try deduplicate(store.context))
      store.reload()
      #expect(store.payslips.count == demo.count)
      #expect(store.payslips.allSatisfy { $0.id.hasPrefix("b-") }, "the earliest wins")
      #expect(try store.context.fetch(FetchDescriptor<StoredPDF>()).map(\.id) == ["pdf-a"])
      #expect(store.payslips.filter { $0.hasPdf == true }.map(\.id).sorted() == ["b-demo-2025-3", "b-demo-2025-4"])
      #expect(try !deduplicate(store.context))
    }
    #expect(contents(stores[0]) == contents(stores[1]))
  }

  @Test func profilesMerge() throws {
    let store = DeviceStore(inMemory: true)
    let old = TaxProfileRecord(), new = TaxProfileRecord()
    old.apply(TaxProfile(year: 2025, facts: ["Sin hijos", "Vive de alquiler"], summary: "viejo"))
    old.updatedAt = Date(timeIntervalSince1970: 1)
    new.apply(TaxProfile(year: 2025, facts: ["Vive de alquiler", "Donó 150 €"],
                         items: [RentaItem(kind: .extraDed, label: "Donativos", amount: 120)], summary: "nuevo"))
    new.updatedAt = Date(timeIntervalSince1970: 2)
    store.context.insert(new)
    store.context.insert(old)
    try store.context.save()
    try deduplicate(store.context)
    store.reload()
    #expect(store.profiles == [TaxProfile(year: 2025, facts: ["Sin hijos", "Vive de alquiler", "Donó 150 €"],
                                          items: [RentaItem(kind: .extraDed, label: "Donativos", amount: 120)], summary: "nuevo")])
    #expect(try store.context.fetch(FetchDescriptor<TaxProfileRecord>()).map(\.id) == [old.id])
  }
}

@MainActor @Suite struct DemoTests {
  @Test func editsStayInMemory() async throws {
    let store = DemoStore()
    #expect(store.payslips == stableSorted(demoPayslips(), by: byPeriod))
    try await store.save(cards: [DEFAULT_CARDS[0]])
    #expect(store.cards == [DEFAULT_CARDS[0]])
    try await store.save(profile: TaxProfile(year: 2026, facts: ["x"]))
    #expect(store.profiles.map(\.year) == [2026])
    #expect(DemoStore().profiles.isEmpty)
  }
}

@MainActor @Suite struct AddPDFTests {
  func reading(_ month: Int, net: Double = 2200) throws -> Reading {
    try clean(["year": 2026, "month": JSONValue(month), "kind": "Ordinaria",
               "items": [["Salario base", 3000, 0, "fixed"], ["IRPF", 0, 600, "tax"], ["Cotización", 0, JSONValue(800 - (3000 - net) + 200), "ss"]],
               "gross": 3000, "ded": JSONValue(3000 - net), "net": JSONValue(net), "rate": 20])
  }

  @Test func storesOnceAndAttaches() async throws {
    let store = DeviceStore(inMemory: true)
    // A payslip imported without a PDF gets this one; another month becomes a new payslip.
    _ = try await store.importJSON(Data(#"[{"year":2026,"month":3,"kind":"Ordinaria","items":[["Salario base",3000,0,"fixed"],["IRPF",0,600,"tax"],["Cotización",0,200,"ss"]],"gross":3000,"ded":800,"net":2200,"rate":20}]"#.utf8))
    let before = try #require(store.payslips.first)
    let pdf = Data("%PDF-1.4 marzo".utf8)
    let stored = try await store.add(pdf: pdf, fileName: "marzo.pdf", readings: [try reading(3), try reading(4)])
    #expect(stored.count == 2 && store.payslips.count == 2)
    #expect(stored.allSatisfy { $0.hasPdf == true && $0.fileName == "marzo.pdf" })
    #expect(stored.contains { $0.id == before.id })
    #expect(store.hasPDF(sha256: sha256Hex(pdf)))
    // The same file again, then another file for months that already have one.
    await #expect(throws: APIError(status: 409, message: "Este PDF ya está subido")) {
      try await store.add(pdf: pdf, fileName: "otra.pdf", readings: [try reading(3)])
    }
    await #expect(throws: APIError(status: 409, message: "Marzo 2026 ya tiene PDF")) {
      try await store.add(pdf: Data("%PDF-1.4 copia".utf8), fileName: "copia.pdf", readings: [try reading(3)])
    }
    #expect(try await store.pdf(for: before.id).map { try Data(contentsOf: $0) } == pdf)

    // Reemplazar PDF: another period is refused; its own period takes the new file.
    await #expect(throws: APIError(status: 422, message: "Este PDF es de Abril 2026, no de Marzo 2026")) {
      _ = try await store.replacePDF(of: before.id, pdf: Data("%PDF nuevo".utf8), fileName: "nuevo.pdf", readings: [try reading(4)])
    }
    let replaced = try await store.replacePDF(of: before.id, pdf: Data("%PDF nuevo".utf8), fileName: "nuevo.pdf", readings: [try reading(3, net: 2210)])
    #expect(replaced.fileName == "nuevo.pdf" && replaced.net == 2210)
    #expect(try await store.pdf(for: before.id).map { try Data(contentsOf: $0) } == Data("%PDF nuevo".utf8))
    // The old file still belongs to April.
    #expect(store.hasPDF(sha256: sha256Hex(pdf)))
  }
}

@MainActor @Suite struct ConversationTests {
  @Test func chatsKeepTurnsInOrder() async throws {
    let store = DeviceStore(inMemory: true)
    var c = try await store.save(chat: Chat(messages: [ChatTurn(role: "user", content: "¿Cuánto cobré?")]))
    #expect(!c.id.isEmpty && c.title == "¿Cuánto cobré?" && store.chats.map(\.id) == [c.id])
    c.messages.append(ChatTurn(role: "assistant", content: "**30.000 €**", steps: [["type": "tool", "name": "cotizacion"]]))
    c.messages.append(ChatTurn(role: "user", content: "¿Y el año pasado?", files: [ChatFile(name: "a.txt", type: "text/plain", text: "hola")]))
    _ = try await store.save(chat: c)
    let back = try await store.chat(c.id)
    #expect(back.messages.map(\.content) == ["¿Cuánto cobré?", "**30.000 €**", "¿Y el año pasado?"])
    #expect(back.messages[1].steps?.array?.first?["name"]?.string == "cotizacion")
    #expect(back.messages[2].files.first?.text == "hola")
    // A system turn is dropped; an empty conversation is refused.
    await #expect(throws: FinanceError("La conversación está vacía")) { _ = try await store.save(chat: Chat(messages: [ChatTurn(role: "system", content: "x")])) }
    try await store.delete(chat: c.id)
    #expect(store.chats.isEmpty)
  }

  @Test func dashboardsKeepWidgetOrder() async throws {
    let store = DeviceStore(inMemory: true)
    let ws = toWidgets("## Uno\nA\n## Dos\nB", "pide")
    var d = try await store.save(dashboard: Dashboard(id: "", title: "", widgets: ws))
    #expect(d.title == "Tablero" && d.widgets.map(\.title) == ["Uno", "Dos"])
    d.widgets.reverse()
    d.widgets[0].wide = true
    d = try await store.save(dashboard: d)
    #expect(store.dashboards.first?.widgets.map(\.title) == ["Dos", "Uno"])
    #expect(store.dashboards.first?.widgets.first?.wide == true)
    try await store.delete(dashboard: d.id)
    #expect(store.dashboards.isEmpty)
  }
}

@Suite struct ICloudTests {
  @Test func accountStatusMovesOnlyIdleAndSignedOut() {
    #expect(iCloudStatus(.noAccount, .idle) == .signedOut)
    #expect(iCloudStatus(.restricted, .idle) == .signedOut)
    #expect(iCloudStatus(.available, .signedOut) == .idle)
    #expect(iCloudStatus(.temporarilyUnavailable, .idle) == .idle)
    #expect(iCloudStatus(.noAccount, .localOnly("x")) == .localOnly("x"))
  }
}
