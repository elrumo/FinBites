import Foundation
import Synchronization

// ← shared/utils/payroll.ts. Same names, same order of operations, so the same doubles come out.

/// What a concept is, whatever the company calls it (`EARNING_TAGS`, `DEDUCTION_TAGS`).
public enum Tag: String, Sendable, Codable, CaseIterable, Hashable {
  case fixed, variable, prior, arrears, kind, shares, allowance, tax, other, ss, advance
  public static let earningTags: [Tag] = [.fixed, .variable, .prior, .arrears, .kind, .shares, .allowance, .tax, .other]
  public static let deductionTags: [Tag] = [.tax, .ss, .shares, .advance, .kind, .other]
}

/// `Item = [concept, earning, deduction, tag?]`, coded as a JSON array of 3 or 4 elements.
public struct PayslipItem: Sendable, Hashable, Codable {
  public var concept: String
  public var earning: Double
  public var deduction: Double
  public var tag: Tag?

  public init(_ concept: String, _ earning: Double, _ deduction: Double, _ tag: Tag? = nil) {
    self.concept = concept; self.earning = earning; self.deduction = deduction; self.tag = tag
  }

  public init(from decoder: Decoder) throws {
    var c = try decoder.unkeyedContainer()
    concept = try c.decode(String.self)
    earning = try c.decode(Double.self)
    deduction = try c.decode(Double.self)
    tag = c.isAtEnd ? nil : (try? c.decode(String.self)).flatMap(Tag.init(rawValue:))
  }

  public func encode(to encoder: Encoder) throws {
    var c = encoder.unkeyedContainer()
    try c.encode(concept); try c.encode(earning); try c.encode(deduction)
    if let tag { try c.encode(tag) }
  }

  public var json: JSONValue {
    .array([.string(concept), .number(earning), .number(deduction)] + (tag.map { [.string($0.rawValue)] } ?? []))
  }
}

/// An employer contribution line: `[name, amount]`.
public struct EmployerLine: Sendable, Hashable, Codable {
  public var name: String
  public var amount: Double
  public init(_ name: String, _ amount: Double) { self.name = name; self.amount = amount }
  public init(from decoder: Decoder) throws {
    var c = try decoder.unkeyedContainer()
    name = try c.decode(String.self); amount = try c.decode(Double.self)
  }
  public func encode(to encoder: Encoder) throws {
    var c = encoder.unkeyedContainer()
    try c.encode(name); try c.encode(amount)
  }
  public var json: JSONValue { [.string(name), .number(amount)] }
}

public enum PayslipStatus: String, Sendable, Codable, Hashable { case ok, review }

/// The period, kind and amounts: what `sameSlip` and `readingFor` match on.
public protocol Slip {
  var year: Int { get }
  var month: Int { get }
  var kind: String? { get }
  var gross: Double { get }
  var net: Double { get }
}

public struct Payslip: Identifiable, Sendable, Hashable, Codable, Slip {
  public var id: String
  public var year: Int
  public var month: Int
  public var kind: String?
  public var items: [PayslipItem]
  public var employer: [EmployerLine]
  public var gross: Double
  public var ded: Double
  public var net: Double
  public var rate: Double
  public var ssbase: Double
  public var ssacc: Double
  public var taxbaseacc: Double
  public var taxacc: Double
  public var pensionMonthly: Double
  public var status: PayslipStatus
  public var note: String?
  public var fileName: String?
  public var hasPdf: Bool?
  public var createdAt: String?
  /// Server mode: the server's last change, for conflicts.
  public var updatedAt: String?

  public init(id: String, year: Int, month: Int, kind: String? = "Ordinaria", items: [PayslipItem] = [],
              employer: [EmployerLine] = [], gross: Double = 0, ded: Double = 0, net: Double = 0, rate: Double = 0,
              ssbase: Double = 0, ssacc: Double = 0, taxbaseacc: Double = 0, taxacc: Double = 0,
              pensionMonthly: Double = 0, status: PayslipStatus = .ok, note: String? = nil, fileName: String? = nil,
              hasPdf: Bool? = nil, createdAt: String? = nil, updatedAt: String? = nil) {
    self.id = id; self.year = year; self.month = month; self.kind = kind; self.items = items
    self.employer = employer; self.gross = gross; self.ded = ded; self.net = net; self.rate = rate
    self.ssbase = ssbase; self.ssacc = ssacc; self.taxbaseacc = taxbaseacc; self.taxacc = taxacc
    self.pensionMonthly = pensionMonthly; self.status = status; self.note = note; self.fileName = fileName
    self.hasPdf = hasPdf; self.createdAt = createdAt; self.updatedAt = updatedAt
  }

  /// As the web holds it (the demo's key order), for prompts and JSON export.
  public var json: JSONValue {
    .object(JSONObject([
      ("id", .string(id)), ("createdAt", createdAt.map(JSONValue.string)), ("year", JSONValue(year)),
      ("month", JSONValue(month)), ("kind", kind.map(JSONValue.string)), ("items", .array(items.map(\.json))),
      ("gross", .number(gross)), ("ded", .number(ded)), ("net", .number(net)), ("rate", .number(rate)),
      ("ssbase", .number(ssbase)), ("ssacc", .number(ssacc)), ("taxbaseacc", .number(taxbaseacc)),
      ("taxacc", .number(taxacc)), ("pensionMonthly", .number(pensionMonthly)),
      ("employer", .array(employer.map(\.json))), ("status", .string(status.rawValue)),
      ("note", note.map(JSONValue.string)), ("fileName", fileName.map(JSONValue.string)),
      ("hasPdf", hasPdf.map(JSONValue.bool)), ("updatedAt", updatedAt.map(JSONValue.string)),
    ]))
  }
}

public let MONTHS = ["Enero", "Febrero", "Marzo", "Abril", "Mayo", "Junio", "Julio", "Agosto", "Septiembre", "Octubre",
                     "Noviembre", "Diciembre"]

/// `sum(arr, fn)`: NaN terms count as 0, as `fn(x) || 0` does.
public func sum<T>(_ xs: [T], _ fn: (T) -> Double) -> Double {
  xs.reduce(0) { s, x in let v = fn(x); return s + (v.isNaN ? 0 : v) }
}

/// `round(v)`: to cents, halves up.
public func round(_ v: Double) -> Double { jsRound((v + jsEpsilon) * 100) / 100 }

// Spanish payroll vocabulary, first match wins, on names lowercased and without accents. JS regex semantics:
// `\b` on ASCII word characters.
private func rx(_ s: String) -> Regex<AnyRegexOutput> {
  try! Regex(s).wordBoundaryKind(.simple).asciiOnlyWordCharacters()
}
private let TAX = #"irpf|i\.r\.p\.f|retenc"#
nonisolated(unsafe) private let EARNING_RULES: [(Tag, Regex<AnyRegexOutput>)] = [
  (.tax, rx(TAX)), (.shares, rx(#"\brsu\b|accion|stock|share"#)), (.kind, rx("especie")), (.arrears, rx("atraso")),
  (.prior, rx("(ano|ejercicio) anterior")),
  (.allowance, rx("dieta|kilomet|locomocion|transporte|desplazamiento|indemniz|suplido|teletrabajo|quebranto")),
  (.variable, rx(#"incentiv|bonus|\bbono\b|comision|objetivo|productividad|horas? extra|variable|beneficio|guardia|disponibilidad|nocturnidad"#)),
  (.fixed, rx("salario|sueldo|complemento|plus|antiguedad|trienio|quinquenio|paga|mejora|prorrat")),
]
nonisolated(unsafe) private let DEDUCTION_RULES: [(Tag, Regex<AnyRegexOutput>)] = [
  (.tax, rx(TAX)),
  (.ss, rx(#"cotiz|contingencia|desempleo|formacion prof|\bmei\b|seg(\.|uridad)? ?social|\bs\.?s\.?\b|solidaridad"#)),
  (.shares, rx("espp|accion|stock|share")), (.advance, rx("anticipo|adelanto")), (.kind, rx("especie")),
]

/// The line's tag when it has a valid one for its column (a deduction, or both columns, = deduction), else a guess
/// from its name.
public func tagOf(_ x: PayslipItem) -> Tag {
  let deduction = x.deduction != 0 && !x.deduction.isNaN
  let (tags, rules) = deduction ? (Tag.deductionTags, DEDUCTION_RULES) : (Tag.earningTags, EARNING_RULES)
  if let t = x.tag, tags.contains(t) { return t }
  let column = deduction ? 1 : 0
  if let t = GUESSES.withLock({ $0[column][x.concept] }) { return t }
  let n = jsFold(x.concept)
  let t = rules.first { n.contains($0.1) }?.0 ?? .other
  GUESSES.withLock { $0[column][x.concept] = t }
  return t
}
/// tagOf's guesses by column (earning, deduction) and concept: the same few names come back every month, and
/// `annual()` asks for each line's tag a dozen times, too many to run the regexes each time on the main thread.
// ponytail: never emptied; one entry per distinct concept name, a few dozen in practice.
private let GUESSES = Mutex<[[String: Tag]]>([[:], [:]])

private func isTag(_ tags: Tag...) -> (PayslipItem) -> Bool { { tags.contains(tagOf($0)) } }

/// Where each euro of gross goes (`CATEGORIES`), in stacking order.
public enum Cat: String, Sendable, Codable, CaseIterable, Hashable {
  case net, tax, ss, espp, cps, kind, benefit
  public var label: String {
    switch self {
    case .net: "Líquido"
    case .tax: "IRPF"
    case .ss: "Seguridad Social"
    case .espp: "Acciones ESPP"
    case .cps: "Anticipos"
    case .kind: "En especie"
    case .benefit: "Otros y flex"
    }
  }
}

/// `Record<Cat, number>` in `CATEGORIES` order.
public struct Cats: Sendable, Hashable, Codable {
  public var values: [Double] = Array(repeating: 0, count: Cat.allCases.count)
  public init() {}
  public subscript(c: Cat) -> Double {
    get { values[Cat.allCases.firstIndex(of: c)!] }
    set { values[Cat.allCases.firstIndex(of: c)!] = newValue }
  }
  public var json: JSONValue { .object(JSONObject(Cat.allCases.map { ($0.rawValue, .number(self[$0])) })) }
}

private let CAT: [Tag: Cat] = [.tax: .tax, .ss: .ss, .shares: .espp, .advance: .cps, .kind: .kind]
public func category(_ x: PayslipItem) -> Cat { CAT[tagOf(x)] ?? .benefit }

/// The deductions by category. A tax line's earning (IRPF paid by the company, not passed on) comes off its deduction.
public func cats(_ p: Payslip) -> Cats {
  var c = Cats()
  c[.net] = p.net
  for x in p.items { c[category(x)] += x.deduction - (tagOf(x) == .tax ? x.earning : 0) }
  return c
}

private func itemSum(_ ps: [Payslip], _ pred: (PayslipItem) -> Bool, deduction: Bool = false) -> Double {
  sum(ps) { p in sum(p.items) { pred($0) ? (deduction ? $0.deduction : $0.earning) : 0 } }
}

/// `byPeriod`: year, month, then `String(createdAt)` ("undefined" after every date).
public func byPeriod(_ a: Payslip, _ b: Payslip) -> Bool {
  if a.year != b.year { return a.year < b.year }
  if a.month != b.month { return a.month < b.month }
  return (a.createdAt ?? "undefined") < (b.createdAt ?? "undefined")
}

/// A stable sort, like `Array.prototype.sort`.
public func stableSorted<T>(_ xs: [T], by less: (T, T) -> Bool) -> [T] {
  xs.enumerated().sorted { l, r in less(l.element, r.element) || (!less(r.element, l.element) && l.offset < r.offset) }
    .map(\.element)
}

public func periodLabel(year: Int, month: Int) -> String { "\(MONTHS[month - 1]) \(year)" }
public func periodLabel(_ p: some Slip) -> String { periodLabel(year: p.year, month: p.month) }
/// The periods, each once: "Junio 2025, Julio 2025".
public func periodsLabel(_ ps: [(year: Int, month: Int)]) -> String {
  var seen = Set<String>(), out: [String] = []
  for p in ps { let l = periodLabel(year: p.year, month: p.month); if seen.insert(l).inserted { out.append(l) } }
  return out.joined(separator: ", ")
}

/// The stored payslip a new reading is for: same period and amounts, else same period and kind (none = Ordinaria).
public func sameSlip<T: Slip>(_ ps: [T], _ d: some Slip) -> T? {
  func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.05 }
  func kind(_ k: String?) -> String { ((k?.isEmpty ?? true) ? "Ordinaria" : k!).lowercased() }
  let period = ps.filter { $0.year == d.year && $0.month == d.month }
  return period.first { near($0.gross, d.gross) && near($0.net, d.net) } ?? period.first { kind($0.kind) == kind(d.kind) }
}

/// Of the payslips read from a PDF, the one for stored payslip `p`: as sameSlip finds it, else the only one of its period.
public func readingFor<T: Slip>(_ readings: [T], _ p: some Slip) -> T? {
  let period = readings.filter { $0.year == p.year && $0.month == p.month }
  return sameSlip(readings, p) ?? (period.count == 1 ? period[0] : nil)
}

/// A band of a tax scale: `[upper limit, rate]`, Infinity last.
public struct ScaleBand: Sendable, Hashable, Codable {
  public var limit: Double
  public var rate: Double
  public init(_ limit: Double, _ rate: Double) { self.limit = limit; self.rate = rate }
  public init(from decoder: Decoder) throws {
    var c = try decoder.unkeyedContainer()
    limit = try c.decode(Double.self); rate = try c.decode(Double.self)
  }
  public func encode(to encoder: Encoder) throws {
    var c = encoder.unkeyedContainer()
    try c.encode(limit); try c.encode(rate)
  }
}
public typealias Scale = [ScaleBand]

public func charge(_ base: Double, _ scale: Scale) -> Double {
  var prev = 0.0
  return sum(scale) { band in let v = max(0, min(base, band.limit) - prev) * band.rate; prev = band.limit; return v }
}

/// What the estimate adds up (`TaxInput`).
public struct TaxInput: Sendable, Hashable, Codable {
  public var income = 0.0, ss = 0.0, contrib = 0.0, reduction = 0.0, expenses = 0.0, general = 0.0, savings = 0.0,
    family = 0.0, extraDed = 0.0, withheld = 0.0
  public init(income: Double = 0, ss: Double = 0, contrib: Double = 0, reduction: Double = 0, expenses: Double = 0,
              general: Double = 0, savings: Double = 0, family: Double = 0, extraDed: Double = 0, withheld: Double = 0) {
    self.income = income; self.ss = ss; self.contrib = contrib; self.reduction = reduction; self.expenses = expenses
    self.general = general; self.savings = savings; self.family = family; self.extraDed = extraDed
    self.withheld = withheld
  }
  public var json: JSONValue {
    ["income": JSONValue(income), "ss": JSONValue(ss), "contrib": JSONValue(contrib), "reduction": JSONValue(reduction),
     "expenses": JSONValue(expenses), "general": JSONValue(general), "savings": JSONValue(savings),
     "family": JSONValue(family), "extraDed": JSONValue(extraDed), "withheld": JSONValue(withheld)]
  }
}

/// `ReturnType<typeof taxcalc>`.
public struct TaxEstimate: Sendable, Hashable, Codable {
  public var base, savings, state, madrid, tax, refund, marginal, effective: Double
  public var json: JSONValue {
    ["base": JSONValue(base), "savings": JSONValue(savings), "state": JSONValue(state), "madrid": JSONValue(madrid),
     "tax": JSONValue(tax), "refund": JSONValue(refund), "marginal": JSONValue(marginal),
     "effective": JSONValue(effective)]
  }
}

/// The estimate with a fiscal year's scales and minimums (`lawFor(year)`); the latest by default.
public func taxcalc(_ i: TaxInput, _ law: RentaLaw = lawFor(.infinity)) -> TaxEstimate {
  let STATE = law.state, MADRID = law.madrid, SAVINGS = law.savings
  let MIN_STATE = law.minimum.state, MIN_MADRID = law.minimum.madrid
  let base = max(0, i.income + i.contrib + i.general - i.ss - i.expenses - i.reduction)
  // ponytail: a net loss in the savings base counts as 0 (no offset against the general base, no carry-forward).
  let savings = max(0, i.savings)
  func quota(_ scale: Scale, _ min: Double) -> Double {
    let inGeneral = Swift.min(base, min)
    return charge(base, scale) - charge(inGeneral, scale) + charge(savings, SAVINGS)
      - charge(Swift.min(savings, min - inGeneral), SAVINGS)
  }
  let state = quota(STATE, MIN_STATE + i.family)
  let madrid = quota(MADRID, MIN_MADRID + i.family * MIN_MADRID / MIN_STATE)
  let tax = max(0, state + madrid - i.extraDed)
  func rateAt(_ s: Scale) -> Double { s.first { base < $0.limit }!.rate }
  let income = i.income + i.general + savings
  return TaxEstimate(base: base, savings: savings, state: state, madrid: madrid, tax: tax, refund: i.withheld - tax,
                     marginal: (rateAt(STATE) + rateAt(MADRID)) * 100, effective: income > 0 ? tax / income * 100 : 0)
}

/// One year's figures (`annual()`).
public struct Annual: Sendable, Hashable {
  public var year: Int
  public var count: Int
  public var last: Payslip
  public var taxIn: TaxInput
  public var cats: Cats
  public var salary, earned, fixed, prior, nextPrior, variable, arrears, gross, ded, net, espp, rsu, cps, employerSS,
    pension, ss, withheld: Double
  public var estimate: TaxEstimate

  /// In the TS key order; `without` leaves fields out (`{ last, taxIn, ...a }`).
  public func json(without: Set<String> = []) -> JSONValue {
    let pairs: [(String, JSONValue)] = [
      ("year", JSONValue(year)), ("count", JSONValue(count)), ("last", last.json), ("taxIn", taxIn.json),
      ("cats", cats.json), ("salary", JSONValue(salary)), ("earned", JSONValue(earned)), ("fixed", JSONValue(fixed)),
      ("prior", JSONValue(prior)), ("nextPrior", JSONValue(nextPrior)), ("variable", JSONValue(variable)),
      ("arrears", JSONValue(arrears)), ("gross", JSONValue(gross)), ("ded", JSONValue(ded)), ("net", JSONValue(net)),
      ("espp", JSONValue(espp)), ("rsu", JSONValue(rsu)), ("cps", JSONValue(cps)),
      ("employerSS", JSONValue(employerSS)), ("pension", JSONValue(pension)), ("ss", JSONValue(ss)),
      ("withheld", JSONValue(withheld)), ("estimate", estimate.json),
    ]
    return .object(JSONObject(pairs.filter { !without.contains($0.0) }))
  }
}

/// One year's figures. `next` = the following year's payslips (incentives paid late belong to this year's work).
public func annual(_ year: Int, _ ps: [Payslip], _ next: [Payslip] = []) -> Annual {
  let ps = stableSorted(ps, by: byPeriod)
  let last = ps.last!
  let prior = itemSum(ps, isTag(.prior))
  let nextPrior = itemSum(next, isTag(.prior))
  let fixed = itemSum(ps, isTag(.fixed))
  let variable = itemSum(ps, isTag(.variable))
  let arrears = itemSum(ps, isTag(.arrears))
  let salary = fixed + prior + variable + arrears
  let pension = jsOr(last.pensionMonthly, 0) * 12
  let ss = jsOr(last.ssacc, itemSum(ps, isTag(.ss), deduction: true))
  let withheld = jsOr(last.taxacc, itemSum(ps, isTag(.tax), deduction: true))
  let income = jsTruthy(last.taxbaseacc) ? last.taxbaseacc + itemSum(ps, isTag(.tax)) : sum(ps) { $0.gross }
  let taxIn = TaxInput(income: income, ss: ss, contrib: pension, reduction: pension, expenses: 2000, general: 0,
                       savings: 0, family: 0, extraDed: 0, withheld: withheld)
  var c = Cats()
  for p in ps { let pc = cats(p); for k in Cat.allCases { c[k] += pc[k] } }
  return Annual(
    year: year, count: ps.count, last: last, taxIn: taxIn, cats: c,
    salary: salary, earned: salary - prior + nextPrior, fixed: fixed, prior: prior, nextPrior: nextPrior,
    variable: variable, arrears: arrears,
    gross: sum(ps) { $0.gross }, ded: sum(ps) { $0.ded }, net: sum(ps) { $0.net },
    espp: itemSum(ps, isTag(.shares), deduction: true), rsu: itemSum(ps, isTag(.shares)),
    cps: itemSum(ps, isTag(.advance), deduction: true), employerSS: sum(ps) { p in sum(p.employer) { $0.amount } },
    pension: pension, ss: ss, withheld: withheld,
    estimate: taxcalc(taxIn, lawFor(Double(year))))
}

func jsTruthy(_ v: Double) -> Bool { !(v == 0 || v.isNaN) }
/// `a || b` on numbers.
func jsOr(_ a: Double, _ b: @autoclosure () -> Double) -> Double { jsTruthy(a) ? a : b() }

/// Payslips grouped by year, ascending.
public func byYear(_ ps: [Payslip]) -> [(year: Int, payslips: [Payslip])] {
  var out: [(year: Int, payslips: [Payslip])] = []
  for p in stableSorted(ps, by: byPeriod) {
    if let i = out.firstIndex(where: { $0.year == p.year }) { out[i].payslips.append(p) } else { out.append((p.year, [p])) }
  }
  return out
}

extension [(year: Int, payslips: [Payslip])] {
  public subscript(year y: Int) -> [Payslip]? { first { $0.year == y }?.payslips }
}

/// Gross − deductions = net, and the items add up to both. The AI's reading is only trusted when this holds.
public func check(items: [PayslipItem], gross: Double, ded: Double, net: Double) -> String? {
  func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.05 }
  if !near(gross - ded, net) { return "Bruto − deducciones (\(eur(gross - ded))) no cuadra con el líquido (\(eur(net)))" }
  let e = sum(items) { $0.earning }
  if !near(e, gross) { return "La suma de devengos (\(eur(e))) no cuadra con el bruto (\(eur(gross)))" }
  let d = sum(items) { $0.deduction }
  if !near(d, ded) { return "La suma de deducciones (\(eur(d))) no cuadra con el total (\(eur(ded)))" }
  return nil
}

/// An error with the Spanish message the web shows (`statusMessage`).
public struct FinanceError: Error, Sendable, Equatable, LocalizedError {
  public let message: String
  public init(_ message: String) { self.message = message }
  public var errorDescription: String? { message }
}

/// A payslip as read (`clean()`'s output): the fields stored, before it gets an id and a status.
public struct Reading: Sendable, Hashable, Slip {
  public var year: Int
  public var month: Int
  public var kind: String?
  public var items: [PayslipItem]
  public var employer: [EmployerLine]
  public var gross, ded, net, rate, ssbase, ssacc, taxbaseacc, taxacc, pensionMonthly: Double

  public var json: JSONValue {
    ["year": JSONValue(year), "month": JSONValue(month), "kind": kind.map(JSONValue.string),
     "items": .array(items.map(\.json)), "employer": .array(employer.map(\.json)), "gross": JSONValue(gross),
     "ded": JSONValue(ded), "net": JSONValue(net), "rate": JSONValue(rate), "ssbase": JSONValue(ssbase),
     "ssacc": JSONValue(ssacc), "taxbaseacc": JSONValue(taxbaseacc), "taxacc": JSONValue(taxacc),
     "pensionMonthly": JSONValue(pensionMonthly)]
  }

  /// `check` on it.
  public var problem: String? { check(items: items, gross: gross, ded: ded, net: net) }

  /// `checked(reading)` stored as a payslip.
  public func payslip(id: String, createdAt: String? = nil, fileName: String? = nil, hasPdf: Bool? = nil) -> Payslip {
    let note = problem
    return Payslip(id: id, year: year, month: month, kind: kind, items: items, employer: employer, gross: gross,
                   ded: ded, net: net, rate: rate, ssbase: ssbase, ssacc: ssacc, taxbaseacc: taxbaseacc, taxacc: taxacc,
                   pensionMonthly: pensionMonthly, status: note == nil ? .ok : .review, note: note ?? "",
                   fileName: fileName, hasPdf: hasPdf, createdAt: createdAt)
  }
}

/// A payslip with `checked()` applied: status and note from `check`.
public func checked(_ p: Payslip) -> Payslip {
  var p = p
  let note = check(items: p.items, gross: p.gross, ded: p.ded, net: p.net)
  p.status = note == nil ? .ok : .review
  p.note = note ?? ""
  return p
}

public let NUMBERS = ["gross", "ded", "net", "rate", "ssbase", "ssacc", "taxbaseacc", "taxacc", "pensionMonthly"]

private func num(_ v: JSONValue?) -> Double {
  let n = jsNumber(v)
  return n.isFinite ? jsRound(n * 100) / 100 : 0
}

/// Untrusted input (the AI's reading, an imported JSON) → the fields we store. Throws on a bad period.
public func clean(_ i: JSONValue?) throws(FinanceError) -> Reading {
  let year = jsTrunc(jsNumber(i?["year"])), month = jsTrunc(jsNumber(i?["month"]))
  guard year >= 1990 && year <= 2100 && month >= 1 && month <= 12 else {
    throw FinanceError("No se reconoce el periodo de la nómina")
  }
  let items = (i?["items"]?.array ?? []).prefix(200).compactMap { x -> PayslipItem? in
    guard let a = x.array, jsTruthy(a.first) else { return nil }
    let tag = a.count > 3 ? a[3].string.flatMap(Tag.init(rawValue:)) : nil
    return PayslipItem(jsStr(a[0]), num(a.count > 1 ? a[1] : nil), num(a.count > 2 ? a[2] : nil), tag)
  }
  let employer = (i?["employer"]?.array ?? []).prefix(50).compactMap { x -> EmployerLine? in
    guard let a = x.array, jsTruthy(a.first) else { return nil }
    return EmployerLine(jsStr(a[0]), num(a.count > 1 ? a[1] : nil))
  }
  return Reading(year: Int(year), month: Int(month), kind: jsStr(i?["kind"], 40), items: Array(items),
                 employer: Array(employer), gross: num(i?["gross"]), ded: num(i?["ded"]), net: num(i?["net"]),
                 rate: num(i?["rate"]), ssbase: num(i?["ssbase"]), ssacc: num(i?["ssacc"]),
                 taxbaseacc: num(i?["taxbaseacc"]), taxacc: num(i?["taxacc"]), pensionMonthly: num(i?["pensionMonthly"]))
}
