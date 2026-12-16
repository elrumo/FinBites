import Foundation

// ← shared/utils/trends.ts: "Evolución", per year or per month, as they are or compared.

public enum Metric: String, Sendable, Codable, CaseIterable, Hashable {
  case gross, net, tax, ss, espp, rsu, bonus
  public var label: String {
    switch self {
    case .gross: "Bruto"
    case .net: "Líquido"
    case .tax: "IRPF retenido"
    case .ss: "Seguridad Social"
    case .espp: "Acciones ESPP"
    case .rsu: "Acciones RSU"
    case .bonus: "Incentivos"
    }
  }
  public func get(_ p: Payslip) -> Double {
    switch self {
    case .gross: p.gross
    case .net: p.net
    case .tax: cats(p)[.tax]
    case .ss: cats(p)[.ss]
    case .espp: cats(p)[.espp]
    case .rsu: earned(p, [.shares])
    case .bonus: earned(p, [.variable, .prior])
    }
  }
}

private func earned(_ p: Payslip, _ tags: [Tag]) -> Double { sum(p.items) { tags.contains(tagOf($0)) ? $0.earning : 0 } }

/// value: as they are. yoy: change on the same period a year before. mom: on the month before (months only).
public enum Compare: String, Sendable, Codable, CaseIterable, Hashable { case value, yoy, mom }

/// `rate` = IRPF retenido over Bruto, in %. `printed` = the payslips' IRPF %, weighted by gross. Compared, metrics are
/// a % change and both rates a difference in points.
public struct TrendRow: Sendable, Hashable {
  public var x: String
  public var id: String?
  public var values: [Metric: Double]
  public var rate: Double
  public var printed: Double
  public subscript(m: Metric) -> Double { values[m] ?? .nan }
  public var json: JSONValue {
    .object(JSONObject([("x", .string(x)), ("id", id.map(JSONValue.string))]
      + Metric.allCases.map { ($0.rawValue, .number(self[$0])) }
      + [("rate", .number(rate)), ("printed", .number(printed))]))
  }
}

private struct Totals { var values: [Metric: Double]; var rate: Double; var printed: Double }

private func totals(_ ps: [Payslip]) -> Totals {
  var t: [Metric: Double] = [:]
  for m in Metric.allCases { t[m] = sum(ps, m.get) }
  let rated = ps.filter { $0.rate > 0 }
  let ratedGross = sum(rated) { $0.gross }
  return Totals(values: t, rate: jsTruthy(t[.gross]!) ? t[.tax]! / t[.gross]! * 100 : .nan,
                printed: jsTruthy(ratedGross) ? sum(rated) { $0.rate * $0.gross } / ratedGross : .nan)
}

/// NaN = no base to compare with.
private func diff(_ now: Totals, _ before: Totals) -> Totals {
  var v: [Metric: Double] = [:]
  for m in Metric.allCases { v[m] = before.values[m]! > 0.5 ? (now.values[m]! - before.values[m]!) / before.values[m]! * 100 : .nan }
  return Totals(values: v, rate: now.rate - before.rate, printed: now.printed - before.printed)
}

private func row(_ x: String, _ id: String? = nil, _ t: Totals) -> TrendRow {
  TrendRow(x: x, id: id, values: t.values, rate: t.rate, printed: t.printed)
}

/// Compared, a year is set against the one before over the months both have.
public func perYear(_ ps: [Payslip], _ compare: Compare = .value) -> [TrendRow] {
  let years = byYear(ps)
  func shared(_ a: [Payslip], _ b: [Payslip]) -> [Payslip] { a.filter { p in b.contains { $0.month == p.month } } }
  return years.compactMap { y, cur in
    if compare == .value { return row(String(y), nil, totals(cur)) }
    guard let prev = years[year: y - 1] else { return nil }
    return row(String(y), nil, diff(totals(shared(cur, prev)), totals(shared(prev, cur))))
  }
}

/// One row per month that has payslips, oldest first; compared, only months whose base has payslips. `id` = its first
/// payslip.
public func perMonth(_ ps: [Payslip], _ compare: Compare = .value) -> [TrendRow] {
  var keys: [String] = [], months: [String: [Payslip]] = [:]
  func key(_ y: Int, _ m: Int) -> String { "\(y)-\(m)" }
  for p in stableSorted(ps, by: byPeriod) {
    let k = key(p.year, p.month)
    if months[k] == nil { keys.append(k) }
    months[k, default: []].append(p)
  }
  return keys.compactMap { k in
    let list = months[k]!
    let (y, m, id) = (list[0].year, list[0].month, list[0].id)
    let x = "\(MONTHS[m - 1].prefix(3)) \(String(y).dropFirst(2))"
    if compare == .value { return row(x, id, totals(list)) }
    guard let base = months[compare == .yoy ? key(y - 1, m) : m == 1 ? key(y - 1, 12) : key(y, m - 1)] else { return nil }
    return row(x, id, diff(totals(list), totals(base)))
  }
}
