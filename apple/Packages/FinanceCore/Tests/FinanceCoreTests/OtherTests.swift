import Foundation
import Testing
@testable import FinanceCore

@Suite struct RentaTests {
  let fx = rentaFx

  @Test func kinds() {
    let kinds = fx["kinds"]!.object!
    #expect(kinds.keys == RentaKind.allCases.map(\.rawValue))
    for k in RentaKind.allCases { #expect(k.label == kinds[k.rawValue]!.string!) }
    expectSame(emptyProfile(2026).json, fx["emptyProfile"])
  }

  @Test func cleaning() {
    for c in fx["cleanProfile"]!.array! {
      do { expectSame(try cleanProfile(c[0]).json, c[1]!["value"]) } catch { #expect(error.message == c[1]!["error"]?.string) }
    }
    expectSame(.array(cleanProfiles(fx["cleanProfiles"]![0]).map(\.json)), fx["cleanProfiles"]![1])
  }

  @Test func merging() {
    for c in fx["mergeProfile"]!.array! {
      let p: TaxProfile = decode(c["profile"])
      expectSame(mergeProfile(p, facts: c["facts"], items: c["items"]).json, c["output"])
    }
    for c in fx["withProfile"]!.array! {
      let input: TaxInput = decode(c["input"])
      expectSame(withProfile(input, profiles.first { $0.year == c["profile"]!.int }).json, c["output"])
    }
  }
}

@Suite struct CardsTests {
  let fx = fixture("cards")

  @Test func defaults() { expectSame(.array(DEFAULT_CARDS.map(\.json)), fx["defaults"]) }

  @Test func data() {
    for c in fx["data"]!.array! { expectSame(cardData(payslips, profiles, c["year"]!.int).json, c["output"], "year \(c["year"]!.int)") }
  }

  @Test func shown() {
    for c in fx["shown"]!.array! {
      let data = cardData(payslips, profiles, c["year"]!.int)
      expectSame(.array(DEFAULT_CARDS.map { showCard($0, data).json }), c["cards"], "year \(c["year"]!.int)")
    }
    let broken = Card(id: "x", label: "Roto {a.nope}", icon: "i-lucide-x", value: "{a.nope}", hint: "", tone: "")
    expectSame(showCard(broken, cardData(payslips, profiles, 2026)).json, fx["showBroken"])
  }

  @Test func formulas() {
    var data: [Int: CardData] = [:]
    for c in fx["evaluate"]!.array! {
      let y = c["year"]!.int, src = c["src"]!.string!
      let d = data[y] ?? cardData(payslips, profiles, y)
      data[y] = d
      do {
        let v = try evaluate(src, d)
        let json: JSONValue? = switch v {
        case .undefined: nil
        case .null: .null
        case .bool(let b): .bool(b)
        case .number(let n): .number(n)
        case .string(let s): .string(s)
        case .object(let o): o
        }
        expectSame(json, c["value"], "\(y) \(src)")
        #expect(c["error"] == nil, "\(y) \(src) should fail")
      } catch {
        #expect(error.message == c["error"]?.string, "\(y) \(src)")
      }
    }
  }

  @Test func filling() throws {
    let d = cardData(payslips, profiles, 2026)
    for c in fx["fill"]!.array! { #expect(try fill(c[0]!.string!, d) == c[1]!.string!, "\(c[0]!.string!)") }
  }

  @Test func cleaning() {
    for c in fx["cleanCards"]!.array! {
      let out = cleanCards(c[0]).map { card -> JSONValue in
        guard case .object(var o) = card.json else { return .null }
        o["id"] = .number(Double(card.id.utf16.count))
        return .object(o)
      }
      expectSame(.array(out), c[1])
    }
  }
}

@Suite struct TrendsTests {
  let fx = fixture("trends")

  @Test func metrics() {
    expectSame(.array(Metric.allCases.map { ["key": .string($0.rawValue), "label": .string($0.label)] }), fx["metrics"])
  }

  @Test func rows() {
    for c in [Compare.value, .yoy] { expectSame(.array(perYear(payslips, c).map(\.json)), fx["perYear"]![c.rawValue], "perYear \(c)") }
    for c in Compare.allCases { expectSame(.array(perMonth(payslips, c).map(\.json)), fx["perMonth"]![c.rawValue], "perMonth \(c)") }
  }
}

@Suite struct SharesTests {
  let fx = fixture("shares")

  @Test func lotsAndHoldings() {
    let quote: Quote = decode(fx["quote"])
    let ls = lots(payslips, quote)
    expectSame(.array(ls.map(\.json)), fx["lots"])
    expectSame(.array(lots(payslips, nil).map(\.json)), fx["lotsWithoutQuote"])
    expectSame(.array(lots(payslips, quote, 15).map(\.json)), fx["lotsWithDiscount"])
    expectSame(holding(lots(payslips, quote, 15)).json, fx["holdingWithDiscount"])
    expectSame(holding(ls).json, fx["holding"])
    expectSame(holding(lots(payslips, nil)).json, fx["holdingWithoutQuote"])
    expectSame(.array(holdingsByYear(ls).map { .object(JSONObject([("year", JSONValue($0.year))] + $0.holding.fields)) }),
               fx["holdingsByYear"])
  }

  /// tests/memories.test.ts «questions»: asked once a payslip buys shares, until a memory answers it (0 too).
  @Test func questions() {
    var rsu = payslips[0], espp = payslips[0]
    rsu.items = [PayslipItem("Salario Base", 3000, 0), PayslipItem("RSU Vesting", 400, 0, .shares)]
    espp.items = [PayslipItem("Deducción ESPP Fijo", 0, 90)] // untagged, named the old way: still shares
    #expect(pendingQuestions([rsu], []).isEmpty)
    #expect(pendingQuestions([rsu, espp], []).map(\.key) == [.esppDiscount])
    let q = QUESTIONS[0]
    #expect(q.effect(15) == "100 € de la nómina compran 117,65\u{00A0}€ en acciones.")
    #expect(q.said(15) == "Su plan ESPP compra las acciones con un 15 % de descuento")
    for v in [0.0, 15] {
      #expect(pendingQuestions([espp], mergeMemory([], MemoryChange(text: q.said(v), key: q.key.rawValue, value: v))).isEmpty)
    }
    // Typed first: as one #expect, the literals' types took the CI compiler past its time limit.
    let atDiscount: Double = 90 / (1 - 15.0 / 100)
    #expect(lots([espp], nil, 15)[0].market == atDiscount)
    #expect(quoted(holding(lots([espp], nil)), nil).value.isNaN)
  }

  @Test func quotes() {
    let c = fx["toQuote"]!
    expectSame(toQuote(c["chart"]!, fx: c["fx"]).json, c["output"])
  }
}

@Suite struct DashboardsTests {
  let fx = fixture("dashboards")

  @Test func widgets() {
    for c in fx["toWidgets"]!.array! {
      let ws = toWidgets(c["text"]!.string!, "p").map { w -> JSONValue in
        guard case .object(var o) = w.json else { return .null }
        o["id"] = nil
        return .object(o)
      }
      expectSame(.array(ws), c["widgets"], c["text"]!.string!)
    }
  }

  @Test func cleaning() {
    for c in fx["cleanDashboard"]!.array! {
      let d = cleanDashboard(c[0])
      let ws = d.widgets.map { w -> JSONValue in
        var w = w
        if w.id.wholeMatch(of: #/[a-z0-9]{8,}/#) != nil && w.id != "w1" { w.id = "<new id>" }
        return w.json
      }
      expectSame(["title": .string(d.title), "widgets": .array(ws)], c[1])
    }
  }

  @Test func summaries() { expectSame(yearSummaries(payslips), fx["yearSummaries"]) }
}
