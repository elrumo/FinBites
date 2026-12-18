import Foundation

// shared/utils/statements.ts: bank statements a user downloads → movements, with what's wrong with any row. Norma 43
// and CSV, read on the device; a PDF is read by the server's AI (server mode only). Checked against
// apple/fixtures/statements.json. Positions and lengths are JS string ones (UTF-16 code units).

/// What a statement says about its account, when it says it (Norma 43). nil balances: the file didn't say one.
public struct StatementAccount: Sendable, Hashable, Codable {
  public var bank, mask, currency, name, from, to: String
  public var opening: Int?
  public var closing: Int?
  public var type: AccountType?

  public var json: JSONValue {
    .object(JSONObject([("bank", .string(bank)), ("mask", .string(mask)), ("currency", .string(currency)), ("name", .string(name)),
                        ("from", .string(from)), ("to", .string(to)), ("opening", .number(opening.map(Double.init) ?? .nan)),
                        ("closing", .number(closing.map(Double.init) ?? .nan)), ("type", type.map { .string($0.rawValue) })]))
  }
}

/// Which column holds what: indexes into the header row; `amount`, or `debit` and/or `credit` (Cargo / Abono).
public struct CsvMapping: Codable, Sendable, Hashable {
  public var header: Int
  public var date: Int
  public var valueDate: Int?
  public var description: Int
  public var counterparty: Int?
  public var amount: Int?
  public var debit: Int?
  public var credit: Int?
  public var currency: Int?
  /// Currency of every row when no column says it.
  public var defaultCurrency: String?
  /// "." or ","
  public var decimal: String = "."
  /// dmy, mdy or ymd
  public var dates: String = "dmy"
  /// n26 or degiro: a preset that also says each row's kind.
  public var preset: String?
  /// The amount column has what's spent as positive and what comes in as negative (a card's file: Amex's).
  public var negate: Bool?

  public init(header: Int, date: Int, description: Int, amount: Int? = nil) {
    self.header = header; self.date = date; self.description = description; self.amount = amount
  }

  public var json: JSONValue {
    let n = { (i: Int?) in i.map { JSONValue($0) } }
    return .object(JSONObject([
      ("header", JSONValue(header)), ("decimal", .string(decimal)), ("dates", .string(dates)), ("date", JSONValue(date)),
      ("valueDate", n(valueDate)), ("description", JSONValue(description)), ("counterparty", n(counterparty)), ("amount", n(amount)),
      ("debit", n(debit)), ("credit", n(credit)), ("currency", n(currency)), ("defaultCurrency", defaultCurrency.map(JSONValue.string)),
      ("preset", preset.map(JSONValue.string)), ("negate", negate.map(JSONValue.bool)),
    ]))
  }
}

public struct ParsedStatement: Sendable {
  /// n43 or csv.
  public var format: String
  public var rows: [Incoming] = []
  public var problems: [String] = []
  public var account: StatementAccount?
  /// Norma 43: the last 4 digits of every account in the file.
  public var accounts: [String]?
  public var mapping: CsvMapping?
  public var header: [String]?
}

/// JS string slicing on UTF-16 code units, clamped.
private func slice(_ u: [UInt16], _ a: Int, _ b: Int? = nil) -> String {
  let lo = min(a, u.count), hi = max(lo, min(b ?? u.count, u.count))
  return String(decoding: u[lo..<hi], as: UTF16.self)
}
private func unit(_ u: [UInt16], _ i: Int) -> String { slice(u, i, i + 1) }
private func dropBOM(_ s: String) -> String { s.hasPrefix("\u{FEFF}") ? String(s.unicodeScalars.dropFirst()) : s }
/// `text.split(/\r?\n/)`, on scalars (a Swift Character holds "\r\n" whole).
private func lines(_ s: String) -> [String] {
  s.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { l in
    String(String.UnicodeScalarView(l.last == "\r" ? l.dropLast() : l))
  }
}
private func isDigit(_ c: Character) -> Bool { c.isASCII && c.isNumber }

// MARK: - Norma 43

private let ISO_NUMERIC = ["978": "EUR", "840": "USD", "826": "GBP", "756": "CHF", "392": "JPY", "124": "CAD", "036": "AUD", "752": "SEK", "578": "NOK", "208": "DKK", "985": "PLN"]

/// YYMMDD → YYYY-MM-DD (two-digit years: 70–99 are 19xx).
private func n43Date(_ s: String) -> String {
  guard s.count == 6, s.allSatisfy(isDigit), s != "000000" else { return "" }
  let yy = Int(s.prefix(2))!
  return "\(yy >= 70 ? "19" : "20")\(s.prefix(2))-\(s.dropFirst(2).prefix(2))-\(s.suffix(2))"
}

public func isNorma43(_ text: String) -> Bool {
  // /^11\d{18}\d{12}[12]\d{14}\d{3}/
  let u = Array(dropBOM(text).prefix(50))
  guard u.count == 50, u[0] == "1", u[1] == "1" else { return false }
  return u.enumerated().allSatisfy { i, c in i == 32 ? c == "1" || c == "2" : isDigit(c) }
}

/// A Norma 43 file → its movements. A file may hold several accounts: `pick` says which (its last 4 digits), else the
/// first, and `accounts` lists them all. Amounts have 2 decimals; 1 = debe (out), 2 = haber (in).
public func parseNorma43(_ text: String, pick: String? = nil) -> ParsedStatement {
  var out = ParsedStatement(format: "n43", accounts: [])
  var accounts: [String] = [], account: StatementAccount?, current = false, total = 0
  var rows: [(row: Incoming, reference: String)] = [], last: Int?
  for (i, l) in lines(dropBOM(text)).filter({ !jsTrim($0).isEmpty }).enumerated() {
    let u = Array(l.utf16)
    let type = slice(u, 0, 2)
    if type == "11" {
      let mask = slice(u, 16, 20)
      accounts.append(mask)
      current = account == nil && (pick == nil || pick == mask)
      if !current { continue }
      let currency = ISO_NUMERIC[slice(u, 47, 50)]
      if currency == nil { out.problems.append("Divisa \(slice(u, 47, 50)) desconocida: se toma EUR") }
      let sign = unit(u, 32) == "1" ? -1.0 : 1
      account = StatementAccount(bank: slice(u, 2, 6), mask: mask, currency: currency ?? "EUR", name: jsTrim(slice(u, 51, 77)),
                                 from: n43Date(slice(u, 20, 26)), to: n43Date(slice(u, 26, 32)),
                                 opening: safeInt(sign * jsNumber(string: slice(u, 33, 47))), closing: nil)
    } else if !current {
      continue
    } else if type == "22" {
      let date = n43Date(slice(u, 10, 16))
      guard !date.isEmpty, let amount = safeInt((unit(u, 27) == "1" ? -1 : 1) * jsNumber(string: slice(u, 28, 42))) else {
        out.problems.append("Línea \(i + 1): movimiento ilegible"); last = nil; continue
      }
      let common = slice(u, 22, 24)
      let kind: TxnKind = common == "09" ? (amount < 0 ? .buy : .sell) : common == "17" ? (amount < 0 ? .fee : .interest) : common == "08" ? .dividend : .payment
      // The reference fields are the bank's: often a card number, a receipt or nothing. The text comes in records 23.
      let reference = jsTrim("\(jsTrim(slice(u, 42, 52))) \(jsTrim(slice(u, 52, 64))) \(jsTrim(slice(u, 64, 80)))")
      let value = n43Date(slice(u, 16, 22))
      rows.append((Incoming(kind: kind, amount: amount, currency: account!.currency, bookingDate: date, valueDate: value.isEmpty ? nil : value, description: ""), reference))
      total += amount
      last = rows.count - 1
    } else if type == "23", let li = last {
      let text = jsTrim("\(jsTrim(slice(u, 4, 42))) \(jsTrim(slice(u, 42, 80)))")
      // 01 is usually who or what; the rest add to it.
      if slice(u, 2, 4) == "01" && rows[li].row.counterparty.isEmpty { rows[li].row.counterparty = jsTrim(slice(u, 4, 42)) }
      rows[li].row.description = jsTrim("\(rows[li].row.description) \(text)")
    } else if type == "24", let li = last {
      if let currency = ISO_NUMERIC[slice(u, 4, 7)], let n = safeInt(jsNumber(string: slice(u, 7, 21))) {
        rows[li].row.original = Money(currency: currency, amount: rows[li].row.amount.signum() * n)
      }
    } else if type == "33" {
      account!.closing = safeInt((unit(u, 58) == "1" ? -1 : 1) * jsNumber(string: slice(u, 59, 73)))
      current = false
    }
  }
  out.accounts = accounts
  guard let account else {
    out.problems = [pick.map { "No hay ninguna cuenta acabada en \($0) en el fichero" } ?? "No es un fichero Norma 43"]
    return out
  }
  // The statement checks itself: the opening balance plus its movements is the closing one.
  if let closing = account.closing, account.opening.map({ $0 + total }) != closing {
    out.problems.append("El saldo final no cuadra con los movimientos: puede faltar alguno")
  }
  out.account = account
  out.rows = keyRows(rows.map { r in
    var row = r.row
    if row.description.isEmpty { row.description = r.reference.isEmpty ? "Movimiento" : r.reference }
    return row
  })
  return out
}

// MARK: - CSV

/// CSV text → rows of cells, one per line (a blank line is [""]). Quotes, quoted separators and line breaks, "" inside
/// quotes; the separator is guessed.
public func parseCsv(_ input: String, separator: Character? = nil) -> [[String]] {
  let text = dropBOM(input)
  let sep = (separator ?? guessSeparator(text)).unicodeScalars.first!
  var rows: [[String]] = [], row: [String] = [], cell = String.UnicodeScalarView(), quoted = false
  let u = Array(text.unicodeScalars)
  var i = 0
  while i < u.count {
    let c = u[i]
    if quoted {
      if c == "\"" && i + 1 < u.count && u[i + 1] == "\"" { cell.append("\""); i += 1 }
      else if c == "\"" { quoted = false }
      else { cell.append(c) }
    } else if c == "\"" && jsTrim(String(cell)).isEmpty { quoted = true; cell = String.UnicodeScalarView() }
    else if c == sep { row.append(String(cell)); cell = String.UnicodeScalarView() }
    else if c == "\n" || c == "\r" {
      if c == "\r" && i + 1 < u.count && u[i + 1] == "\n" { i += 1 }
      row.append(String(cell)); cell = String.UnicodeScalarView()
      rows.append(row.map(jsTrim)) // blank lines too, so a row's index is its line in the file
      row = []
    } else { cell.append(c) }
    i += 1
  }
  row.append(String(cell))
  if row.contains(where: { !jsTrim($0).isEmpty }) { rows.append(row.map(jsTrim)) }
  return rows
}

private func guessSeparator(_ text: String) -> Character {
  // The first 15 lines with /"[^"]*"/g taken out: what's quoted may hold any separator.
  var head: [Unicode.Scalar] = [], open: [Unicode.Scalar]?
  for u in lines(text).prefix(15).joined(separator: "\n").unicodeScalars {
    if u == "\"" { if open == nil { open = [u] } else { open = nil }; continue }
    if open != nil { open!.append(u) } else { head.append(u) }
  }
  head += open ?? [] // an unclosed quote stays
  // The most common of these; a tie goes to the first.
  var best: (Character, Int) = (";", -1)
  for s in [";", "\t", ",", "|"] as [Unicode.Scalar] {
    let n = head.filter { $0 == s }.count
    if n > best.1 { best = (Character(s), n) }
  }
  return best.0
}

/// The column names guessMapping knows (the TS's regular expressions, case-insensitive).
private let COLUMNS: [(String, String)] = [
  ("date", #"^(fecha( de)?( (operaci[oó]n|contable|movimiento|reserva))?|f\.? ?(operaci[oó]n|contable)|date|booking date|transaction date|datum|buchungstag)$"#),
  ("valueDate", #"^(fecha( de)? valor|f\.? ?valor|value date|valuta|wertstellung)$"#),
  ("description", #"^(concepto|descripci[oó]n|description|payment reference|detalle|movimiento|observaciones|referencia|verwendungszweck|reference|memo)$"#),
  ("counterparty", #"^(beneficiario|ordenante|beneficiario ?/ ?ordenante|payee|partner name|comercio|merchant|contraparte|counterparty|name|empf[aä]nger)$"#),
  ("amount", #"^(importe( \(?eur\)?)?|amount( \(eur\))?|cantidad|variaci[oó]n|change|betrag)$"#),
  ("debit", #"^(cargo|cargos|debe|debit|salidas?|gastos?)$"#),
  ("credit", #"^(abono|abonos|haber|credit|entradas?|ingresos?)$"#),
  ("currency", #"^(divisa|moneda|currency|w[aä]hrung)$"#),
]

/// `s.replace(/\s+/g, ' ').trim()`.
private func squeeze(_ s: String) -> String {
  var out = String.UnicodeScalarView(), gap = false
  for u in s.unicodeScalars {
    if u.properties.isWhitespace || u == "\u{FEFF}" { gap = true; continue }
    if gap { out.append(" "); gap = false }
    out.append(u)
  }
  return jsTrim(String(out))
}

/// Amex's export, in Spanish or English: its column of how a charge shows on the statement.
private let AMEX = #"^(aparece en su estado de cuenta como|appears on your statement as)$"#

/// The header row (among the first 25: many banks put a title and the account first) and the columns in it, guessed.
/// `card`: the file goes into a credit card, whose movements are mostly purchases, so one amount column that is mostly
/// positive has the signs the other way round (as Amex's always has).
public func guessMapping(_ rows: [[String]], card: Bool = false) -> CsvMapping? {
  for h in 0..<min(rows.count, 25) {
    let cells = rows[h].map(squeeze)
    var m: [String: Int] = [:]
    for (k, pattern) in COLUMNS {
      let re = try! Regex(pattern).ignoresCase()
      if let i = cells.firstIndex(where: { $0.wholeMatch(of: re) != nil }) { m[k] = i }
    }
    guard let date = m["date"], m["amount"] != nil || m["debit"] != nil || m["credit"] != nil else { continue }
    let description = m["description"] ?? m["counterparty"] ?? (cells.indices.first { $0 != date && $0 != m["amount"] } ?? -1)
    let body = Array(rows[(h + 1)..<min(rows.count, h + 60)])
    let preset: String? = cells.contains("Partner Iban") || cells.contains("Partner Name") ? "n26"
      : cells.contains("ISIN") && cells.contains(where: { $0 == "Producto" || $0 == "Product" }) ? "degiro" : nil
    var out = CsvMapping(header: h, date: date, description: description, amount: m["amount"])
    out.valueDate = m["valueDate"]; out.counterparty = m["counterparty"]; out.debit = m["debit"]; out.credit = m["credit"]
    out.currency = m["currency"]; out.preset = preset
    // DEGIRO puts the change's currency in "Variación" and its amount in the unnamed column after it.
    if preset == "degiro", let a = out.amount { out.currency = a; out.amount = a + 1 }
    out.decimal = guessDecimal(body, [out.amount, out.debit, out.credit])
    out.dates = guessDates(body.map { date < $0.count ? $0[date] : "" })
    if spentPositive(rows, out, card: card) { out.negate = true }
    return out
  }
  return nil
}

/// Whether a file's amount column has what's spent as positive: Amex's (by its column of how a charge shows), or a
/// card's that is mostly positive (a card's movements are mostly purchases).
private func spentPositive(_ rows: [[String]], _ m: CsvMapping, card: Bool) -> Bool {
  guard let amount = m.amount else { return false }
  let amex = try! Regex(AMEX).ignoresCase()
  if m.header < rows.count, rows[m.header].contains(where: { squeeze($0).wholeMatch(of: amex) != nil }) { return true }
  let decimal: Character = m.decimal == "," ? "," : "."
  let signs = rows.dropFirst(m.header + 1).prefix(59).map { r in
    let v = toMinor(amount < r.count ? r[amount] : "", "EUR", decimal)
    return v.isNaN || v == 0 ? 0 : v > 0 ? 1 : -1
  }
  return card && signs.filter { $0 > 0 }.count > signs.filter { $0 < 0 }.count
}

/// /,\d{1,2}-?$/ (mark ",") or /\.\d{1,2}-?$/ (mark ".").
private func endsDecimal(_ v: String, _ mark: Character) -> Bool {
  var s = Substring(v)
  if s.hasSuffix("-") { s = s.dropLast() }
  guard let i = s.lastIndex(of: mark) else { return false }
  let tail = s[s.index(after: i)...]
  return (1...2).contains(tail.count) && tail.allSatisfy(isDigit)
}

private func guessDecimal(_ rows: [[String]], _ cols: [Int?]) -> String {
  var comma = 0, dot = 0
  for r in rows {
    for c in cols {
      let v = c.flatMap { $0 >= 0 && $0 < r.count ? r[$0] : nil } ?? ""
      if endsDecimal(v, ",") { comma += 1 } else if endsDecimal(v, ".") { dot += 1 }
    }
  }
  return comma > dot ? "," : "."
}

private func dateParts(_ v: String) -> [Substring] { v.split(omittingEmptySubsequences: false) { $0 == "-" || $0 == "/" || $0 == "." } }

private func guessDates(_ values: [String]) -> String {
  if values.contains(where: { v in v.prefix(4).count == 4 && v.prefix(4).allSatisfy(isDigit) && v.dropFirst(4).first.map { "-/.".contains($0) } == true }) { return "ymd" }
  // A first part over 12 is a day; a second over 12 means month first.
  return values.contains { v in let p = dateParts(v); return p.count > 1 && jsNumber(string: String(p[1])) > 12 } ? "mdy" : "dmy"
}

/// "15/03/2026", "2026-03-15", "15.03.26"… → YYYY-MM-DD, or "" if it isn't a date.
public func readDate(_ value: String, _ order: String) -> String {
  let first = jsTrim(value).split(omittingEmptySubsequences: false) { $0 == "T" || $0.unicodeScalars.allSatisfy { $0.properties.isWhitespace } }.first ?? ""
  let parts = dateParts(String(first)).map(String.init)
  guard parts.count == 3 else { return "" }
  var (y, m, d) = order == "ymd" ? (parts[0], parts[1], parts[2]) : order == "mdy" ? (parts[2], parts[0], parts[1]) : (parts[2], parts[1], parts[0])
  if y.utf16.count == 2 { y = "20" + y }
  let pad = { (s: String) in s.utf16.count < 2 ? String(repeating: "0", count: 2 - s.utf16.count) + s : s }
  let iso = "\(y)-\(pad(m))-\(pad(d))"
  return dayNumber(iso) != nil && iso.allSatisfy { isDigit($0) || $0 == "-" } ? iso : ""
}

/// What a DEGIRO cash movement is, from its description (Spanish or English).
private func degiroKind(_ text: String, _ amount: Int) -> TxnKind {
  if text.contains(/(?i)retenci[oó]n|withholding|impuesto|tax/) { return .tax }
  if text.contains(/(?i)dividendo|dividend/) { return .dividend }
  if text.contains(/(?i)inter[eé]s|interest/) { return .interest }
  if text.contains(/(?i)comisi[oó]n|costes|coste de|fee|commission|transaction (and\/or third )?costs?/) { return .fee }
  if text.prefixMatch(of: /(?i)compra|buy/) != nil { return .buy }
  if text.prefixMatch(of: /(?i)venta|sell/) != nil { return .sell }
  return amount < 0 && text.contains(/(?i)transfer|ingreso|deposit|retirada|withdraw/) ? .transfer : .payment
}

/// The rows of a CSV, with a mapping (guessMapping's or the user's), → movements. Rows that can't be read are skipped
/// and said.
public func readCsv(_ rows: [[String]], _ m: CsvMapping, currency: String = "EUR") -> ParsedStatement {
  var out = ParsedStatement(format: "csv")
  var list: [Incoming] = []
  let cell = { (r: [String], i: Int?) -> String in i.flatMap { $0 >= 0 && $0 < r.count ? jsTrim(r[$0]) : nil } ?? "" }
  let decimal: Character = m.decimal == "," ? "," : "."
  for (n, r) in rows.dropFirst(m.header + 1).enumerated() {
    let line = m.header + n + 2
    if !r.contains(where: { !$0.isEmpty }) { continue }
    let date = readDate(cell(r, m.date), m.dates)
    let fromColumn = cell(r, m.currency)
    let cur = (fromColumn.isEmpty ? (m.defaultCurrency.flatMap { $0.isEmpty ? nil : $0 } ?? currency) : fromColumn).uppercased()
    var amount = Double.nan
    if m.amount != nil {
      amount = toMinor(cell(r, m.amount), cur, decimal)
      if m.negate == true, !amount.isNaN, amount != 0 { amount = -amount }
    } else {
      // A debit column may hold the amount with or without its minus sign: out is always negative.
      let debit = cell(r, m.debit), credit = cell(r, m.credit)
      amount = !debit.isEmpty ? -abs(toMinor(debit, cur, decimal)) : !credit.isEmpty ? abs(toMinor(credit, cur, decimal)) : .nan
    }
    if date.isEmpty && cell(r, m.date).isEmpty && amount.isNaN { continue } // a blank or a totals line
    if date.isEmpty { out.problems.append("Línea \(line): fecha «\(cell(r, m.date))» no válida"); continue }
    guard let minor = safeInt(amount) else { out.problems.append("Línea \(line): importe no válido"); continue }
    if m.preset == "degiro" && minor == 0 { continue } // DEGIRO lists money-market sweeps of 0
    let d = cell(r, m.description), c = cell(r, m.counterparty)
    let description = !d.isEmpty ? d : !c.isEmpty ? c : "Movimiento"
    let value = readDate(cell(r, m.valueDate), m.dates)
    list.append(Incoming(kind: m.preset == "degiro" ? degiroKind(description, minor) : .payment, amount: minor,
                         currency: isCurrencyCode3(cur) ? cur : currency, bookingDate: date, valueDate: value.isEmpty ? nil : value,
                         description: jsSlice(description, 300), counterparty: m.counterparty != m.description ? jsSlice(c, 120) : ""))
  }
  if out.problems.count > 20 { out.problems = Array(out.problems.prefix(20)) + ["… y \(out.problems.count - 20) líneas más"] }
  out.rows = keyRows(list)
  return out
}

private func isCurrencyCode3(_ c: String) -> Bool { c.utf8.count == 3 && c.utf8.allSatisfy { (65...90).contains($0) } }

/// Any statement's text → its movements: Norma 43 when it is one, else CSV with the mapping given or guessed.
public func parseStatement(_ text: String, mapping: CsvMapping? = nil, account: String? = nil, currency: String = "EUR",
                           card: Bool = false) -> ParsedStatement {
  if isNorma43(text) { return parseNorma43(text, pick: account) }
  let rows = parseCsv(text)
  var given = mapping
  // Columns sent back without saying which way round the amounts are (the app dropped `negate` up to build 16) are
  // read as the guess would.
  if var m = given, m.negate == nil { m.negate = spentPositive(rows, m, card: card) ? true : nil; given = m }
  guard let m = given ?? guessMapping(rows, card: card) else {
    return ParsedStatement(format: "csv", problems: ["No encuentro las columnas de fecha e importe: elígelas tú"], header: rows.first)
  }
  var out = readCsv(rows, m, currency: currency)
  out.mapping = m
  out.header = m.header < rows.count ? rows[m.header] : nil
  return out
}

// MARK: - Read backwards

/// A movement stored with its sign the wrong way round (a card's file read before `negate`, or a PDF line misread) →
/// the fields that put it right: its amount and what it was abroad the other way, and a statement's key (keyOf) with
/// them, so importing that statement again finds it instead of adding it twice. A bank's own id stays.
public func turnedRound(amount: Int, original: Money?, externalId: String?, bookingDate: String) -> JSONObject {
  let key = "\(bookingDate)|\(amount)|"
  var out = JSONObject([("amount", JSONValue(-amount))])
  if var o = original { o.amount = -o.amount; out["original"] = o.json }
  if let e = externalId, e.hasPrefix(key) { out["externalId"] = .string("\(bookingDate)|\(-amount)|\(e.dropFirst(key.count))") }
  return out
}

/// A statement stored in a card the wrong way round (backwardsImports): its movements and their first and last day.
public struct BackwardsImport: Codable, Sendable, Hashable {
  public var importId: String
  public var account: String
  public var ids: [String]
  public var from: String
  public var to: String
}

/// Statements stored in a card the wrong way round: an import into one of `cards` with more money in than out, which a
/// card's purchases never give (5 movements or more). Each with its movements' ids and days, newest first.
public func backwardsImports(_ ts: [(id: String, account: String, amount: Int, importId: String?, bookingDate: String)],
                             cards: Set<String>) -> [BackwardsImport] {
  var order: [String] = [], by: [String: [(id: String, account: String, amount: Int, importId: String?, bookingDate: String)]] = [:]
  for t in ts {
    guard let i = t.importId, !i.isEmpty, cards.contains(t.account) else { continue }
    if by[i] == nil { order.append(i) }
    by[i, default: []].append(t)
  }
  let found = order.compactMap { i -> BackwardsImport? in
    let l = by[i]!
    guard l.count >= 5, l.filter({ $0.amount > 0 }).count > l.filter({ $0.amount < 0 }).count else { return nil }
    let days = l.map(\.bookingDate).sorted()
    return BackwardsImport(importId: i, account: l[0].account, ids: l.map(\.id), from: days[0], to: days[days.count - 1])
  }
  return stableSorted(found, by: { $0.to > $1.to })
}

private let CP1252: [UInt32] = [0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F,
                                0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178]

/// A statement file's bytes → text: UTF-8, or Windows-1252 (what most Spanish banks still write) when it isn't.
public func statementText(_ bytes: Data) -> String {
  if let s = String(data: bytes, encoding: .utf8) { return dropBOM(s) }
  var out = String.UnicodeScalarView()
  for b in bytes { out.append(Unicode.Scalar((0x80..<0xA0).contains(b) ? CP1252[Int(b) - 0x80] : UInt32(b))!) }
  return String(out)
}
