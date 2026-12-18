import FinanceCore
import Foundation

// Accounts and movements (Cuentas, Movimientos, Importar extracto). In server mode they're the server's
// (`/api/accounts`, `/api/transactions`, `/api/imports/*`); on the device and in the demo, `MoneyBook` does what those
// routes do for manual accounts and CSV / Norma 43 files (server/utils/accounts.ts, imports.ts).

/// One statement file going into an account: the same fields as the web's multipart upload.
public struct ImportRequest: Sendable {
  public var data: Data
  public var fileName: String
  /// An account's id, or "new": then `name`, `type` and `currency` (empty: what the statement says).
  public var account = "new"
  public var name = ""
  public var type: AccountType = .checking
  public var currency = ""
  /// A new account's bank, if said.
  public var institution = ""
  /// A CSV's columns, as the user chose them; nil = guessed.
  public var mapping: CsvMapping?
  /// A Norma 43 file's account (its last four digits).
  public var pick: String?

  public init(data: Data, fileName: String) { self.data = data; self.fileName = fileName }

  public var fields: [(String, String)] {
    var f = [("account", account)]
    if account == "new" { f += [("name", name), ("type", type.rawValue), ("currency", currency)] + (institution.isEmpty ? [] : [("institution", institution)]) }
    if let mapping { f.append(("mapping", mapping.json.stringify())) }
    if let pick { f.append(("pick", pick)) }
    return f
  }
}

/// A statement read, not stored: `POST /api/imports/preview`.
public struct ImportPreview: Sendable {
  /// csv, n43 or pdf.
  public var format: String
  public var header: [String]?
  public var mapping: CsvMapping?
  /// A Norma 43 file with several accounts: their last four digits, to pick one.
  public var accounts: [String]?
  /// What a Norma 43 file says about its account.
  public var statement: StatementAccount?
  public var count: Int
  public var from: String, to: String
  public var problems: [String]
  /// How many the account has already.
  public var duplicates: Int
  /// The first 50.
  public var rows: [Incoming]

  public init(format: String, header: [String]? = nil, mapping: CsvMapping? = nil, accounts: [String]? = nil, statement: StatementAccount? = nil,
              count: Int, from: String, to: String, problems: [String], duplicates: Int, rows: [Incoming]) {
    self.format = format; self.header = header; self.mapping = mapping; self.accounts = accounts; self.statement = statement
    self.count = count; self.from = from; self.to = to; self.problems = problems; self.duplicates = duplicates; self.rows = rows
  }

  init(_ j: JSONValue) {
    format = j["format"]?.string ?? "csv"
    header = j["header"]?.array?.compactMap(\.string)
    mapping = try? decodeJSON(j["mapping"])
    accounts = j["accounts"]?.array?.compactMap(\.string)
    statement = try? decodeJSON(j["statement"])
    count = Int(j["count"]?.number ?? 0)
    from = j["from"]?.string ?? ""
    to = j["to"]?.string ?? ""
    problems = j["problems"]?.array?.compactMap(\.string) ?? []
    duplicates = Int(j["duplicates"]?.number ?? 0)
    rows = (j["rows"]?.array ?? []).compactMap(incoming)
  }
}

/// `POST /api/imports/commit`.
public struct ImportResult: Sendable {
  public var inserted = 0, updated = 0, removed = 0, skipped = 0
  public var account: Account?
  public init() {}
  init(_ j: JSONValue) {
    inserted = Int(j["inserted"]?.number ?? 0); updated = Int(j["updated"]?.number ?? 0)
    removed = Int(j["removed"]?.number ?? 0); skipped = Int(j["skipped"]?.number ?? 0)
    account = try? decodeJSON(j["account"])
  }
}

func decodeJSON<T: Decodable>(_ v: JSONValue?) throws -> T {
  try JSONDecoder().decode(T.self, from: Data((v ?? .null).stringify().utf8))
}

func encodeJSON(_ v: some Encodable) throws -> JSONValue { try JSONValue.parse(JSONEncoder().encode(v)) }

/// A row as the server sends it (some fields left out) → `Incoming`.
func incoming(_ v: JSONValue) -> Incoming? {
  guard case .object(var o) = v else { return nil }
  o["id"] = .string("")
  return (try? decodeJSON(.object(o)) as Txn)?.incoming
}

/// `value` with `patch`'s keys set (a JSON merge, as Parse does with a PUT).
func patched<T: Codable>(_ value: T, _ patch: JSONObject) throws -> T {
  guard case .object(var o) = try encodeJSON(value) else { return value }
  for (k, v) in patch { o[k] = v }
  return try decodeJSON(.object(o))
}

/// The manual-account and import routes, on arrays: the device's store and the demo keep one.
public struct MoneyBook: Sendable, Equatable {
  public var accounts: [Account] = []
  public var txns: [Txn] = []
  public init(accounts: [Account] = [], txns: [Txn] = []) { self.accounts = accounts; self.txns = txns }

  /// `POST /api/accounts` (id nil) or `PUT /api/accounts/:id`.
  public mutating func save(account body: JSONValue, id: String?) throws -> Account {
    var patch = try cleanAccount(body, partial: id != nil)
    let now = isoString(.now)
    guard let id else {
      var a = try patched(Account(id: newId(), name: ""), patch)
      a.updatedAt = now
      accounts.append(a)
      return a
    }
    guard let i = accounts.firstIndex(where: { $0.id == id }) else { throw FinanceError(String(localized: "Cuenta no encontrada")) }
    if body["cashAccount"] != nil {
      guard accounts[i].type == .brokerage else { throw FinanceError(String(localized: "Solo una cartera de inversión tiene cuenta de efectivo")) }
      let cash = body["cashAccount"]?.string.flatMap { c in accounts.first { $0.id == c } }
      if let cash, cash.type == .brokerage || cash.id == id { throw FinanceError(String(localized: "La cuenta de efectivo no puede ser una cartera")) }
      patch["cashAccount"] = cash.map { .string($0.id) } ?? .null
    }
    if patch["type"]?.string == accounts[i].type.rawValue { patch["type"] = nil }
    if accounts[i].provider != "manual" {
      // A bank's name, currency and balance are the bank's; its type is the user's to correct, and what a card or a
      // loan owes turns negative.
      for k in ["name", "currency", "balance"] { patch[k] = nil }
      if let t = patch["type"]?.string {
        patch["typeByUser"] = .bool(true)
        if owes(AccountType(rawValue: t)) {
          if let b = accounts[i].balance { patch["balance"] = JSONValue(-abs(b)) }
          if let bs = accounts[i].balances { patch["balances"] = .array(bs.map { Money(currency: $0.currency, amount: -abs($0.amount)).json }) }
        }
      }
    } else if patch["balance"] != nil {
      patch["balanceAt"] = .string(now)
    }
    accounts[i] = try patched(accounts[i], patch)
    accounts[i].updatedAt = now
    return accounts[i]
  }

  /// `DELETE /api/accounts/:id`: the account and its movements.
  public mutating func delete(account id: String) {
    accounts.removeAll { $0.id == id }
    txns.removeAll { $0.account == id }
  }

  /// `PUT /api/transactions` without `similar` and `suggest`: category (as the user's), secondary categories, note, tags
  /// or kind.
  public mutating func edit(_ ids: [String], _ body: JSONValue) throws -> Int {
    let patch = try cleanTxnEdit(body)
    let set = Set(ids)
    guard !set.isEmpty, set.count <= 500 else { throw FinanceError(String(localized: "Elige entre 1 y 500 movimientos")) }
    guard txns.filter({ set.contains($0.id) }).count == set.count else { throw FinanceError(String(localized: "Movimiento no encontrado")) }
    let now = isoString(.now)
    for i in txns.indices where set.contains(txns[i].id) {
      var p = patch
      // Parse's AddUnique and Remove: one more or fewer secondary category on each, keeping the rest.
      if let op = p["subcategories"]?["__op"]?.string, let objects = p["subcategories"]?["objects"]?.array {
        let had = (txns[i].subcategories ?? []).map(JSONValue.string)
        p["subcategories"] = .array(op == "Remove" ? had.filter { !objects.contains($0) } : had + objects.filter { !had.contains($0) })
      }
      txns[i] = try patched(txns[i], p)
      txns[i].updatedAt = now
    }
    return set.count
  }

  /// `GET /api/imports/backwards`: statements stored in a card the wrong way round (backwardsImports).
  public func backwards() -> [BackwardsImport] {
    backwardsImports(txns.map { ($0.id, $0.account, $0.amount, $0.importId, $0.bookingDate) }, cards: Set(accounts.filter { $0.type == .card }.map(\.id)))
  }

  /// `POST /api/transactions/flip`: movements stored the wrong way round turned round (turnedRound). ponytail: they
  /// aren't filed again as on a server; the categories they have stay.
  public mutating func flip(_ ids: [String]) throws -> Int {
    let set = Set(ids)
    guard txns.filter({ set.contains($0.id) }).count == set.count else { throw FinanceError(String(localized: "Movimiento no encontrado")) }
    let now = isoString(.now)
    for i in txns.indices where set.contains(txns[i].id) {
      let t = txns[i]
      txns[i] = try patched(t, turnedRound(amount: t.amount, original: t.original, externalId: t.externalId, bookingDate: t.bookingDate))
      txns[i].updatedAt = now
    }
    return set.count
  }

  /// The file read for `request`: its movements, their first and last day, and the account they go into.
  private func read(_ r: ImportRequest) throws -> (s: ParsedStatement, from: String, to: String, target: Account?) {
    guard !r.data.isEmpty else { throw FinanceError(String(localized: "Sube un extracto (CSV, Norma 43 o PDF)")) }
    guard r.data.count <= 10_000_000 else { throw FinanceError(String(localized: "El fichero supera 10 MB")) }
    var target: Account?
    if !r.account.isEmpty, r.account != "new" {
      guard let a = accounts.first(where: { $0.id == r.account }) else { throw FinanceError(String(localized: "Cuenta no encontrada")) }
      target = a
    }
    if r.data.starts(with: Data("%PDF-".utf8)) {
      throw FinanceError(String(localized: "Para leer un PDF hace falta un servidor de FinBites: importa el CSV o el Norma 43 del banco"))
    }
    let currency = target.flatMap { $0.currency == "XXX" ? nil : $0.currency } ?? "EUR"
    let s = parseStatement(statementText(r.data), mapping: r.mapping, account: r.pick, currency: currency, card: (target?.type ?? r.type) == .card)
    guard s.rows.count <= 20_000 else { throw FinanceError(String(localized: "Demasiados movimientos en un fichero: divídelo por años")) }
    let days = s.rows.map(\.bookingDate).sorted()
    return (s, days.first ?? "", days.last ?? "", target)
  }

  /// `POST /api/imports/preview`.
  public func preview(_ r: ImportRequest) throws -> ImportPreview {
    let (s, from, to, target) = try read(r)
    var duplicates = 0
    if let target {
      let ids = Set(txns.filter { $0.account == target.id && $0.bookingDate >= from && $0.bookingDate <= to }.map(\.externalId))
      duplicates = s.rows.filter { ids.contains($0.externalId) }.count
    }
    return ImportPreview(format: s.format, header: s.header, mapping: s.mapping, accounts: s.accounts, statement: s.account,
                         count: s.rows.count, from: from, to: to, problems: s.problems, duplicates: duplicates, rows: Array(s.rows.prefix(50)))
  }

  /// `POST /api/imports/commit`: the movements merged into the account (`mergeTransactions`), a new account made
  /// first when asked; a Norma 43 file's closing balance becomes the account's when it's the newest known.
  public mutating func commit(_ r: ImportRequest) throws -> ImportResult {
    let (s, from, _, target) = try read(r)
    guard !s.rows.isEmpty else { throw FinanceError(s.problems.first ?? String(localized: "No hay movimientos en el fichero")) }
    let n43 = s.account
    var account = try target ?? {
      let body: JSONValue = ["name": .string(r.name.isEmpty ? n43?.name ?? "Cuenta importada" : r.name), "type": .string(r.type.rawValue),
                             "currency": .string(r.currency.isEmpty ? n43?.currency ?? s.rows[0].currency : r.currency)]
      var a = try patched(Account(id: newId(), name: ""), try cleanAccount(body, partial: false))
      a.mask = n43?.mask
      if !r.institution.isEmpty { a.institution = Institution(name: String(r.institution.prefix(80))) }
      return a
    }()
    let since = dayNumber(from).map { dayString($0 - 7) } ?? from
    let m = mergeTransactions(txns.filter { $0.account == account.id && $0.bookingDate >= since }, s.rows, from: from)
    let importId = UUID().uuidString, now = isoString(.now)
    for n in m.insert {
      var t = Txn(id: newId(), account: account.id, n.incoming)
      t.category = n.category; t.categorySource = n.categorySource; t.note = n.note ?? ""; t.tags = n.tags ?? []; t.subcategories = n.subcategories
      t.importId = importId; t.updatedAt = now
      txns.append(t)
    }
    for u in m.update {
      guard let i = txns.firstIndex(where: { $0.id == u.id }) else { continue }
      txns[i] = try patched(txns[i], u.patch)
      txns[i].updatedAt = now
    }
    let gone = Set(m.remove)
    txns.removeAll { gone.contains($0.id) }

    account.imports = Array(([ImportRecord(at: now, fileName: String(r.fileName.prefix(200)), imported: m.insert.count,
                                           skipped: s.rows.count - m.insert.count, id: importId)] + (account.imports ?? [])).prefix(20))
    if let n43 {
      if account.mask == nil { account.mask = n43.mask }
      // ponytail: no balance history on the device (BalanceSnapshot); the closing balance only sets the account's.
      if let closing = n43.closing, !n43.to.isEmpty, (account.balanceAt.map { n43.to >= String($0.prefix(10)) } ?? true) {
        account.balance = closing
        account.balanceAt = n43.to
      }
    }
    account.updatedAt = now
    if let i = accounts.firstIndex(where: { $0.id == account.id }) { accounts[i] = account } else { accounts.append(account) }
    var out = ImportResult()
    out.inserted = m.insert.count; out.updated = m.update.count; out.removed = m.remove.count
    out.skipped = s.rows.count - m.insert.count; out.account = account
    return out
  }
}

/// Newest first, then by id: how every store lists movements.
func newestFirst(_ a: Txn, _ b: Txn) -> Bool { (a.bookingDate, a.id) > (b.bookingDate, b.id) }

extension MoneyBook {
  /// "Ver una demo" and previews: made-up accounts and three months of made-up movements ending `today`.
  public static func demo(today: Date = .now) -> MoneyBook {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    let day = { (monthsAgo: Int, d: Int) -> String in
      let m = cal.date(byAdding: .month, value: -monthsAgo, to: today)!
      var c = cal.dateComponents([.year, .month], from: m)
      c.day = min(d, cal.range(of: .day, in: .month, for: m)!.count)
      return isoString(cal.date(from: c)!).prefix(10).description
    }
    var main = Account(id: "demo-nomina", name: "Cuenta nómina", balance: 245_031)
    main.institution = Institution(name: "Banco Demo")
    main.mask = "1234"
    main.balanceAt = day(0, 1)
    var card = Account(id: "demo-tarjeta", name: "Tarjeta de crédito", type: .card, balance: -32_050)
    card.institution = Institution(name: "Banco Demo")
    var wallet = Account(id: "demo-paypal", name: "PayPal", type: .wallet, currency: "XXX")
    wallet.balances = [Money(currency: "EUR", amount: 4_210), Money(currency: "USD", amount: 1_999)]
    let accounts = [main, Account(id: "demo-ahorro", name: "Ahorro", type: .savings, balance: 1_200_000), card, wallet,
                    Account(id: "demo-efectivo", name: "Efectivo", type: .cash, balance: 8_000)]
    // (account, months ago, day, amount, description, counterparty, category)
    let rows: [(String, Int, Int, Int, String, String, String)] = (0..<3).flatMap { m in [
      ("demo-nomina", m, 28, 210_000, "NOMINA ACME SL", "Acme SL", "ingresos"),
      ("demo-nomina", m, 2, -85_000, "RECIBO ALQUILER", "Inmobiliaria Sol", "vivienda"),
      ("demo-nomina", m, 5, -6_230, "COMPRA MERCADONA", "Mercadona", "supermercado"),
      ("demo-nomina", m, 12, -4_815, "COMPRA LIDL", "Lidl", "supermercado"),
      ("demo-nomina", m, 15, -20_000, "TRASPASO A AHORRO", "", "ahorro"),
      ("demo-ahorro", m, 15, 20_000, "TRASPASO DESDE NOMINA", "", "ahorro"),
      ("demo-tarjeta", m, 8, -1_299, "NETFLIX.COM", "Netflix", "suscripciones"),
      ("demo-tarjeta", m, 18, -3_450, "RESTAURANTE LA PLAZA", "La Plaza", "restaurantes"),
      ("demo-tarjeta", m, 21, -2_890, "GASOLINERA REPSOL", "Repsol", "transporte"),
      ("demo-nomina", m, 25, 32_050 - m * 1_000, "PAGO TARJETA", "", "transferencias"),
    ] }
    var txns = rows.enumerated().map { i, r in
      var t = Txn(id: "demo-t\(i)", account: r.0, Incoming(externalId: "demo-\(i)", amount: r.3, bookingDate: day(r.1, r.2),
                                                         description: r.4, counterparty: r.5))
      t.category = r.6
      t.categorySource = "rule"
      return t
    }
    var abroad = Txn(id: "demo-usd", account: "demo-tarjeta", Incoming(externalId: "demo-usd", amount: -920, original: Money(currency: "USD", amount: -1_000),
                                                                      bookingDate: day(1, 10), description: "AMAZON.COM SEATTLE", counterparty: "Amazon"))
    abroad.category = "compras"
    txns.append(abroad)
    return MoneyBook(accounts: accounts, txns: txns.filter { $0.bookingDate <= isoString(today).prefix(10).description })
  }
}
