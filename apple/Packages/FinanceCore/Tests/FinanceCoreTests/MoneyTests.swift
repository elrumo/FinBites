import Foundation
import Testing
@testable import FinanceCore

/// money.ts and statements.ts, against apple/fixtures/money.json and statements.json.
@Suite struct MoneyTests {
  let fx = fixture("money")

  @Test func typesAndCategories() {
    let types = fx["accountTypes"]!.object!
    #expect(types.keys == AccountType.allCases.map(\.rawValue))
    for t in AccountType.allCases {
      #expect(t.label == types[t.rawValue]!["label"]!.string!)
      #expect(t.icon == types[t.rawValue]!["icon"]!.string!)
    }
    #expect(TXN_CATEGORIES.map { [$0.id, $0.label, $0.icon] } == fx["categories"]!.array!.map { [$0["id"]!.string!, $0["label"]!.string!, $0["icon"]!.string!] })
  }

  @Test func amounts() {
    for c in fx["exponent"]!.array! { #expect(exponent(c[0]!.string!) == c[1]!.int, "\(c)") }
    for c in fx["toMinor"]!.array! {
      expectSame(.number(toMinor(c[0]!.string!, c[1]!.string!, Character(c[2]!.string!))), c[3], c[0]!.string!)
    }
    for c in fx["toMinorNumbers"]!.array! { expectSame(.number(toMinor(c[0]!.number!)), c[1], "\(c[0]!)") }
    for c in fx["typedAmount"]!.array! { expectSame(.number(typedAmount(c[0]!.string!)), c[1], c[0]!.string!) }
    for c in fx["fmtMoney"]!.array! {
      #expect(fmtMoney(c[0]!.int, c[1]!.string!, signed: c[2]!.bool!) == c[3]!.string!, "\(c)")
    }
  }

  @Test func keys() {
    for c in fx["keyOf"]!.array! {
      let t = c[0]!
      #expect(keyOf(bookingDate: t["bookingDate"]!.string!, amount: t["amount"]!.int, description: t["description"]!.string!,
                    counterparty: t["counterparty"]!.string!, nth: c[1]!.int) == c[2]!.string!)
    }
    let rows: [Incoming] = decode(fx["keyRows"]?["rows"])
    expectSame(.array(keyRows(rows).map(\.json)), fx["keyRows"]?["output"])
  }

  @Test func merging() {
    for c in fx["merge"]!.array! {
      let stored: [Txn] = decode(c["stored"]), incoming: [Incoming] = decode(c["incoming"])
      let out = mergeTransactions(stored, incoming, from: c["from"]!.string!)
      expectSame([
        "insert": .array(out.insert.map(\.json)),
        "update": .array(out.update.map { ["id": .string($0.id), "patch": .object($0.patch)] }),
        "remove": .array(out.remove.map(JSONValue.string)),
      ], c["output"])
    }
  }

  @Test func sumsAndNetWorth() {
    let ts: [Txn] = decode(fx["inOut"]?["ts"])
    expectSame(.object(JSONObject(inOut(ts.map { ($0.amount, $0.currency) }).map { ($0.currency, ["in": JSONValue($0.in), "out": JSONValue($0.out)]) })), fx["inOut"]?["output"])
    let accounts: [Account] = decode(fx["accounts"])
    let rates = Dictionary(uniqueKeysWithValues: fx["rates"]!.object!.map { ($0.key, $0.value.number!) })
    expectSame(.array(accounts.map { .array(balancesOf($0).map(\.json)) }), fx["balancesOf"])
    expectSame(.array(accounts.map { a in
      let r = accountInEuros(a, rates)
      return ["eur": JSONValue(r.eur), "missing": .array(r.missing.map(JSONValue.string))]
    }), fx["accountInEuros"])
    let nw = { (n: NetWorth) -> JSONValue in ["total": JSONValue(n.total), "assets": JSONValue(n.assets), "debts": JSONValue(n.debts), "missing": .array(n.missing.map(JSONValue.string))] }
    expectSame(nw(netWorth(accounts, rates)), fx["netWorth"])
    expectSame(nw(netWorth(accounts)), fx["netWorthNoRates"])

    var day: DayRates = [:]
    for (c, list) in fx["dayRates"]!.object! { day[c] = list.array!.map { ($0[0]!.string!, $0[1]!.number!) } }
    for c in fx["rateOn"]!.array! { expectSame(JSONValue(rateOn(day, c[0]!.string!, c[1]!.string!)), c[2], "\(c)") }
    expectSame(.array(ts.map { inEuros($0, day).map { JSONValue($0) } ?? .null }), fx["inEuros"])
    let io = inOutEuros(ts, day)
    expectSame(["in": JSONValue(io.in), "out": JSONValue(io.out), "converted": .array(io.converted.map(JSONValue.string)), "missing": .array(io.missing.map(JSONValue.string))], fx["inOutEuros"])
    for c in fx["foreign"]!.array! { #expect(foreign(c[0]!.string!) == c[1]!.bool!, "\(c)") }
  }

  @Test func nextCharges() {
    for c in fx["nextCharge"]!.array! {
      let a: Account = decode(c[0])
      expectSame(nextCharge(a, today: c[1]!.string!)?.json ?? .null, c[2], "\(c[0]!.stringify()) \(c[1]!.string!)")
    }
  }

  @Test func cleaning() {
    for c in fx["cleanAccount"]!.array! {
      do { expectSame(.object(try cleanAccount(c[0], partial: c[1]!.bool!)), c[2]!["value"], c[0]!.stringify()) } catch {
        #expect(error.message == c[2]!["error"]?.string, "\(c[0]!.stringify())")
      }
    }
    for c in fx["cleanTxnEdit"]!.array! {
      do { expectSame(.object(try cleanTxnEdit(c[0])), c[1]!["value"], c[0]!.stringify()) } catch {
        #expect(error.message == c[1]!["error"]?.string, "\(c[0]!.stringify())")
      }
    }
  }
}

@Suite struct StatementTests {
  let fx = fixture("statements")

  func json(_ p: ParsedStatement) -> JSONValue {
    .object(JSONObject([
      ("format", .string(p.format)), ("rows", .array(p.rows.map(\.json))), ("problems", .array(p.problems.map(JSONValue.string))),
      ("account", p.account?.json), ("accounts", p.accounts.map { .array($0.map(JSONValue.string)) }), ("mapping", p.mapping?.json),
      ("header", p.header.map { .array($0.map(JSONValue.string)) }),
    ]))
  }
  /// The TS's own parse functions return no `format`: the fixture's objects are compared without it.
  func withoutFormat(_ v: JSONValue) -> JSONValue {
    guard case .object(var o) = v else { return v }
    o["format"] = nil
    return .object(o)
  }

  @Test func norma43() {
    for c in fx["isNorma43"]!.array! { #expect(isNorma43(c[0]!.string!) == c[1]!.bool!) }
    for c in fx["norma43"]!.array! {
      expectSame(withoutFormat(json(parseNorma43(c["text"]!.string!, pick: c["pick"]?.string))), c["output"], "pick \(c["pick"]!.stringify())")
    }
    expectSame(withoutFormat(json(parseNorma43("hola\n"))), fx["notNorma43"])
  }

  @Test func csv() {
    for (name, c) in fx["csv"]!.object! {
      let text = c["text"]!.string!
      let rows = parseCsv(text)
      expectSame(.array(rows.map { .array($0.map(JSONValue.string)) }), c["rows"], "\(name) rows")
      expectSame(guessMapping(rows)?.json ?? .null, c["mapping"], "\(name) mapping")
      expectSame(json(parseStatement(text)), c["parsed"], "\(name) parsed")
    }
    let u = fx["userMapping"]!
    let mapping: CsvMapping = decode(u["mapping"])
    expectSame(json(parseStatement(u["text"]!.string!, mapping: mapping, currency: u["currency"]!.string!)), u["output"])
    expectSame(json(parseStatement(fx["csv"]!["us"]!["text"]!.string!, currency: "USD")), fx["statementCurrency"])
    // A card's file, and columns sent back with or without `negate`.
    for (n, c) in fx["cards"]!.array!.enumerated() {
      let m: CsvMapping? = c["mapping"] == .null ? nil : decode(c["mapping"])
      expectSame(json(parseStatement(c["text"]!.string!, mapping: m, card: c["card"]!.bool!)), c["output"], "card \(n)")
    }
  }

  @Test func backwards() {
    let b = fx["backwards"]!
    let ts = b["ts"]!.array!.map { t in (id: t["id"]!.string!, account: t["account"]!.string!, amount: t["amount"]!.int, importId: t["importId"]?.string, bookingDate: t["bookingDate"]!.string!) }
    expectSame(try! JSONValue.parse(JSONEncoder().encode(backwardsImports(ts, cards: Set(b["cards"]!.array!.map { $0.string! })))), b["output"])
    for c in fx["turnedRound"]!.array! {
      let t = c[0]!, o = t["original"].flatMap { $0 == .null ? nil : Money(currency: $0["currency"]!.string!, amount: $0["amount"]!.int) }
      expectSame(.object(turnedRound(amount: t["amount"]!.int, original: o, externalId: t["externalId"]?.string, bookingDate: t["bookingDate"]!.string!)), c[1], "\(t)")
    }
  }

  @Test func datesAndText() {
    for c in fx["readDate"]!.array! { #expect(readDate(c[0]!.string!, c[1]!.string!) == c[2]!.string!, "\(c)") }
    for c in fx["statementText"]!.array! {
      #expect(statementText(Data(c[0]!.array!.map { UInt8($0.number!) })) == c[1]!.string!, "\(c)")
    }
  }
}

/// analysis.ts's payee helpers (Payees.swift) and money.ts's own categories, against money.json.
@Suite struct PayeeTests {
  let fx = fixture("money")
  func txn(_ v: JSONValue, kind: String = "payment", amount: Double = -1) -> Txn {
    decode(["id": "x", "account": "a", "externalId": "x", "kind": .string(kind), "status": "booked", "amount": .number(amount), "currency": "EUR",
            "bookingDate": "2026-01-01", "description": v["description"] ?? "", "counterparty": v["counterparty"] ?? "", "tags": [], "note": ""])
  }

  @Test func payees() {
    for c in fx["payees"]!.array! {
      let t = txn(c[0]!)
      #expect([payeeOf(t), merchantKey(t), payeeKey(t)] == [c[1]!.string!, c[2]!.string!, c[3]!.string!], "\(c[0]!)")
    }
  }

  @Test func companies() {
    for c in fx["companyKeys"]!.array! {
      #expect(companyKeys(c[0]!.array!.map { $0.string! }, c[1]!.string!) == c[2]!.array!.map { $0.string! }, "\(c[1]!)")
    }
    // A search's payees by name («CARREF AUGUSTA», named Carrefour): sameCompany is companyKeys over every key at once.
    let keys: Set = ["carref", "carref augusta", "carref madrid", "carrefour", "uber eats", "ana garcia"]
    for named: Set in [["carref augusta"], ["uber eats", "ana garcia"], ["carrefour"], ["carref"]] {
      #expect(keys.filter(sameCompany(as: named, among: keys)) == Set(named.flatMap { companyKeys(keys, $0) }), "\(named)")
    }
    #expect(keys.filter(sameCompany(as: ["carref augusta"], among: keys)) == Set(["carref", "carref augusta", "carref madrid"]))
    let ts: [Txn] = decode(fx["similarTxns"]!["ts"])
    let keysOf = { companyKeys(ts.map(payeeKey), $0) }
    for c in fx["similarTxns"]!["cases"]!.array! {
      let got = similarTxns(ts, c[0]!.array!.map { $0.string! }, category: c[1]!["category"]?.string,
                            subcategories: c[1]!["subcategories"]?.array?.map { $0.string! } ?? [], keysOf: keysOf)
      #expect(got.map(\.id) == c[2]!.array!.map { $0.string! }, "\(c[0]!) \(c[1]!)")
    }
    let m = fx["merchantCategories"]!
    let merchants = m["profiles"]!.array!.filter { $0["applyAll"]?.bool == true }.map { (key: $0["key"]!.string!, categories: $0["categories"]!.array!.map { $0.string! }) }
    let got = merchantCategories(decode(m["ts"]), merchants, keysOf: keysOf)
    expectSame(.array(got.map { [.string($0.id), $0.category.map(JSONValue.string) ?? .null, .array($0.subcategories.map(JSONValue.string))] }), m["output"])
  }

  @Test func rhythm() {
    for c in fx["cadence"]!.array! {
      let rs = c[0]!.array!.map { (date: $0["date"]!.string!, amount: $0["amount"]!.number!) }
      let got = cadence(rs, today: "2026-12-16")
      guard let want = c[1], want != .null else { #expect(got == nil, "\(c[0]!)"); continue }
      #expect(got?.every.rawValue == want["every"]?.string && got?.perMonth == want["perMonth"]?.number && got?.gap == want["gap"]?.number
        && got?.amount == want["amount"]?.number && got?.active == want["active"]?.bool && got?.next == want["next"]?.string, "\(c[0]!)")
      #expect(got?.change?.from == want["change"]?["from"]?.number && got?.change?.to == want["change"]?["to"]?.number)
    }
  }

  @Test func history() throws {
    for c in fx["payeeHistory"]!.array! {
      let ts: [Txn] = decode(c["ts"])
      let got = payeeHistory(ts, today: "2026-12-16")
      let json = try got.map { try JSONValue.parse(JSONEncoder().encode($0)) } ?? .null
      expectSame(json, c["output"], "\(ts.map(\.id))")
    }
  }

  @Test func buckets() {
    for c in fx["bucketOf"]!.array! {
      let t = txn([:], kind: c[0]!.string!, amount: c[1]!.number!)
      #expect(bucketOf(t, c[2]!.string).rawValue == c[3]!.string!, "\(c)")
    }
  }

  @Test func userCategories() {
    for c in fx["categoryId"]!.array! { #expect(categoryId(c[0]!.string!) == c[1]!.string!, "\(c[0]!)") }
    for c in fx["cleanCategories"]!.array! {
      #expect(cleanCategories(c[0]).map { [$0.id, $0.label, $0.icon, $0.color ?? ""] }
        == c[1]!.array!.map { [$0["id"]!.string!, $0["label"]!.string!, $0["icon"]!.string!, $0["color"]?.string ?? ""] }, "\(c[0]!)")
    }
  }
}
