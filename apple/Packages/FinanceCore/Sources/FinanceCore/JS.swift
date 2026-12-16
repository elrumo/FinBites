import Foundation

// The JavaScript semantics the TypeScript relies on (PARITY.md, "JavaScript semantics the port must copy").

/// `String(number)`: the shortest digits that round-trip, written with JS's exponent rules.
public func jsString(_ d: Double) -> String {
  if d.isNaN { return "NaN" }
  if d.isInfinite { return d < 0 ? "-Infinity" : "Infinity" }
  if d == 0 { return "0" }
  // Swift's description has the shortest round-trip digits too; only the layout differs.
  let desc = abs(d).description
  let parts = desc.split(separator: "e")
  var exp10 = parts.count > 1 ? Int(parts[1])! : 0
  let mantissa = parts[0]
  let dot = mantissa.firstIndex(of: ".")
  let intPart = dot.map { mantissa[..<$0] } ?? mantissa[...]
  let fracPart = dot.map { mantissa[mantissa.index(after: $0)...] } ?? ""
  var digits = Array(intPart + fracPart)
  exp10 += intPart.count  // value = 0.digits × 10^exp10
  while digits.first == "0" { digits.removeFirst(); exp10 -= 1 }
  while digits.last == "0" { digits.removeLast() }
  let k = digits.count, n = exp10
  let s = String(digits)
  var out: String
  if k <= n && n <= 21 {
    out = s + String(repeating: "0", count: n - k)
  } else if 0 < n && n <= 21 {
    out = String(digits[..<n]) + "." + String(digits[n...])
  } else if -6 < n && n <= 0 {
    out = "0." + String(repeating: "0", count: -n) + s
  } else {
    let e = n - 1
    out = String(digits[0]) + (k > 1 ? "." + String(digits[1...]) : "") + "e" + (e >= 0 ? "+" : "-") + String(abs(e))
  }
  return d < 0 ? "-" + out : out
}

/// `Math.round`: halves go up (towards +∞), also for negatives.
public func jsRound(_ x: Double) -> Double {
  guard x.isFinite else { return x }
  let r = x.rounded(.down)
  return x - r >= 0.5 ? r + 1 : r
}

/// `Math.trunc`.
public func jsTrunc(_ x: Double) -> Double { x.isFinite ? x.rounded(.towardZero) : x }

/// JS truthiness of a JSON value (no `undefined` here: use nil).
public func jsTruthy(_ v: JSONValue?) -> Bool {
  switch v {
  case nil, .null?: return false
  case .bool(let b)?: return b
  case .number(let n)?: return !(n == 0 || n.isNaN)
  case .string(let s)?: return !s.isEmpty
  case .array?, .object?: return true
  }
}

/// `String(v)` for a JSON value; nil is `undefined`.
public func jsString(_ v: JSONValue?) -> String {
  switch v {
  case nil: return "undefined"
  case .null?: return "null"
  case .bool(let b)?: return b ? "true" : "false"
  case .number(let n)?: return jsString(n)
  case .string(let s)?: return s
  case .array(let a)?: return a.map { $0 == .null ? "" : jsString($0) }.joined(separator: ",")
  case .object?: return "[object Object]"
  }
}

/// `Number(v)`: `""` → 0, `"1.234"` → 1.234, `null` → 0, `true` → 1, `[5]` → 5, anything else that isn't a number → NaN.
public func jsNumber(_ v: JSONValue?) -> Double {
  switch v {
  case nil: return .nan
  case .null?: return 0
  case .bool(let b)?: return b ? 1 : 0
  case .number(let n)?: return n
  case .string(let s)?: return jsNumber(string: s)
  case .array?: return jsNumber(string: jsString(v))
  case .object?: return .nan
  }
}

/// `Number(string)`: StringNumericLiteral, with whitespace trimmed.
public func jsNumber(string s: String) -> Double {
  let t = jsTrim(s)
  if t.isEmpty { return 0 }
  switch t {
  case "Infinity", "+Infinity": return .infinity
  case "-Infinity": return -.infinity
  default: break
  }
  let lower = t.lowercased()
  for (prefix, radix) in [("0x", 16), ("0o", 8), ("0b", 2)] where lower.hasPrefix(prefix) {
    let body = lower.dropFirst(2)
    guard !body.isEmpty, body.allSatisfy({ $0.isHexDigit && Int(String($0), radix: radix) != nil }) else { return .nan }
    return body.reduce(0.0) { $0 * Double(radix) + Double(Int(String($1), radix: radix)!) }
  }
  // Decimal literal: [+-] digits [. digits] [e[+-]digits], at least one digit in the mantissa.
  let chars = Array(t)
  var i = 0
  if i < chars.count, chars[i] == "+" || chars[i] == "-" { i += 1 }
  var mantissaDigits = 0
  while i < chars.count, chars[i].isASCII, chars[i].isNumber { i += 1; mantissaDigits += 1 }
  if i < chars.count, chars[i] == "." {
    i += 1
    while i < chars.count, chars[i].isASCII, chars[i].isNumber { i += 1; mantissaDigits += 1 }
  }
  guard mantissaDigits > 0 else { return .nan }
  if i < chars.count, chars[i] == "e" || chars[i] == "E" {
    i += 1
    if i < chars.count, chars[i] == "+" || chars[i] == "-" { i += 1 }
    var expDigits = 0
    while i < chars.count, chars[i].isASCII, chars[i].isNumber { i += 1; expDigits += 1 }
    guard expDigits > 0 else { return .nan }
  }
  guard i == chars.count else { return .nan }
  var literal = t
  if literal.hasSuffix(".") { literal += "0" }
  if literal.hasPrefix(".") || literal.hasPrefix("-.") || literal.hasPrefix("+.") {
    literal = literal.replacingOccurrences(of: ".", with: "0.", options: [], range: literal.range(of: "."))
  }
  return Double(literal.replacingOccurrences(of: ".e", with: ".0e").replacingOccurrences(of: ".E", with: ".0E")) ?? .nan
}

/// `String.prototype.trim`: whitespace and line terminators at both ends.
public func jsTrim(_ s: String) -> String {
  let ws: (Unicode.Scalar) -> Bool = { $0.properties.isWhitespace || $0 == "\u{FEFF}" }
  let u = s.unicodeScalars
  guard let first = u.firstIndex(where: { !ws($0) }), let last = u.lastIndex(where: { !ws($0) }) else { return "" }
  return String(u[first...last])
}

/// `s.slice(0, max)`: JS counts UTF-16 code units; a cut inside a surrogate pair drops the pair.
public func jsSlice(_ s: String, _ max: Int) -> String {
  guard s.utf16.count > max else { return s }
  var out = String.UnicodeScalarView()
  var n = 0
  for u in s.unicodeScalars {
    n += u.utf16.count
    if n > max { break }
    out.append(u)
  }
  return String(out)
}

/// `String(v ?? '').trim().slice(0, max)`, the TS `str()` used to clean untrusted input.
public func jsStr(_ v: JSONValue?, _ max: Int = 120) -> String {
  guard let v, v != .null else { return "" }
  return jsSlice(jsTrim(jsString(v)), max)
}

/// `name.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase()`.
public func jsFold(_ s: String) -> String {
  let scalars = s.decomposedStringWithCanonicalMapping.unicodeScalars.filter { !(0x300...0x36F).contains($0.value) }
  return String(String.UnicodeScalarView(scalars)).lowercased()
}

/// `Number.EPSILON`.
public let jsEpsilon = Double.ulpOfOne
