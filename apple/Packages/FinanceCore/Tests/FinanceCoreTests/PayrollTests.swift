import Foundation
import Testing
@testable import FinanceCore

@Suite struct PayrollTests {
  let fx = payrollFx

  @Test func formatting() {
    for c in fx["formatting"]!["eur"]!.array! { #expect(eur(c[0]!.number!) == c[1]!.string!, "eur(\(c[0]!.number!))") }
    for c in fx["formatting"]!["pct"]!.array! { #expect(pct(c[0]!.number!) == c[1]!.string!, "pct(\(c[0]!.number!))") }
    for c in fx["formatting"]!["round"]!.array! { #expect(FinanceCore.round(c[0]!.number!) == c[1]!.number!, "round(\(c[0]!.number!))") }
  }

  @Test func periods() {
    for c in fx["periodLabel"]!.array! { #expect(periodLabel(year: c[0]!["year"]!.int, month: c[0]!["month"]!.int) == c[1]!.string!) }
    let ps = fx["periodsLabel"]![0]!.array!.map { (year: $0["year"]!.int, month: $0["month"]!.int) }
    #expect(periodsLabel(ps) == fx["periodsLabel"]![1]!.string!)
  }

  @Test func tagsAndCategories() {
    for c in fx["tagOf"]!.array! {
      let item: PayslipItem = decode(c[0])
      #expect(tagOf(item).rawValue == c[1]!.string!, "tagOf(\(c[0]!.stringify()))")
    }
    for c in fx["category"]!.array! {
      let item: PayslipItem = decode(c[0])
      #expect(category(item).rawValue == c[1]!.string!, "category(\(c[0]!.stringify()))")
    }
    for p in payslips { expectSame(cats(p).json, fx["cats"]![p.id], "cats \(p.id)") }
  }

  @Test func grouping() {
    expectSame(.array(stableSorted(payslips, by: byPeriod).map { .string($0.id) }), fx["sortedByPeriod"])
    let years = byYear(payslips)
    expectSame(.object(JSONObject(years.map { (String($0.year), .array($0.payslips.map { .string($0.id) })) })), fx["byYear"])
  }

  @Test func annuals() {
    let byId = Dictionary(uniqueKeysWithValues: payslips.map { ($0.id, $0) })
    for c in fx["annual"]!.array! {
      let ps = c["payslips"]!.array!.map { byId[$0.string!]! }, next = c["next"]!.array!.map { byId[$0.string!]! }
      let a = annual(c["year"]!.int, ps, next)
      guard case .object(var o) = a.json() else { Issue.record(); continue }
      o["last"] = .string(a.last.id)
      expectSame(.object(o), c["output"], "annual \(c["year"]!.int)")
    }
  }

  @Test func checks() {
    for c in fx["check"]!.array! {
      let i = c[0]!
      let items: [PayslipItem] = decode(i["items"])
      let got = check(items: items, gross: i["gross"]!.number!, ded: i["ded"]!.number!, net: i["net"]!.number!)
      #expect(got.map(JSONValue.string) ?? .null == c[1]!)
    }
  }

  @Test func cleaning() {
    for c in fx["clean"]!.array! {
      let input = c[0]!
      do {
        let r = try clean(input)
        expectSame(r.json, c[1]!["value"], "clean(\(input.stringify().prefix(80)))")
      } catch {
        #expect(error.message == c[1]!["error"]?.string, "clean(\(input.stringify().prefix(80)))")
      }
    }
  }

  struct S: Slip, Decodable { var year: Int; var month: Int; var kind: String?; var gross: Double; var net: Double }

  @Test func matching() {
    let byId = Dictionary(uniqueKeysWithValues: payslips.map { ($0.id, $0) })
    for c in fx["sameSlip"]!.array! {
      let stored = c["stored"]!.array!.map { byId[$0.string!]! }
      let reading: S = decode(c["reading"])
      #expect(sameSlip(stored, reading).map { JSONValue.string($0.id) } ?? .null == c["expected"]!)
    }
    let readings: [S] = decode(fx["readingFor"]!["readings"])
    for c in fx["readingFor"]!["cases"]!.array! {
      let p: S = decode(c["payslip"])
      let found = readingFor(readings, p)
      let index = found.flatMap { f in readings.firstIndex { $0.year == f.year && $0.month == f.month && $0.kind == f.kind } } ?? -1
      #expect(index == c["expected"]!.int)
    }
  }

  @Test func charges() {
    for c in fx["charge"]!.array! {
      let scale: Scale = decode(c[1])
      #expect(charge(c[0]!.number!, scale) == c[2]!.number!)
    }
  }

  @Test func demoIsTheFixturesDemo() {
    let demo = demoPayslips()
    expectSame(.array(demo.map(\.json)), .array(Array(fx["payslips"]!.array!.dropFirst(4))))
  }
}

@Suite struct TaxTests {
  let fx = fixture("tax")

  @Test func laws() {
    #expect(LAWS.count == fx["laws"]!.array!.count)
    for l in LAWS { #expect(l.text == fx["lawText"]![String(l.year)]!.string!) }
    for c in fx["lawFor"]!.array! { #expect(lawFor(c[0]!.number!).year == c[1]!.int) }
    #expect(lawFor(.infinity).year == fx["taxcalcDefaultLaw"]!.int)
  }

  @Test func estimates() {
    for c in fx["taxcalc"]!.array! {
      let input: TaxInput = decode(c["input"])
      expectSame(taxcalc(input, lawFor(c["year"]!.int)).json, c["output"], "taxcalc \(c["input"]!.stringify())")
    }
  }
}
