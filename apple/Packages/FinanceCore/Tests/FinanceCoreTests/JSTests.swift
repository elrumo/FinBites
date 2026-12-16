import Foundation
import Testing
@testable import FinanceCore

/// What JavaScript writes and reads (checked in bun), for the cases the fixtures don't reach.
@Test func jsNumbers() {
  let strings: [(Double, String)] = [
    (123456789012345680000, "123456789012345680000"), (1e21, "1e+21"), (-1e21, "-1e+21"), (1e-7, "1e-7"),
    (0.000001, "0.000001"), (2026, "2026"), (0.1 + 0.2, "0.30000000000000004"), (1.5e300, "1.5e+300"),
    (5e-324, "5e-324"), (-0.0, "0"), (12.5, "12.5"), (.nan, "NaN"), (-.infinity, "-Infinity"),
  ]
  for (v, s) in strings { #expect(jsString(v) == s, "String(\(v))") }
  let numbers: [(String, Double)] = [
    ("1.234", 1.234), ("", 0), (" 12 ", 12), ("0x1A", 26), ("1e3", 1000), (".5", 0.5), ("5.", 5), ("-.5", -0.5),
    ("Infinity", .infinity), ("-Infinity", -.infinity),
  ]
  for (s, v) in numbers { #expect(jsNumber(string: s) == v, "Number('\(s)')") }
  for s in ["abc", "1,5", "1e", "--1", "0x", "1 2"] { #expect(jsNumber(string: s).isNaN, "Number('\(s)')") }
  #expect(jsNumber(.array([.number(5)])) == 5)
  #expect(jsNumber(.bool(true)) == 1)
  #expect(jsNumber(.null) == 0)
}

@Test func spanishNumbers() {
  #expect(esNumber(-0.0) == "-0")
  #expect(es(-0.001, 2) == "-0")
  #expect(es(0.125, 2) == "0,13")
  #expect(es(2.5, 0) == "3")
  #expect(esNumber(12345.6789) == "12.345,679")
  #expect(esNumber(1234.5) == "1234,5")
  #expect(esNumber(.infinity) == "∞")
  #expect(eur(-0.0) == "0,00\u{00A0}€")
}

@Test func jsonRoundTrip() throws {
  let text = #"{"b":1,"a":[true,null,"x\"\né😀",-0.5e2],"c":{}}"#
  let v = try JSONValue.parse(text)
  #expect(v.object?.keys == ["b", "a", "c"])
  #expect(v.stringify() == #"{"b":1,"a":[true,null,"x\"\né😀",-50],"c":{}}"#)
  #expect(JSONValue.array([.number(.nan)]).stringify(indent: 2) == "[\n  null\n]")
}

@Test func toFixed() {
  #expect(jsToFixed(0.125, 2) == "0.13")
  #expect(jsToFixed(1.005, 2) == "1.00")
  #expect(jsToFixed(-0.0, 2) == "0.00")
  #expect(jsToFixed(-0.001, 2) == "-0.00")
  #expect(jsToFixed(123456.789, 4) == "123456.7890")
}

@Test func wholeEurosAndMonthLabels() {
  #expect(eur0(12345.6) == "12.346\u{00A0}€")
  #expect(eur0(1234.5) == "1235\u{00A0}€")
  let ps = [Payslip(id: "a", year: 2026, month: 1), Payslip(id: "b", year: 2026, month: 1), Payslip(id: "c", year: 2026, month: 2)]
  #expect(monthLabels(ps) == ["Ene", "Ene 2", "Feb"])
}
