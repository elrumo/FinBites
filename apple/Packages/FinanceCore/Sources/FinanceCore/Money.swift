import Foundation

// shared/utils/money.ts: accounts and their movements. Money is an integer of the currency's minor unit (cents for
// EUR) with its currency, never a float of euros. Signs: a movement is + into the account and − out of it; a card or
// a loan has a negative balance (what is owed). Checked against apple/fixtures/money.json.

public enum AccountType: String, Codable, Sendable, CaseIterable {
  case checking, savings, card, brokerage, wallet, loan, cash

  public var label: String {
    switch self {
    case .checking: "Cuenta corriente"
    case .savings: "Ahorro"
    case .card: "Tarjeta de crédito"
    case .brokerage: "Inversión"
    case .wallet: "Monedero"
    case .loan: "Préstamo"
    case .cash: "Efectivo"
    }
  }

  public var icon: String {
    switch self {
    case .checking: "i-lucide-landmark"
    case .savings: "i-lucide-piggy-bank"
    case .card: "i-lucide-credit-card"
    case .brokerage: "i-lucide-chart-line"
    case .wallet: "i-lucide-wallet"
    case .loan: "i-lucide-hand-coins"
    case .cash: "i-lucide-banknote"
    }
  }

  /// A type a newer server may send is a checking account here, as the server reads a missing one.
  public init(from decoder: Decoder) throws {
    self = AccountType(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .checking
  }
}

/// An amount with its currency: a multi-currency account's balance, or what a payment abroad was there.
public struct Money: Codable, Sendable, Hashable {
  public var currency: String
  public var amount: Int
  public init(currency: String, amount: Int) { self.currency = currency; self.amount = amount }
  public var json: JSONValue { ["currency": .string(currency), "amount": JSONValue(amount)] }
}

public struct Institution: Codable, Sendable, Hashable {
  public var name: String
  public var logo: String?
  public init(name: String, logo: String? = nil) { self.name = name; self.logo = logo }
}

/// One statement imported into an account (its last 20, newest first).
public struct ImportRecord: Codable, Sendable, Hashable {
  public var at: String
  public var fileName: String
  public var imported: Int
  public var skipped: Int
  public var id: String?
  public init(at: String, fileName: String, imported: Int, skipped: Int, id: String? = nil) {
    self.at = at; self.fileName = fileName; self.imported = imported; self.skipped = skipped; self.id = id
  }
}

/// A card's: the account that paid it last (`from`) and on which day (`last`, YYYY-MM-DD). analysis.ts cardPayers.
public struct Repay: Codable, Sendable, Hashable {
  public var from: String
  public var last: String
  public init(from: String, last: String) { self.from = from; self.last = last }
}

/// A card or a loan: its balance is what's owed, negative.
public func owes(_ type: AccountType?) -> Bool { type == .card || type == .loan }

public struct Account: Codable, Sendable, Hashable, Identifiable {
  public var id: String
  /// BankConnection it comes from; none for an account kept by hand.
  public var connection: String?
  public var provider: String = "manual"
  public var name: String
  /// The user's own name for it, shown instead of `name`.
  public var customName: String?
  public var type: AccountType = .checking
  public var currency: String = "EUR"
  /// The end of its IBAN or card number (never the whole of it).
  public var mask: String?
  public var institution: Institution?
  /// Minor units; nil when nothing has said it yet, or when the account holds several currencies (`balances`).
  public var balance: Int?
  /// A multi-currency account (PayPal, Wise): what it holds in each currency.
  public var balances: [Money]?
  public var available: Int?
  /// When the bank or the statement said the balance.
  public var balanceAt: String?
  public var inNetWorth = true
  public var hidden = false
  public var archived = false
  /// A portfolio's cash account.
  public var cashAccount: String?
  /// The user chose its type (a bank's account otherwise gets the bank's, or a card for an issuer like Amex).
  public var typeByUser: Bool?
  /// A card's: what paid it last, for its next charge (`nextCharge`). The server learns it from paired payments.
  public var repay: Repay?
  public var imports: [ImportRecord]?
  public var updatedAt: String?

  public init(id: String, name: String, type: AccountType = .checking, currency: String = "EUR", balance: Int? = nil) {
    self.id = id; self.name = name; self.type = type; self.currency = currency; self.balance = balance
  }

  public var shownName: String { customName.flatMap { $0.isEmpty ? nil : $0 } ?? name }
}

public enum TxnKind: String, Codable, Sendable, CaseIterable {
  case payment, transfer, buy, sell, dividend, interest, fee, tax

  /// Movimientos' names for them.
  public var label: String {
    switch self {
    case .payment: "Pago o cobro"
    case .transfer: "Transferencia propia"
    case .buy: "Compra de valores"
    case .sell: "Venta de valores"
    case .dividend: "Dividendo"
    case .interest: "Intereses"
    case .fee: "Comisión"
    case .tax: "Impuesto o retención"
    }
  }

  public init(from decoder: Decoder) throws {
    self = TxnKind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .payment
  }
}

/// A movement as a statement or a bank gives it, before it is stored.
public struct Incoming: Codable, Sendable, Hashable {
  /// The provider's id, or `keyOf()` when it has none. Unique per account.
  public var externalId: String
  public var kind: TxnKind = .payment
  /// booked or pending.
  public var status: String = "booked"
  public var amount: Int
  public var currency: String = "EUR"
  /// What it was in another currency (a card payment abroad).
  public var original: Money?
  /// YYYY-MM-DD
  public var bookingDate: String
  public var valueDate: String?
  public var description: String
  public var counterparty: String = ""
  public var isin: String?
  public var quantity: Double?
  public var price: Double?

  public init(externalId: String = "", kind: TxnKind = .payment, status: String = "booked", amount: Int, currency: String = "EUR",
              original: Money? = nil, bookingDate: String, valueDate: String? = nil, description: String, counterparty: String = "",
              isin: String? = nil, quantity: Double? = nil, price: Double? = nil) {
    self.externalId = externalId; self.kind = kind; self.status = status; self.amount = amount; self.currency = currency
    self.original = original; self.bookingDate = bookingDate; self.valueDate = valueDate; self.description = description
    self.counterparty = counterparty; self.isin = isin; self.quantity = quantity; self.price = price
  }

  /// The provider's fields, as JSON (`undefined` ones left out).
  public var json: JSONValue {
    .object(JSONObject([
      ("externalId", .string(externalId)), ("kind", .string(kind.rawValue)), ("status", .string(status)), ("amount", JSONValue(amount)),
      ("currency", .string(currency)), ("original", original.map { ["amount": JSONValue($0.amount), "currency": .string($0.currency)] }),
      ("bookingDate", .string(bookingDate)), ("valueDate", valueDate.map(JSONValue.string)), ("description", .string(description)),
      ("counterparty", .string(counterparty)), ("isin", isin.map(JSONValue.string)), ("quantity", quantity.map(JSONValue.number)),
      ("price", price.map(JSONValue.number)),
    ]))
  }
}

public struct Txn: Codable, Sendable, Hashable, Identifiable {
  public var id: String
  public var account: String
  public var externalId: String
  public var kind: TxnKind = .payment
  public var status: String = "booked"
  public var amount: Int
  public var currency: String = "EUR"
  public var original: Money?
  public var bookingDate: String
  /// When it happened, to the second (ISO, UTC), from a provider that says: Trade Republic. Banks give the day only.
  public var bookedAt: String?
  public var valueDate: String?
  public var description: String = ""
  public var counterparty: String = ""
  public var isin: String?
  public var quantity: Double?
  public var price: Double?
  public var category: String?
  /// Who set the category: user, rule, ai or provider. A user's choice is never overwritten by a sync, a rule or the AI.
  public var categorySource: String?
  /// Secondary categories (ids like `category`'s): «Suscripciones» and also «Tech». Shown with it and found by them, but
  /// its money counts in `category` only.
  public var subcategories: [String]?
  public var tags: [String] = []
  public var note: String = ""
  public var importId: String?
  public var updatedAt: String?
  /// Not stored: in euros at its day's rate, for a movement in another currency (the server's list adds it).
  public var eur: Int?

  public init(id: String, account: String, _ t: Incoming) {
    self.id = id; self.account = account; externalId = t.externalId; kind = t.kind; status = t.status; amount = t.amount
    currency = t.currency; original = t.original; bookingDate = t.bookingDate; valueDate = t.valueDate
    description = t.description; counterparty = t.counterparty; isin = t.isin; quantity = t.quantity; price = t.price
  }

  public var incoming: Incoming {
    Incoming(externalId: externalId, kind: kind, status: status, amount: amount, currency: currency, original: original,
             bookingDate: bookingDate, valueDate: valueDate, description: description, counterparty: counterparty,
             isin: isin, quantity: quantity, price: price)
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    account = try c.decodeIfPresent(String.self, forKey: .account) ?? ""
    externalId = try c.decodeIfPresent(String.self, forKey: .externalId) ?? ""
    kind = try c.decodeIfPresent(TxnKind.self, forKey: .kind) ?? .payment
    status = try c.decodeIfPresent(String.self, forKey: .status) ?? "booked"
    amount = try c.decode(Int.self, forKey: .amount)
    currency = try c.decodeIfPresent(String.self, forKey: .currency) ?? "EUR"
    original = try c.decodeIfPresent(Money.self, forKey: .original)
    bookingDate = try c.decode(String.self, forKey: .bookingDate)
    bookedAt = try c.decodeIfPresent(String.self, forKey: .bookedAt)
    valueDate = try c.decodeIfPresent(String.self, forKey: .valueDate)
    description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
    counterparty = try c.decodeIfPresent(String.self, forKey: .counterparty) ?? ""
    isin = try c.decodeIfPresent(String.self, forKey: .isin)
    quantity = try c.decodeIfPresent(Double.self, forKey: .quantity)
    price = try c.decodeIfPresent(Double.self, forKey: .price)
    category = try c.decodeIfPresent(String.self, forKey: .category)
    categorySource = try c.decodeIfPresent(String.self, forKey: .categorySource)
    subcategories = try c.decodeIfPresent([String].self, forKey: .subcategories)
    tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
    note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
    importId = try c.decodeIfPresent(String.self, forKey: .importId)
    updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt)
    eur = try c.decodeIfPresent(Int.self, forKey: .eur)
  }
}

public struct TxnCategory: Sendable, Hashable, Identifiable {
  public let id: String, label: String, icon: String
  /// One of CATEGORY_COLORS; none: the app's accent, like the app's own.
  public let color: String?
  public init(id: String, label: String, icon: String, color: String? = nil) {
    self.id = id; self.label = label; self.icon = icon; self.color = color
  }
}

/// The colours a category of the user's may have (money.ts).
public let CATEGORY_COLORS = ["red", "orange", "yellow", "green", "mint", "teal", "cyan", "blue", "indigo", "purple", "pink", "brown", "gray"]

/// The categories everyone starts with.
public let TXN_CATEGORIES: [TxnCategory] = [
  ("vivienda", "Vivienda", "i-lucide-house"), ("supermercado", "Supermercado", "i-lucide-shopping-basket"),
  ("transporte", "Transporte", "i-lucide-car"), ("restaurantes", "Restaurantes", "i-lucide-utensils"),
  ("compras", "Compras", "i-lucide-shopping-bag"), ("ocio", "Ocio", "i-lucide-ticket"),
  ("suscripciones", "Suscripciones", "i-lucide-repeat"), ("salud", "Salud", "i-lucide-heart-pulse"),
  ("viajes", "Viajes", "i-lucide-plane"), ("ingresos", "Ingresos", "i-lucide-arrow-down-left"),
  ("transferencias", "Transferencias", "i-lucide-arrow-left-right"), ("ahorro", "Ahorro", "i-lucide-piggy-bank"),
  ("inversion", "Inversión", "i-lucide-chart-line"), ("impuestos", "Impuestos", "i-lucide-landmark"),
  ("otros", "Otros", "i-lucide-circle-dashed"),
].map { TxnCategory(id: $0.0, label: $0.1, icon: $0.2) }

// MARK: - Amounts

private func isCurrencyCode(_ c: String) -> Bool { c.utf8.count == 3 && c.utf8.allSatisfy { (65...90).contains($0) } }

// ICU's digits for the currencies that don't have 2 (Intl.supportedValuesOf('currency'), December 2026).
private let EXPONENTS: [String: Int] = Dictionary(uniqueKeysWithValues:
  ["BIF", "BYR", "CLP", "DJF", "GNF", "ISK", "JPY", "KMF", "KRW", "PYG", "RWF", "UGX", "UYI", "VND", "VUV", "XAF", "XOF", "XPF"].map { ($0, 0) }
  + ["BHD", "IQD", "JOD", "KWD", "LYD", "OMR", "TND"].map { ($0, 3) } + [("CLF", 4)])
// es-ES's symbols; every other currency is written by its code.
private let SYMBOLS = ["ESP": "₧", "EUR": "€", "SAR": "⃁", "THB": "฿", "USD": "US$", "VND": "₫", "XCG": "Cg", "XPF": "CFPF", "XXX": "¤"]

/// Digits after the decimal point in a currency's amounts (EUR 2, JPY 0); 2 for one Intl doesn't know.
public func exponent(_ currency: String) -> Int {
  let c = currency.uppercased()
  return c.utf8.count == 3 && c.allSatisfy(\.isASCII) && c.allSatisfy(\.isLetter) ? EXPONENTS[c] ?? 2 : 2
}

/// JS `\s`: whitespace and line terminators, the BOM included.
private func isJSSpace(_ u: Unicode.Scalar) -> Bool { u.properties.isWhitespace || u == "\u{FEFF}" }

/// A decimal amount as written ("-1234.56", "1234,5" with `decimal` ","; thousands separators allowed) → minor units
/// of `currency`, worked on the digits. Digits past the currency's go half away from zero. NaN for anything else.
public func toMinor(_ value: String, _ currency: String = "EUR", _ decimal: Character = ".") -> Double {
  var s = String(String.UnicodeScalarView(value.unicodeScalars.filter { !(isJSSpace($0) || "€$£".unicodeScalars.contains($0)) }))
  s = s.split(separator: decimal == "," ? "." : ",", omittingEmptySubsequences: false).joined()
  if let comma = s.firstIndex(of: ",") { s.replaceSubrange(comma...comma, with: ".") }
  return minorDigits(s, currency)
}

/// A JSON number's own digits (`value.toFixed(12)`) → minor units.
public func toMinor(_ value: Double, _ currency: String = "EUR") -> Double { minorDigits(jsToFixed(value, 12), currency) }

private func minorDigits(_ input: String, _ currency: String) -> Double {
  var s = Substring(input), negative = false
  if s.count >= 2, s.first == "(", s.last == ")", !s.contains("\n"), !s.contains("\r") { negative = true; s = s.dropFirst().dropLast() }
  if let f = s.first, f == "+" || f == "-" { negative = f == "-"; s = s.dropFirst() }
  if s.hasSuffix("-") { negative = true; s = s.dropLast() }
  let parts = s.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
  let digits = { (x: Substring) in x.allSatisfy { $0.isASCII && $0.isNumber } }
  guard parts.allSatisfy(digits), !(parts[0].isEmpty && (parts.count < 2 || parts[1].isEmpty)) else { return .nan }
  let e = exponent(currency)
  var frac = Array(parts.count > 1 ? parts[1] : "")
  while frac.count < e + 1 { frac.append("0") }
  var minor = Double((parts[0].isEmpty ? "0" : String(parts[0])) + String(frac.prefix(e)))!
  if frac[e].wholeNumberValue! >= 5 { minor += 1 }
  return negative && minor != 0 ? -minor : minor
}

/// An amount a person typed: "12,50" and "1.234,5" (Spanish), or "12.50" (a point with 1–2 decimals) → minor units.
public func typedAmount(_ s: String, _ currency: String = "EUR") -> Double {
  // /\.\d{1,2}$/ on the trimmed text: it ends in a point and one or two digits.
  let t = jsTrim(s), tail = t.lastIndex(of: ".").map { t[t.index(after: $0)...] }
  let point = !s.contains(",") && tail.map { (1...2).contains($0.count) && $0.allSatisfy { $0.isASCII && $0.isNumber } } == true
  return toMinor(s, currency, point ? "." : ",")
}

/// A JS number that is a safe integer, as an Int (minor units); nil for NaN, fractions and the unsafe.
public func safeInt(_ d: Double) -> Int? { d.isFinite && d == d.rounded() && abs(d) <= 9_007_199_254_740_991 ? Int(d) : nil }

/// Minor units → the amount as a number (for charts; sums stay in minor units).
public func fromMinor(_ minor: Int, _ currency: String = "EUR") -> Double {
  Double(minor) / pow(10, Double(exponent(currency)))
}

/// "1.234,56 €" (es-ES), whatever the currency. `signed`: "+" on what's above zero.
public func fmtMoney(_ minor: Int, _ currency: String = "EUR", signed: Bool = false) -> String {
  let c = isCurrencyCode(currency) ? currency : "EUR"
  let e = exponent(c)
  let n = esNumber(fromMinor(minor, currency), min: e, max: e)
  return (signed && minor > 0 ? "+" : "") + n + "\u{00A0}" + (SYMBOLS[c] ?? c)
}

/// A movement's key when its provider gives no id (a statement): its day, amount, text and who, and which of the same
/// it is that day (two coffees of 1,50 € at the same bar), so importing the same statement again finds them all.
public func keyOf(bookingDate: String, amount: Int, description: String, counterparty: String, nth: Int = 1) -> String {
  "\(bookingDate)|\(amount)|\(keyText(description))|\(keyText(counterparty))|\(nth)"
}

/// JS `toLowerCase`: Swift's `lowercased()` plus Unicode's Final_Sigma rule (a word-final Σ is ς).
func jsLower(_ s: String) -> String {
  let u = Array(s.unicodeScalars)
  guard u.contains("\u{3A3}") else { return s.lowercased() }
  func cased(_ i: Int, _ step: Int) -> Bool {
    var i = i + step
    while u.indices.contains(i), u[i].properties.isCaseIgnorable { i += step }
    return u.indices.contains(i) && u[i].properties.isCased
  }
  var out = String.UnicodeScalarView()
  for (i, c) in u.enumerated() {
    if c == "\u{3A3}", cased(i, -1), !cased(i, 1) { out.append("\u{3C2}") } else { out.append(contentsOf: String(c).lowercased().unicodeScalars) }
  }
  return String(out)
}

/// `s.toLowerCase().normalize('NFKD').replace(/[^\p{L}\p{N}]+/gu, ' ').trim().slice(0, 80)`.
func keyText(_ s: String) -> String {
  var out = String.UnicodeScalarView(), gap = false
  for u in jsLower(s).decomposedStringWithCompatibilityMapping.unicodeScalars {
    switch u.properties.generalCategory {
    case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber, .letterNumber, .otherNumber:
      if gap { out.append(" "); gap = false }
      out.append(u)
    default:
      gap = true
    }
  }
  if gap { out.append(" ") }
  return jsSlice(jsTrim(String(out)), 80)
}

/// keyOf for every movement of a statement without an id, numbering the ones that are the same.
public func keyRows(_ rows: [Incoming]) -> [Incoming] {
  var seen: [String: Int] = [:]
  return rows.map { r in
    if !r.externalId.isEmpty { return r }
    let base = keyOf(bookingDate: r.bookingDate, amount: r.amount, description: r.description, counterparty: r.counterparty, nth: 0)
    let nth = (seen[base] ?? 0) + 1
    seen[base] = nth
    var out = r
    out.externalId = keyOf(bookingDate: r.bookingDate, amount: r.amount, description: r.description, counterparty: r.counterparty, nth: nth)
    return out
  }
}

/// How many days month `m` (1…12) of year `y` has.
func daysIn(_ y: Int, _ m: Int) -> Int {
  let leap = (y % 4 == 0 && y % 100 != 0) || y % 400 == 0
  return [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][m - 1]
}

/// YYYY-MM-DD → days since 1970-01-01 (`Date.parse(d) / 86 400 000`); nil when it isn't a real day.
public func dayNumber(_ d: String) -> Int? {
  let p = d.split(separator: "-", omittingEmptySubsequences: false)
  guard d.utf8.count == 10, p.count == 3, let y = Int(p[0]), let m = Int(p[1]), let day = Int(p[2]),
        (1...12).contains(m), (1...31).contains(day), day <= daysIn(y, m) else { return nil }
  // Howard Hinnant's days_from_civil.
  let yy = m <= 2 ? y - 1 : y
  let era = (yy >= 0 ? yy : yy - 399) / 400
  let yoe = yy - era * 400
  let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + day - 1
  return era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468
}

/// days since 1970-01-01 → YYYY-MM-DD.
public func dayString(_ n: Int) -> String {
  let z = n + 719_468
  let era = (z >= 0 ? z : z - 146_096) / 146_097
  let doe = z - era * 146_097
  let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
  let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
  let mp = (5 * doy + 2) / 153
  let d = doy - (153 * mp + 2) / 5 + 1
  let m = mp < 10 ? mp + 3 : mp - 9
  let y = yoe + era * 400 + (m <= 2 ? 1 : 0)
  return String(format: "%04d-%02d-%02d", y, m, d)
}

// MARK: - Merging

/// A movement to add, with what the user said about the pending one it replaces (when it does).
public struct NewTxn: Sendable, Hashable {
  public var incoming: Incoming
  public var category: String?
  public var categorySource: String?
  public var note: String?
  public var tags: [String]?
  public var subcategories: [String]?

  public var json: JSONValue {
    guard case .object(var o) = incoming.json else { return .null }
    if let note { o["note"] = .string(note) }
    if let tags { o["tags"] = .array(tags.map(JSONValue.string)) }
    if let subcategories { o["subcategories"] = .array(subcategories.map(JSONValue.string)) }
    if categorySource != nil { o["category"] = category.map(JSONValue.string) ?? .null; o["categorySource"] = categorySource.map(JSONValue.string) }
    return .object(o)
  }
}

/// The fields a provider may change on a movement it sent before, as JSON (null when it has none).
private func providerFields(_ t: Incoming) -> [(String, JSONValue)] {
  guard case .object(let o) = t.json else { return [] }
  return ["kind", "status", "amount", "currency", "original", "bookingDate", "valueDate", "description", "counterparty", "isin", "quantity", "price"]
    .map { ($0, o[$0] ?? .null) }
}

/// A provider's or a statement's movements against those stored for the same account → what to write.
/// - A movement already stored (same externalId) is updated if the provider changed it, keeping the user's fields.
/// - Booked movements are never removed.
/// - Pending ones are the provider's current list: those stored from `from` on that it no longer sends are removed,
///   and the user's categories, note and tags go to the booked one that replaced it (same amount, within 5 days).
///   Nothing pending is removed when nothing came at all.
public func mergeTransactions(_ stored: [Txn], _ incoming: [Incoming], from: String) -> (insert: [NewTxn], update: [(id: String, patch: JSONObject)], remove: [String]) {
  var byId: [String: Txn] = [:]
  for t in stored { byId[t.externalId] = t }
  // A provider repeating one: its last copy, in the place of its first.
  var order: [String] = [], latest: [String: Incoming] = [:]
  for t in incoming {
    if latest[t.externalId] == nil { order.append(t.externalId) }
    latest[t.externalId] = t
  }
  var insert: [NewTxn] = [], update: [(id: String, patch: JSONObject)] = []
  for key in order {
    let t = latest[key]!
    guard let old = byId[key] else { insert.append(NewTxn(incoming: t)); continue }
    var patch = JSONObject()
    for ((k, new), (_, was)) in zip(providerFields(t), providerFields(old.incoming)) where new != was { patch[k] = new }
    if patch.count > 0 { update.append((old.id, patch)) }
  }
  let gone = latest.isEmpty ? [] : stored.filter { $0.status == "pending" && $0.bookingDate >= from && latest[$0.externalId] == nil }
  var taken = Set<Int>()
  for p in gone where p.categorySource == "user" || !(p.subcategories ?? []).isEmpty || !p.note.isEmpty || !p.tags.isEmpty {
    guard let i = insert.indices.first(where: { i in
      let t = insert[i].incoming
      guard !taken.contains(i), t.status == "booked", t.amount == p.amount, let a = dayNumber(t.bookingDate), let b = dayNumber(p.bookingDate) else { return false }
      return abs(a - b) <= 5
    }) else { continue }
    taken.insert(i)
    insert[i].note = p.note
    insert[i].tags = p.tags
    if let s = p.subcategories, !s.isEmpty { insert[i].subcategories = s }
    if p.categorySource == "user" { insert[i].category = p.category; insert[i].categorySource = "user" }
  }
  return (insert, update, gone.map(\.id))
}

// MARK: - Sums and net worth

/// Money in and money out of some movements, per currency (in the order they come).
public func inOut(_ ts: [(amount: Int, currency: String)]) -> [(currency: String, in: Int, out: Int)] {
  var out: [(currency: String, in: Int, out: Int)] = []
  for t in ts {
    if !out.contains(where: { $0.currency == t.currency }) { out.append((t.currency, 0, 0)) }
    let i = out.firstIndex { $0.currency == t.currency }!
    if t.amount > 0 { out[i].in += t.amount } else { out[i].out += t.amount }
  }
  return out
}

/// What an account holds, currency by currency: its one balance, or each of a multi-currency account's.
public func balancesOf(_ a: Account) -> [Money] {
  if let b = a.balances, !b.isEmpty { return b }
  return a.balance.map { [Money(currency: a.currency, amount: $0)] } ?? []
}

/// Minor units of `currency` → euro cents at `rate` (euros for 1 unit).
private func toEur(_ amount: Int, _ currency: String, _ rate: Double) -> Int { Int(jsRound(fromMinor(amount, currency) * rate * 100)) }

/// An account's balances in euros at today's `rates`; `missing` lists the currencies with no rate (left out).
public func accountInEuros(_ a: Account, _ rates: [String: Double] = [:]) -> (eur: Int, missing: [String]) {
  var eur = 0, missing: [String] = []
  for b in balancesOf(a) {
    let rate = b.currency == "EUR" ? 1 : rates[b.currency] ?? 0
    if rate != 0, !rate.isNaN { eur += toEur(b.amount, b.currency, rate) } else { missing.append(b.currency) }
  }
  return (eur, missing)
}

public struct NetWorth: Sendable, Equatable {
  public var total = 0, assets = 0, debts = 0
  public var missing: [String] = []
  public init() {}
}

/// What the accounts that count add up to, in euros (minor units). A balance in a currency without a rate is left out
/// and listed in `missing` (never guessed).
public func netWorth(_ accounts: [Account], _ rates: [String: Double] = [:]) -> NetWorth {
  var nw = NetWorth()
  for a in accounts where a.inNetWorth && !a.archived {
    let (eur, none) = accountInEuros(a, rates)
    for c in none where !nw.missing.contains(c) { nw.missing.append(c) }
    nw.total += eur
    if eur >= 0 { nw.assets += eur } else { nw.debts += eur }
  }
  return nw
}

/// Euros for 1 unit of each currency, day by day: (YYYY-MM-DD, rate) oldest first.
public typealias DayRates = [String: [(day: String, rate: Double)]]

/// The rate on a day: that day's close, else the last before it; none before the series starts.
public func rateOn(_ rates: DayRates, _ currency: String, _ day: String) -> Double? {
  if currency == "EUR" { return 1 }
  guard let days = rates[currency], !days.isEmpty else { return nil }
  var lo = 0, hi = days.count - 1, hit: Double?
  while lo <= hi {
    let mid = (lo + hi) >> 1
    if days[mid].day <= day { hit = days[mid].rate; lo = mid + 1 } else { hi = mid - 1 }
  }
  return hit
}

/// A movement in euros, as it was on its day: the euros it cost when the bank says them, else its amount at that
/// day's rate. nil when there's no rate for its currency (never guessed).
public func inEuros(_ t: Txn, _ rates: DayRates) -> Int? {
  if t.currency == "EUR" { return t.amount }
  if let o = t.original, o.currency == "EUR" { return o.amount }
  guard let rate = rateOn(rates, t.currency, t.bookingDate), rate != 0, !rate.isNaN else { return nil }
  return toEur(t.amount, t.currency, rate)
}

/// Money in and out of some movements in euros, each at its day's rate; which currencies were and weren't converted.
public func inOutEuros(_ ts: [Txn], _ rates: DayRates) -> (in: Int, out: Int, converted: [String], missing: [String]) {
  var r = (in: 0, out: 0, converted: [String](), missing: [String]())
  for t in ts {
    guard let eur = inEuros(t, rates) else { if !r.missing.contains(t.currency) { r.missing.append(t.currency) }; continue }
    if t.currency != "EUR", !r.converted.contains(t.currency) { r.converted.append(t.currency) }
    if eur > 0 { r.in += eur } else { r.out += eur }
  }
  return r
}

/// A real currency to ask a rate for: not euros, not XXX ("no currency").
public func foreign(_ c: String) -> Bool { c != "EUR" && c != "XXX" && isCurrencyCode(c) }

// MARK: - Cleaning what people type

/// `String(v ?? '')`.
private func str(_ v: JSONValue?) -> String { v == nil || v == .null ? "" : jsString(v) }

/// An account the user typed in → the fields to store, checked (cleanAccount). Throws with what's wrong.
public func cleanAccount(_ x: JSONValue?, partial: Bool = false) throws(FinanceError) -> JSONObject {
  var out = JSONObject()
  if x?["name"] != nil || !partial {
    let name = jsSlice(jsTrim(str(x?["name"])), 80)
    if name.isEmpty { throw FinanceError("Ponle un nombre a la cuenta") }
    out["name"] = .string(name)
  }
  if let v = x?["customName"] { out["customName"] = .string(jsSlice(jsTrim(str(v)), 80)) }
  if x?["type"] != nil || !partial {
    guard let t = x?["type"]?.string, AccountType(rawValue: t) != nil else { throw FinanceError("Tipo de cuenta no válido") }
    out["type"] = .string(t)
  }
  if x?["currency"] != nil || !partial {
    let v = x?["currency"]
    let c = (v == nil || v == .null ? "EUR" : jsString(v)).uppercased()
    guard isCurrencyCode(c) else { throw FinanceError("Divisa no válida (EUR, USD…)") }
    out["currency"] = .string(c)
  }
  if let v = x?["balance"] {
    if v == .null || v == "" { out["balance"] = .null } else if let n = v.number, safeInt(n) != nil { out["balance"] = v } else {
      throw FinanceError("Saldo no válido")
    }
  }
  for k in ["inNetWorth", "hidden", "archived"] { if let v = x?[k] { out[k] = .bool(jsTruthy(v)) } }
  return out
}

/// A user's edit of movements → what to write: category, secondary categories (`subcategories` set, or
/// `addSubcategories` / `removeSubcategories` as Parse's AddUnique and Remove), note, tags, kind (cleanTxnEdit).
/// Throws for anything else.
public func cleanTxnEdit(_ x: JSONValue?) throws(FinanceError) -> JSONObject {
  var out = JSONObject()
  if let v = x?["category"] {
    out["category"] = .string(jsSlice(jsTrim(str(v)).lowercased(), 40))
    out["categorySource"] = "user"
  }
  func ids(_ v: JSONValue) throws(FinanceError) -> JSONValue {
    guard let list = v.array else { throw FinanceError("Las categorías secundarias deben ser una lista") }
    var seen: [String] = []
    for s in list { let id = jsTrim(jsString(s)).lowercased(); if !seen.contains(id) { seen.append(id) } }
    let ok = seen.filter { (1...40).contains($0.utf16.count) && $0.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" } }
    return .array(ok.prefix(10).map(JSONValue.string))
  }
  if let v = x?["subcategories"] { out["subcategories"] = try ids(v) }
  else if let v = x?["addSubcategories"] { out["subcategories"] = ["__op": "AddUnique", "objects": try ids(v)] }
  else if let v = x?["removeSubcategories"] { out["subcategories"] = ["__op": "Remove", "objects": try ids(v)] }
  if let v = x?["note"] { out["note"] = .string(jsSlice(str(v), 1000)) }
  if let v = x?["tags"] {
    guard let list = v.array else { throw FinanceError("tags debe ser una lista") }
    var tags: [String] = []
    for t in list {
      let s = jsSlice(jsTrim(jsString(t)), 30)
      if !s.isEmpty && !tags.contains(s) { tags.append(s) }
    }
    out["tags"] = .array(tags.prefix(20).map(JSONValue.string))
  }
  if let v = x?["kind"] {
    guard let k = v.string, TxnKind(rawValue: k) != nil else { throw FinanceError("Tipo de movimiento no válido") }
    out["kind"] = .string(k)
  }
  if out.count == 0 { throw FinanceError("Nada que cambiar") }
  return out
}

/// A card's next charge to the account that pays it (`from`): what it owes now, on `date` (YYYY-MM-DD).
public struct NextCharge: Sendable, Hashable {
  public var amount: Int
  public var currency: String
  public var date: String
  public var from: String
  public var json: JSONValue { ["amount": JSONValue(amount), "currency": .string(currency), "date": .string(date), "from": .string(from)] }
}

/// A card's next charge: what it owes now, around the day of the month it was paid last (the first such day from
/// `today` on). Nil for one that owes nothing or was never seen paid.
/// ponytail: monthly and the whole debt (an Amex-like charge card); a revolving card's minimum isn't known.
public func nextCharge(_ a: Account, today: String) -> NextCharge? {
  guard owes(a.type), let repay = a.repay, let balance = a.balance, balance < 0, dayNumber(repay.last) != nil else { return nil }
  let p = repay.last.split(separator: "-").map { Int($0)! }
  var (y, m) = (p[0], p[1])
  var date = repay.last
  while date <= today || date == repay.last {
    m += 1
    if m > 12 { (y, m) = (y + 1, 1) }
    date = String(format: "%04d-%02d-%02d", y, m, min(p[2], daysIn(y, m)))
  }
  return NextCharge(amount: -balance, currency: a.currency, date: date, from: repay.from)
}
