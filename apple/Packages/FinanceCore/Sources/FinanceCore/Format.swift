import Foundation

// es-ES number formatting by hand, so it can't drift with the OS's ICU: what `Intl.NumberFormat('es-ES')` writes.
// Rounding is "half expand" on the double's exact value; four-digit integers aren't grouped (minimumGroupingDigits 2);
// the minus is "-" and -0 keeps it.

/// A number in es-ES with between `min` and `max` decimals (`toLocaleString('es-ES', …)`; the default is 0…3).
public func esNumber(_ v: Double, min: Int = 0, max: Int = 3) -> String {
  if v.isNaN { return "NaN" }
  if v.isInfinite { return v < 0 ? "-∞" : "∞" }
  let negative = v.sign == .minus
  // The exact decimal expansion (80 places is exact for every |v| ≥ 1e-6; smaller values round to 0 before that).
  let exact = String(format: "%.80f", abs(v))
  let dot = exact.firstIndex(of: ".")!
  var intDigits = Array(exact[..<dot])
  var frac = Array(exact[exact.index(after: dot)...])
  let roundUp = frac.count > max && frac[max] >= "5"
  frac = Array(frac.prefix(max))
  if roundUp {
    var carry = true
    for i in frac.indices.reversed() where carry {
      if frac[i] == "9" { frac[i] = "0" } else { frac[i] = Character(UnicodeScalar(frac[i].asciiValue! + 1)); carry = false }
    }
    for i in intDigits.indices.reversed() where carry {
      if intDigits[i] == "9" { intDigits[i] = "0" } else {
        intDigits[i] = Character(UnicodeScalar(intDigits[i].asciiValue! + 1)); carry = false
      }
    }
    if carry { intDigits.insert("1", at: 0) }
  }
  while frac.count > min, frac.last == "0" { frac.removeLast() }
  var int = String(intDigits)
  if int.count >= 5 {
    var grouped = ""
    for (i, c) in int.enumerated() {
      if i > 0, (int.count - i) % 3 == 0 { grouped += "." }
      grouped.append(c)
    }
    int = grouped
  }
  return (negative ? "-" : "") + int + (frac.isEmpty ? "" : "," + String(frac))
}

/// `eur(v)`: `12.345,68 €`, with a no-break space; |v| < 0,005 is 0.
public func eur(_ v: Double) -> String {
  esNumber(abs(v) < 0.005 ? 0 : v, min: 2, max: 2) + "\u{00A0}€"
}

/// `pct(v)`: `19,60 %`.
public func pct(_ v: Double) -> String { esNumber(v, min: 2, max: 2) + " %" }

/// `v.toLocaleString('es-ES', { maximumFractionDigits: d })`.
public func es(_ v: Double, _ d: Int = 2) -> String { esNumber(v, min: 0, max: d) }

/// `v.toFixed(d)`: exactly `d` decimals with a ".", no grouping, rounded half up on the exact value (|v| < 1e21).
public func jsToFixed(_ v: Double, _ d: Int) -> String {
  if !v.isFinite || abs(v) >= 1e21 { return jsString(v) }
  return esNumber(v == 0 ? 0 : v, min: d, max: d).replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
}

/// `eur0(v)`: whole euros, for chart axes and tooltips (`12.346 €`).
public func eur0(_ v: Double) -> String { esNumber(v, min: 0, max: 0) + "\u{00A0}€" }

/// Month labels that stay unique when a month has a second payslip ("Ene", "Ene 2").
public func monthLabels(_ ps: [Payslip]) -> [String] {
  var seen: [String: Int] = [:]
  return ps.map { p in
    let m = String(MONTHS[p.month - 1].prefix(3))
    let n = (seen[m] ?? 0) + 1
    seen[m] = n
    return n > 1 ? "\(m) \(n)" : m
  }
}
