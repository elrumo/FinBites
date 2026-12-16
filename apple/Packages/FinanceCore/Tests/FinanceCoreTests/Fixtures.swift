import Foundation
import Testing
@testable import FinanceCore

/// `apple/fixtures`, read in place (5 levels up from this file): works for `swift test` on macOS and Linux and for
/// `xcodebuild test`, with no copy to keep in step.
let fixtures = URL(fileURLWithPath: #filePath)
  .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  .deletingLastPathComponent().deletingLastPathComponent()
  .appending(path: "fixtures")

func fixture(_ name: String) -> JSONValue {
  try! JSONValue.parse(Data(contentsOf: fixtures.appending(path: "\(name).json")))
}

let payrollFx = fixture("payroll")
let rentaFx = fixture("renta")
/// The fixtures' inputs: the edge payslips and the demo, the two renta profiles and the made-up quote.
let payslips: [Payslip] = decode(payrollFx["payslips"])
let profiles: [TaxProfile] = decode(rentaFx["cleanProfiles"]?[1])

func decode<T: Decodable>(_ v: JSONValue?) -> T {
  let d = JSONDecoder()
  d.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "Infinity", negativeInfinity: "-Infinity", nan: "NaN")
  return try! d.decode(T.self, from: Data(v!.stringify().utf8))
}

/// Where `actual` differs from the fixture's `expected`: numbers exactly ("NaN" and "±Infinity" strings are those
/// numbers), objects by key whatever the order, arrays element by element.
func differences(_ actual: JSONValue?, _ expected: JSONValue?, _ path: String = "$") -> [String] {
  switch (actual, expected) {
  case (.number(let a)?, .number(let e)?):
    return a == e || (a.isNaN && e.isNaN) ? [] : ["\(path): \(jsString(a)) ≠ \(jsString(e))"]
  case (.number(let a)?, .string(let e)?) where ["NaN", "Infinity", "-Infinity"].contains(e):
    return jsString(a) == e ? [] : ["\(path): \(jsString(a)) ≠ \(e)"]
  case (.object(let a)?, .object(let e)?):
    let missing = Set(e.keys).subtracting(a.keys), extra = Set(a.keys).subtracting(e.keys)
    if !missing.isEmpty || !extra.isEmpty { return ["\(path): missing \(missing.sorted()), extra \(extra.sorted())"] }
    return e.keys.flatMap { differences(a[$0], e[$0], "\(path).\($0)") }
  case (.array(let a)?, .array(let e)?):
    if a.count != e.count { return ["\(path): \(a.count) elements ≠ \(e.count)"] }
    return zip(a, e).enumerated().flatMap { differences($1.0, $1.1, "\(path)[\($0)]") }
  default:
    return actual == expected ? [] : ["\(path): \(actual?.stringify() ?? "undefined") ≠ \(expected?.stringify() ?? "undefined")"]
  }
}

func expectSame(_ actual: JSONValue?, _ expected: JSONValue?, _ what: String = "", sourceLocation: SourceLocation = #_sourceLocation) {
  let d = differences(actual, expected)
  #expect(d.isEmpty, "\(what) \(d.count) differences: \(d.prefix(8).joined(separator: "\n"))", sourceLocation: sourceLocation)
}

/// A JSON number as an Int (years, months).
extension JSONValue { var int: Int { Int(number!) } }
