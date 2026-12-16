import FinanceCore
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
