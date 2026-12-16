import FinanceCore
import Foundation

// The web's JSON copy and CSV (app/pages/nominas.vue), and its import (server/utils/payslips.ts importPayslips).

/// `JSON.stringify(payslips, null, 1)`: the web's `nominas.json`.
public func exportJSON(_ ps: [Payslip]) -> Data {
  Data(JSONValue.array(ps.map(\.json)).stringify(indent: 1).utf8)
}

/// The web's `nominas.csv`: UTF-8 with BOM, `;`, decimal comma, by period.
public func exportCSV(_ ps: [Payslip]) -> Data {
  func num(_ v: Double) -> String { jsToFixed(v, 2).replacingOccurrences(of: ".", with: ",") }
  let head = ["Año", "Mes", "Tipo", "Bruto", "Deducciones", "Líquido", "IRPF %", "Estado"].joined(separator: ";")
  let lines = stableSorted(ps, by: byPeriod).map { p in
    [String(p.year), String(p.month), p.kind ?? "", num(p.gross), num(p.ded), num(p.net), num(p.rate), p.status.rawValue]
      .joined(separator: ";")
  }
  return Data(("\u{FEFF}" + ([head] + lines).joined(separator: "\n")).utf8)
}

/// What an import skips: a payslip with the same period and amounts.
func importKey(_ p: some Slip) -> String { "\(p.year)-\(p.month)-\(jsString(p.gross))-\(jsString(p.net))" }

/// The web's two shapes (a `Payslip` array, or `{ years: { "2025": [...] } }`) → the new readings, cleaned, and how
/// many were already in `existing`. Every row is checked before anything is kept, so a bad one imports nothing.
func importReadings(_ data: Data, existing: [Payslip]) throws(FinanceError) -> (new: [Reading], skipped: Int) {
  let none = FinanceError(String(localized: "No hay nóminas en el JSON"))
  guard let j = try? JSONValue.parse(data) else { throw none }
  let rows: [JSONValue]
  if let a = j.array {
    rows = a
  } else {
    // Object.values(years).flat(): integer keys in numeric order first, then the rest as written.
    let years = j["years"]
    let values = years?.array ?? years?.object.map { o in
      let index = { (k: String) -> UInt32? in
        k == "0" || (k.first != "0" && k.allSatisfy(\.isASCII) && k.allSatisfy(\.isNumber)) ? UInt32(k).flatMap { $0 < .max ? $0 : nil } : nil
      }
      let ints = o.keys.compactMap { k in index(k).map { (k, $0) } }.sorted { $0.1 < $1.1 }.map(\.0)
      return (ints + o.keys.filter { index($0) == nil }).map { o[$0]! }
    } ?? []
    rows = values.flatMap { $0.array ?? [$0] }
  }
  if rows.isEmpty || rows.count > 600 { throw none }
  var readings: [Reading] = []
  for row in rows { readings.append(try clean(row)) }
  var seen = Set(existing.map(importKey)), new: [Reading] = []
  for r in readings where seen.insert(importKey(r)).inserted { new.append(r) }
  return (new, readings.count - new.count)
}
