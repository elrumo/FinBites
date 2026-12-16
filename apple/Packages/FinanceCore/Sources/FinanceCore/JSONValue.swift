import Foundation

/// A JSON tree that keeps object keys in order, as JavaScript does, so `stringify` writes what `JSON.stringify` writes.
/// Numbers may be NaN or ±Infinity (JS values); `stringify` writes them as `null`, like JS.
public enum JSONValue: Sendable, Equatable {
  case null
  case bool(Bool)
  case number(Double)
  case string(String)
  case array([JSONValue])
  case object(JSONObject)
}

/// An object with its keys in insertion order. Setting an existing key keeps its place; setting nil removes it.
public struct JSONObject: Sendable, Equatable, Sequence {
  public private(set) var keys: [String] = []
  private var values: [String: JSONValue] = [:]

  public init() {}
  /// Pairs in order; nil values are left out (JS `undefined`).
  public init(_ pairs: [(String, JSONValue?)]) {
    for (k, v) in pairs { self[k] = v }
  }

  public subscript(key: String) -> JSONValue? {
    get { values[key] }
    set {
      if let newValue {
        if values.updateValue(newValue, forKey: key) == nil { keys.append(key) }
      } else if values.removeValue(forKey: key) != nil {
        keys.removeAll { $0 == key }
      }
    }
  }

  public var count: Int { keys.count }
  public func makeIterator() -> some IteratorProtocol<(key: String, value: JSONValue)> {
    keys.lazy.map { (key: $0, value: values[$0]!) }.makeIterator()
  }
}

extension JSONValue: ExpressibleByStringLiteral, ExpressibleByFloatLiteral, ExpressibleByIntegerLiteral,
  ExpressibleByBooleanLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral, ExpressibleByNilLiteral {
  public init(stringLiteral v: String) { self = .string(v) }
  public init(floatLiteral v: Double) { self = .number(v) }
  public init(integerLiteral v: Int) { self = .number(Double(v)) }
  public init(booleanLiteral v: Bool) { self = .bool(v) }
  public init(arrayLiteral v: JSONValue...) { self = .array(v) }
  /// `[k: v, …]` keeps the order written; a nil value is left out.
  public init(dictionaryLiteral v: (String, JSONValue?)...) { self = .object(JSONObject(v)) }
  public init(nilLiteral: ()) { self = .null }
}

public extension JSONValue {
  init(_ v: Double) { self = .number(v) }
  init(_ v: Int) { self = .number(Double(v)) }
  init(_ v: String) { self = .string(v) }
  init(_ v: Bool) { self = .bool(v) }
  init(_ v: Double?) { self = v.map { .number($0) } ?? .null }
  init(_ v: String?) { self = v.map { .string($0) } ?? .null }

  subscript(key: String) -> JSONValue? {
    if case .object(let o) = self { return o[key] }
    return nil
  }
  subscript(index: Int) -> JSONValue? {
    if case .array(let a) = self, a.indices.contains(index) { return a[index] }
    return nil
  }
  var object: JSONObject? { if case .object(let o) = self { return o }; return nil }
  var array: [JSONValue]? { if case .array(let a) = self { return a }; return nil }
  var string: String? { if case .string(let s) = self { return s }; return nil }
  var number: Double? { if case .number(let n) = self { return n }; return nil }
  var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
  var isNull: Bool { self == .null }
}

// MARK: - JSON.stringify

public extension JSONValue {
  /// What `JSON.stringify(value, null, indent)` writes: keys in order, numbers as JS writes them, NaN and ±Infinity as
  /// `null`, non-ASCII as it is.
  func stringify(indent: Int = 0) -> String {
    var out = ""
    write(to: &out, indent: indent, depth: 0)
    return out
  }

  private func write(to out: inout String, indent: Int, depth: Int) {
    switch self {
    case .null: out += "null"
    case .bool(let b): out += b ? "true" : "false"
    case .number(let n): out += n.isFinite ? jsString(n) : "null"
    case .string(let s): JSONValue.quote(s, into: &out)
    case .array(let a):
      if a.isEmpty { out += "[]"; return }
      out += "["
      for (i, v) in a.enumerated() {
        if i > 0 { out += "," }
        newline(&out, indent, depth + 1)
        v.write(to: &out, indent: indent, depth: depth + 1)
      }
      newline(&out, indent, depth)
      out += "]"
    case .object(let o):
      if o.count == 0 { out += "{}"; return }
      out += "{"
      for (i, (k, v)) in o.enumerated() {
        if i > 0 { out += "," }
        newline(&out, indent, depth + 1)
        JSONValue.quote(k, into: &out)
        out += indent > 0 ? ": " : ":"
        v.write(to: &out, indent: indent, depth: depth + 1)
      }
      newline(&out, indent, depth)
      out += "}"
    }
  }

  private func newline(_ out: inout String, _ indent: Int, _ depth: Int) {
    guard indent > 0 else { return }
    out += "\n" + String(repeating: " ", count: indent * depth)
  }

  static func quote(_ s: String, into out: inout String) {
    out += "\""
    for u in s.unicodeScalars {
      switch u {
      case "\"": out += "\\\""
      case "\\": out += "\\\\"
      case "\n": out += "\\n"
      case "\r": out += "\\r"
      case "\t": out += "\\t"
      case "\u{08}": out += "\\b"
      case "\u{0C}": out += "\\f"
      case let c where c.value < 0x20:
        let hex = String(c.value, radix: 16)
        out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
      default: out.unicodeScalars.append(u)
      }
    }
    out += "\""
  }
}

// MARK: - JSON.parse

public struct JSONParseError: Error, Sendable, CustomStringConvertible {
  public let offset: Int
  public var description: String { "JSON no válido en la posición \(offset)" }
}

public extension JSONValue {
  /// `JSON.parse`, keeping key order. A repeated key keeps its first place and its last value, as in JS.
  static func parse(_ text: String) throws(JSONParseError) -> JSONValue {
    var p = Parser(bytes: Array(text.utf8))
    p.skip()
    let v = try p.value()
    p.skip()
    guard p.i == p.bytes.count else { throw JSONParseError(offset: p.i) }
    return v
  }

  static func parse(_ data: Data) throws(JSONParseError) -> JSONValue {
    try parse(String(decoding: data, as: UTF8.self))
  }
}

private struct Parser {
  let bytes: [UInt8]
  var i = 0

  mutating func skip() {
    while i < bytes.count, [0x20, 0x0A, 0x0D, 0x09].contains(bytes[i]) { i += 1 }
  }

  func fail() -> JSONParseError { JSONParseError(offset: i) }

  mutating func literal(_ s: String, _ v: JSONValue) throws(JSONParseError) -> JSONValue {
    let u = Array(s.utf8)
    guard i + u.count <= bytes.count, Array(bytes[i..<i + u.count]) == u else { throw fail() }
    i += u.count
    return v
  }

  mutating func value() throws(JSONParseError) -> JSONValue {
    guard i < bytes.count else { throw fail() }
    switch bytes[i] {
    case UInt8(ascii: "{"):
      i += 1
      var o = JSONObject()
      skip()
      if i < bytes.count, bytes[i] == UInt8(ascii: "}") { i += 1; return .object(o) }
      while true {
        skip()
        guard i < bytes.count, bytes[i] == UInt8(ascii: "\"") else { throw fail() }
        let k = try string()
        skip()
        guard i < bytes.count, bytes[i] == UInt8(ascii: ":") else { throw fail() }
        i += 1
        skip()
        o[k] = try value()
        skip()
        guard i < bytes.count else { throw fail() }
        if bytes[i] == UInt8(ascii: ",") { i += 1; continue }
        if bytes[i] == UInt8(ascii: "}") { i += 1; return .object(o) }
        throw fail()
      }
    case UInt8(ascii: "["):
      i += 1
      var a: [JSONValue] = []
      skip()
      if i < bytes.count, bytes[i] == UInt8(ascii: "]") { i += 1; return .array(a) }
      while true {
        skip()
        a.append(try value())
        skip()
        guard i < bytes.count else { throw fail() }
        if bytes[i] == UInt8(ascii: ",") { i += 1; continue }
        if bytes[i] == UInt8(ascii: "]") { i += 1; return .array(a) }
        throw fail()
      }
    case UInt8(ascii: "\""): return .string(try string())
    case UInt8(ascii: "t"): return try literal("true", .bool(true))
    case UInt8(ascii: "f"): return try literal("false", .bool(false))
    case UInt8(ascii: "n"): return try literal("null", .null)
    default: return try number()
    }
  }

  mutating func number() throws(JSONParseError) -> JSONValue {
    let start = i
    let ok = Set("+-0123456789.eE".utf8)
    while i < bytes.count, ok.contains(bytes[i]) { i += 1 }
    guard i > start, let d = Double(String(decoding: bytes[start..<i], as: UTF8.self)) else { throw fail() }
    return .number(d)
  }

  mutating func hex4() throws(JSONParseError) -> UInt32 {
    guard i + 4 <= bytes.count, let v = UInt32(String(decoding: bytes[i..<i + 4], as: UTF8.self), radix: 16)
    else { throw fail() }
    i += 4
    return v
  }

  mutating func string() throws(JSONParseError) -> String {
    i += 1
    var out = [UInt8]()
    while i < bytes.count {
      let b = bytes[i]
      i += 1
      if b == UInt8(ascii: "\"") { return String(decoding: out, as: UTF8.self) }
      guard b == UInt8(ascii: "\\") else { out.append(b); continue }
      guard i < bytes.count else { throw fail() }
      let e = bytes[i]
      i += 1
      switch e {
      case UInt8(ascii: "n"): out.append(0x0A)
      case UInt8(ascii: "t"): out.append(0x09)
      case UInt8(ascii: "r"): out.append(0x0D)
      case UInt8(ascii: "b"): out.append(0x08)
      case UInt8(ascii: "f"): out.append(0x0C)
      case UInt8(ascii: "u"):
        var c = try hex4()
        if (0xD800..<0xDC00).contains(c), i + 6 <= bytes.count, bytes[i] == UInt8(ascii: "\\"),
           bytes[i + 1] == UInt8(ascii: "u") {
          let save = i
          i += 2
          let lo = try hex4()
          if (0xDC00..<0xE000).contains(lo) { c = 0x10000 + ((c - 0xD800) << 10) + (lo - 0xDC00) } else { i = save }
        }
        out.append(contentsOf: Array(String(Unicode.Scalar(c).map(Character.init) ?? "\u{FFFD}").utf8))
      default: out.append(e)
      }
    }
    throw fail()
  }
}
