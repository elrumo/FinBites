import FinanceCore
import Foundation

/// A reading that doesn't add up, put right with the layout text it was read from, or nil.
///
/// Apple's models read concept names better than columns: they put a "(Cotización)" line under deductions, or count a
/// breakdown twice, where the layout says otherwise. So each item takes its amounts from its own row: the one that
/// ends where the total devengado ends is its earning, where the total a deducir ends its deduction. Then, when a
/// column is over by exactly one item's amount, that item goes (a breakdown or an informative line; the later one when
/// two match). Only a reading that then adds up comes back.
/// ponytail: native only (PARITY.md); the server's model reads columns well. Port it to payslips.ts if it doesn't.
func fixColumns(_ r: Reading, layout: String) -> Reading? {
  let rows = layout.split(separator: "\n", omittingEmptySubsequences: false).map { (line: String($0), amounts: amounts(in: $0)) }
  let near = { (a: Double, b: Double) in abs(a - b) < 0.005 }
  // The column a total ends in: its last row (the footer comes last).
  let end = { (total: Double) in rows.last { $0.amounts.contains { near($0.value, total) } }?.amounts.last { near($0.value, total) }?.end }
  guard r.gross != 0, r.ded != 0, let ge = end(r.gross), let de = end(r.ded), abs(ge - de) > 4 else { return nil }

  var fixed = r
  var from = 0
  for k in fixed.items.indices {
    let concept = fixed.items[k].concept
    // In order, so "Deducción ESPP" after "Deducción ESPP Variable" finds its own row.
    // ponytail: substring match; a concept the model renamed keeps the model's amounts.
    guard !concept.isEmpty, let i = rows.indices[min(from, rows.count)...].first(where: { rows[$0].line.contains(concept) })
            ?? rows.indices.first(where: { rows[$0].line.contains(concept) }) else { continue }
    from = i + 1
    let earning = rows[i].amounts.last { abs($0.end - ge) <= 2 }?.value ?? 0
    let deduction = rows[i].amounts.last { abs($0.end - de) <= 2 }?.value ?? 0
    if earning != 0 || deduction != 0 { fixed.items[k].earning = earning; fixed.items[k].deduction = deduction }
  }
  for (amount, total) in [(\PayslipItem.earning, r.gross), (\PayslipItem.deduction, r.ded)] {
    let over = sum(fixed.items) { $0[keyPath: amount] } - total
    if abs(over) >= 0.005, let k = fixed.items.indices.last(where: { near(fixed.items[$0][keyPath: amount], over) }) {
      fixed.items.remove(at: k)
    }
  }
  return fixed.problem == nil ? fixed : nil
}

/// The amounts on a layout row and the column (UTF-16 offset, as layoutPages counts) each one ends at.
/// "1.234,56", "1,234.56" and "1234.56" are all 1234.56: a separator before one or two last digits is the decimal one.
func amounts(in line: Substring) -> [(value: Double, end: Int)] {
  line.matches(of: /\S+/).compactMap { m in
    let s = m.output
    guard s.wholeMatch(of: /-?[\d.,]*\d/) != nil else { return nil }
    let whole = { (t: Substring) in t.filter { $0 != "." && $0 != "," } }
    let sep = s.lastIndex { $0 == "." || $0 == "," }
    let text = sep.map { s.distance(from: $0, to: s.endIndex) <= 3 ? "\(whole(s[..<$0])).\(s[s.index(after: $0)...])" : whole(s) } ?? String(s)
    return Double(text).map { ($0, line.utf16.distance(from: line.startIndex, to: m.range.upperBound)) }
  }
}
