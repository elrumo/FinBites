import FinanceCore
import Foundation

// server/utils/payslips.ts: what leaves the app (redactIds) and what comes back (readAnswer, pageRanges).

private func rx(_ s: String) -> Regex<AnyRegexOutput> {
  try! Regex(s).wordBoundaryKind(.simple).asciiOnlyWordCharacters().asciiOnlyDigits()
}
nonisolated(unsafe) private let IBAN = rx(#"\bES\d{2}(?: {0,3}[\d*]{4}){5}"#)
nonisolated(unsafe) private let DNI = rx(#"\b\d{8} ?-?[A-Z]\b|\b[XYZ] ?-?\d{7} ?-?[A-Z]\b"#)
nonisolated(unsafe) private let NAF = rx(#"\b\d{2}[ /-]?\d{8}[ /-]?\d{2}\b"#)

/// Account numbers and personal ids, out of the text before it leaves the app.
public func redactIds(_ text: String) -> String {
  text.replacing(IBAN, with: "[IBAN]").replacing(DNI, with: "[DNI]").replacing(NAF, with: "[NAF]")
}

/// The JSON in a model's answer: from its first { or [ to its last } or ].
func answerJSON(_ answer: String) throws -> JSONValue {
  guard let start = answer.firstIndex(where: { $0 == "{" || $0 == "[" }),
        let end = answer.lastIndex(where: { $0 == "}" || $0 == "]" }), start <= end else { throw FinanceError("") }
  return try JSONValue.parse(String(answer[start...end]))
}

/// The payslips in a model's answer, cleaned, and what's wrong with any.
public struct ReadAnswer: Sendable {
  public var data: [Reading] = []
  public var problems: [String] = []
  public var json: JSONValue { ["data": .array(data.map(\.json)), "problems": .array(problems.map(JSONValue.string))] }
}

/// `{ payslips: […] }`, an array, or one payslip → each one cleaned and checked. With the `layout` it was read from, a
/// payslip that doesn't add up gets its columns put right first (`fixColumns`).
public func readAnswer(_ answer: String, layout: String? = nil) -> ReadAnswer {
  var out = ReadAnswer()
  var list: [JSONValue] = []
  do {
    let j = try answerJSON(answer)
    list = j.array ?? j["payslips"]?.array ?? [j]
  } catch {
    out.problems.append("La respuesta no es un JSON válido con la forma pedida")
  }
  for x in list {
    do {
      var d = try clean(x)
      if d.problem != nil, let layout, let fixed = fixColumns(d, layout: layout) { d = fixed }
      out.data.append(d)
      if let note = check(items: d.items, gross: d.gross, ded: d.ded, net: d.net) { out.problems.append("\(periodLabel(d)): \(note)") }
    } catch {
      out.problems.append(error.message)
    }
  }
  if list.isEmpty && out.problems.isEmpty { out.problems.append("No hay ninguna nómina en la respuesta") }
  return out
}

/// The split call's answer → each payslip's first and last page, in order, within the document and not overlapping.
public func pageRanges(_ answer: String, pages: Int) -> [ClosedRange<Int>] {
  guard let j = try? answerJSON(answer) else { return [] }
  let int = { (v: JSONValue?) -> Int? in v?.number.flatMap { $0.rounded(.towardZero) == $0 && abs($0) < 1e9 ? Int($0) : nil } }
  let ranges = stableSorted((j.array ?? j["payslips"]?.array ?? []).compactMap { r -> ClosedRange<Int>? in
    guard let a = int(r[0]), let b = int(r[1]), r.array != nil, a >= 1, a <= b, b <= pages else { return nil }
    return a...b
  }) { $0.lowerBound < $1.lowerBound }
  return ranges.indices.filter { $0 == 0 || ranges[$0].lowerBound > ranges[$0 - 1].upperBound }.map { ranges[$0] }
}
