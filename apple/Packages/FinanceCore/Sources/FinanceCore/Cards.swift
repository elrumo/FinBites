import Foundation

// ← shared/utils/cards.ts: Resumen's cards. A card's label, value, hint and tone are text with {formula} holes, worked
// out on the year being looked at. Formulas are a small language over JavaScript values, never eval.

public struct Card: Sendable, Hashable, Codable, Identifiable {
  public var id, label, icon, value, hint, tone: String
  public init(id: String, label: String, icon: String, value: String, hint: String, tone: String) {
    self.id = id; self.label = label; self.icon = icon; self.value = value; self.hint = hint; self.tone = tone
  }
  public var json: JSONValue {
    ["id": .string(id), "label": .string(label), "icon": .string(icon), "value": .string(value), "hint": .string(hint),
     "tone": .string(tone)]
  }
}

/// What a user who never changed them sees.
public let DEFAULT_CARDS: [Card] = [
  Card(id: "gross", label: "Bruto", icon: "i-lucide-banknote", value: "{eur(a.gross)}",
       hint: "{p ? signed(change(a.gross, p.gross)) + ' % vs año anterior' : a.count + ' nóminas'}", tone: ""),
  Card(id: "net", label: "Líquido", icon: "i-lucide-wallet", value: "{eur(a.net)}",
       hint: "{p ? signed(change(a.net, p.net)) + ' % vs año anterior' : pct(a.net / a.gross * 100) + ' del bruto'}", tone: ""),
  Card(id: "withheld", label: "IRPF retenido", icon: "i-lucide-receipt", value: "{eur(a.withheld)}",
       hint: "Tipo medio {pct(a.withheld / a.estimate.base * 100 || 0)}", tone: ""),
  Card(id: "rate", label: "Retenido / bruto", icon: "i-lucide-percent", value: "{pct(a.rate)}",
       hint: "{c ? signed(c.rate) + ' p.p. vs año anterior · ' : ''}en nómina {pct(a.printed)}", tone: ""),
  Card(id: "renta", label: "Renta: {a.estimate.refund >= 0 ? 'a devolver' : 'a pagar'}", icon: "i-lucide-landmark",
       value: "{eur(abs(a.estimate.refund))}", hint: "Estimación · tramo marginal {pct(a.estimate.marginal)}",
       tone: "{a.estimate.refund >= 0 ? 'success' : 'error'}"),
]

/// What formulas read: `a` = the year's summary (annual() with the renta estimate, plus `rate` and `printed`), `p` =
/// the year before's (if any), `c` = perYear's change on the same months of the year before (if any), `s` = the year's
/// shares with the ESPP `discount` of the memories: espp paid, esppMarket, rsu, and with the quote `q` shares, value
/// today, gain and pct (NaN without it, which eur() shows as '—').
public struct CardData: Sendable, Equatable {
  public var year: Int
  public var a: JSONValue?
  public var p: JSONValue?
  public var c: JSONValue?
  public var s: JSONValue
  /// As JSON.stringify writes it: undefined fields left out.
  public var json: JSONValue { ["year": JSONValue(year), "a": a, "p": p, "c": c, "s": s] }
}

public func cardData(_ ps: [Payslip], _ profiles: [TaxProfile], _ year: Int, _ discount: Double = 0, _ q: Quote? = nil) -> CardData {
  let years = byYear(ps)
  let rows = perYear(ps)
  func summary(_ y: Int) -> JSONValue? {
    guard let list = years[year: y] else { return nil }
    let a = annual(y, list, years[year: y + 1] ?? [])
    let row = rows.first { $0.x == String(y) }
    guard case .object(var o) = a.json() else { return nil }
    o["estimate"] = taxcalc(withProfile(a.taxIn, profiles.first { $0.year == y })).json
    o["rate"] = .number(row?.rate ?? .nan)
    o["printed"] = .number(row?.printed ?? .nan)
    return .object(o)
  }
  let h = quoted(holding(lots(years[year: year] ?? [], q, discount)), q)
  let s: JSONValue = ["discount": .number(discount), "espp": .number(h.espp), "esppMarket": .number(h.esppMarket),
                      "rsu": .number(h.rsu), "shares": .number(h.shares), "value": .number(h.value), "gain": .number(h.gain),
                      "pct": .number(h.pct)]
  return CardData(year: year, a: summary(year), p: summary(year - 1),
                  c: perYear(ps, .yoy).first { $0.x == String(year) }?.json, s: s)
}

/// A JavaScript value, as formulas see them.
public enum JSValue: Sendable, Equatable {
  case undefined, null, bool(Bool), number(Double), string(String), object(JSONValue)

  init(_ v: JSONValue?) {
    switch v {
    case nil: self = .undefined
    case .null?: self = .null
    case .bool(let b)?: self = .bool(b)
    case .number(let n)?: self = .number(n)
    case .string(let s)?: self = .string(s)
    case let o?: self = .object(o)
    }
  }

  var truthy: Bool {
    switch self {
    case .undefined, .null: false
    case .bool(let b): b
    case .number(let n): !(n == 0 || n.isNaN)
    case .string(let s): !s.isEmpty
    case .object: true
    }
  }

  var toNumber: Double {
    switch self {
    case .undefined: .nan
    case .null: 0
    case .bool(let b): b ? 1 : 0
    case .number(let n): n
    case .string(let s): jsNumber(string: s)
    case .object(let o): jsNumber(o)
    }
  }

  public var toString: String {
    switch self {
    case .undefined: "undefined"
    case .null: "null"
    case .bool(let b): b ? "true" : "false"
    case .number(let n): jsString(n)
    case .string(let s): s
    case .object(let o): jsString(o)
    }
  }

  /// `===`.
  static func strictEquals(_ l: JSValue, _ r: JSValue) -> Bool {
    switch (l, r) {
    case (.number(let a), .number(let b)): a == b
    default: l == r
    }
  }
}

private extension JSValue {
  var isNumber: Bool { if case .number = self { return true }; return false }
  var finite: Double? { if case .number(let n) = self, n.isFinite { return n }; return nil }
}

/// `es(v, d)` with d as JS passes it: undefined → the default.
private func digits(_ v: JSValue?, _ fallback: Int) -> Int {
  guard let v, v != .undefined else { return fallback }
  return Int(v.toNumber)
}

private let FNS: [String: @Sendable ([JSValue]) -> JSValue] = [
  "eur": { a in a.first?.finite.map { .string(eur($0)) } ?? .string("—") },
  "pct": { a in a.first?.finite.map { .string(pct($0)) } ?? .string("—") },
  "num": { a in a.first?.finite.map { .string(es($0, digits(a.count > 1 ? a[1] : nil, 2))) } ?? .string("—") },
  "signed": { a in
    guard let v = a.first?.finite else { return .string("—") }
    return .string((v >= 0 ? "+" : "") + es(v, digits(a.count > 1 ? a[1] : nil, 1)))
  },
  "change": { a in
    guard let now = a.first?.finite, a.count > 1, let before = a[1].finite, before != 0 else { return .number(.nan) }
    return .number((now - before) / abs(before) * 100)
  },
  "abs": { a in .number(abs((a.first ?? .undefined).toNumber)) },
  "min": { a in .number(a.reduce(Double.infinity) { m, x in let n = x.toNumber; return m.isNaN || n.isNaN ? .nan : Swift.min(m, n) }) },
  "max": { a in .number(a.reduce(-Double.infinity) { m, x in let n = x.toNumber; return m.isNaN || n.isNaN ? .nan : Swift.max(m, n) }) },
  "round": { a in
    let v = (a.first ?? .undefined).toNumber
    let d = a.count > 1 && a[1] != .undefined ? a[1].toNumber : 0
    let p = pow(10, d)
    return .number(jsRound(v * p) / p)
  },
]

private struct Tok { enum Kind { case n, s, i, o }; let k: Kind; let v: String }
private let OPS2 = ["==", "!=", ">=", "<=", "&&", "||"]
private let OPS1 = Set("-+*/%()<>!?:,.")

private func isJSSpace(_ c: Character) -> Bool {
  c.unicodeScalars.allSatisfy { $0.properties.isWhitespace || $0 == "\u{FEFF}" }
}

/// The tokens of a formula (`TOKEN`), or the error for the first part it can't read.
private func tokenize(_ src: String) throws(FinanceError) -> [Tok] {
  let s = Array(src)
  var toks: [Tok] = [], pos = 0
  while pos < s.count {
    var i = pos
    while i < s.count, isJSSpace(s[i]) { i += 1 }
    func ascii(_ c: Character, _ test: (Character) -> Bool) -> Bool { c.isASCII && test(c) }
    if i < s.count, ascii(s[i], \.isNumber) {
      var j = i
      while j < s.count, ascii(s[j], \.isNumber) { j += 1 }
      if j + 1 < s.count, s[j] == ".", ascii(s[j + 1], \.isNumber) {
        j += 1
        while j < s.count, ascii(s[j], \.isNumber) { j += 1 }
      }
      toks.append(Tok(k: .n, v: String(s[i..<j]))); pos = j; continue
    }
    if i < s.count, s[i] == "'", let close = s[(i + 1)...].firstIndex(of: "'") {
      toks.append(Tok(k: .s, v: String(s[(i + 1)..<close]))); pos = close + 1; continue
    }
    if i < s.count, ascii(s[i], { $0.isLetter || $0 == "_" }) {
      var j = i + 1
      while j < s.count, ascii(s[j], { $0.isLetter || $0.isNumber || $0 == "_" }) { j += 1 }
      toks.append(Tok(k: .i, v: String(s[i..<j]))); pos = j; continue
    }
    if i + 1 < s.count, OPS2.contains(String(s[i...(i + 1)])) {
      toks.append(Tok(k: .o, v: String(s[i...(i + 1)]))); pos = i + 2; continue
    }
    if i < s.count, OPS1.contains(s[i]) {
      toks.append(Tok(k: .o, v: String(s[i]))); pos = i + 1; continue
    }
    let rest = jsTrim(String(s[pos...]))
    if !rest.isEmpty { throw FinanceError("no se entiende «\(rest)»") }
    break
  }
  return toks
}

/// One formula's result. Throws on a malformed formula, an unknown function or a field `data` doesn't have.
public func evaluate(_ src: String, _ data: CardData) throws(FinanceError) -> JSValue {
  let root: JSONValue = ["year": JSONValue(data.year), "a": data.a ?? .null, "p": data.p ?? .null, "c": data.c ?? .null, "s": data.s]
  let undefinedTop: Set<String> = Set([("a", data.a), ("p", data.p), ("c", data.c)].filter { $0.1 == nil }.map(\.0))
  var p = FormulaParser(toks: try tokenize(src), root: root, undefinedTop: undefinedTop)
  let v = try p.cond()
  if p.i < p.toks.count { throw FinanceError("sobra «\(p.toks[p.i].v)»") }
  return v
}

private struct FormulaParser {
  let toks: [Tok]
  let root: JSONValue
  let undefinedTop: Set<String>
  var i = 0

  mutating func op(_ vs: String...) -> String? {
    guard i < toks.count, toks[i].k == .o, vs.contains(toks[i].v) else { return nil }
    i += 1
    return toks[i - 1].v
  }

  mutating func expect(_ v: String) throws(FinanceError) {
    if op(v) == nil { throw FinanceError("falta «\(v)»") }
  }

  /// A missing year (`p`) reads as undefined all the way down; a misspelt field of one that's there is an error.
  func field(_ o: JSValue, _ k: String, _ path: String) throws(FinanceError) -> JSValue {
    switch o {
    case .undefined, .null: return .undefined
    case .object(.object(let obj)):
      guard let v = obj[k] else { throw FinanceError("no existe \(path)") }
      return JSValue(v)
    case .object(.array(let a)) where k == "length": return .number(Double(a.count))
    default: throw FinanceError("no existe \(path)")
    }
  }

  mutating func cond() throws(FinanceError) -> JSValue {
    let c = try or()
    if op("?") == nil { return c }
    let yes = try cond()
    try expect(":")
    let no = try cond()
    return c.truthy ? yes : no
  }

  mutating func or() throws(FinanceError) -> JSValue {
    var v = try and()
    while op("||") != nil { let r = try and(); v = v.truthy ? v : r }
    return v
  }

  mutating func and() throws(FinanceError) -> JSValue {
    var v = try cmp()
    while op("&&") != nil { let r = try cmp(); v = v.truthy ? r : v }
    return v
  }

  mutating func cmp() throws(FinanceError) -> JSValue {
    let l = try add()
    guard let o = op("==", "!=", ">=", "<=", ">", "<") else { return l }
    let r = try add()
    switch o {
    case "==": return .bool(JSValue.strictEquals(l, r))
    case "!=": return .bool(!JSValue.strictEquals(l, r))
    default: return .bool(relational(l, r, o))
    }
  }

  func relational(_ l: JSValue, _ r: JSValue, _ o: String) -> Bool {
    func prim(_ v: JSValue) -> JSValue { if case .object = v { return .string(v.toString) }; return v }
    let (pl, pr) = (prim(l), prim(r))
    if case .string(let a) = pl, case .string(let b) = pr {
      let lt = a.utf16.lexicographicallyPrecedes(b.utf16), gt = b.utf16.lexicographicallyPrecedes(a.utf16)
      switch o { case ">=": return !lt; case "<=": return !gt; case ">": return gt; default: return lt }
    }
    let (a, b) = (pl.toNumber, pr.toNumber)
    switch o { case ">=": return a >= b; case "<=": return a <= b; case ">": return a > b; default: return a < b }
  }

  mutating func add() throws(FinanceError) -> JSValue {
    var v = try mul()
    while let o = op("+", "-") {
      let r = try mul()
      if o == "+" {
        func isText(_ x: JSValue) -> Bool { switch x { case .string, .object: true; default: false } }
        v = isText(v) || isText(r) ? .string(v.toString + r.toString) : .number(v.toNumber + r.toNumber)
      } else {
        v = .number(v.toNumber - r.toNumber)
      }
    }
    return v
  }

  mutating func mul() throws(FinanceError) -> JSValue {
    var v = try unary()
    while let o = op("*", "/", "%") {
      let (a, b) = (v.toNumber, try unary().toNumber)
      v = .number(o == "*" ? a * b : o == "/" ? a / b : a.truncatingRemainder(dividingBy: b))
    }
    return v
  }

  mutating func unary() throws(FinanceError) -> JSValue {
    guard let o = op("-", "!") else { return try primary() }
    let v = try unary()
    return o == "-" ? .number(-v.toNumber) : .bool(!v.truthy)
  }

  mutating func primary() throws(FinanceError) -> JSValue {
    guard i < toks.count else { throw FinanceError("la fórmula está incompleta") }
    let t = toks[i]
    i += 1
    if t.k == .n { return .number(jsNumber(string: t.v)) }
    if t.k == .s { return .string(t.v) }
    if t.v == "(" && t.k == .o {
      let v = try cond()
      try expect(")")
      return v
    }
    guard t.k == .i else { throw FinanceError("no se esperaba «\(t.v)»") }
    if op("(") != nil {
      guard let fn = FNS[t.v] else { throw FinanceError("no existe la función \(t.v)") }
      var args: [JSValue] = []
      if op(")") == nil {
        repeat { args.append(try cond()) } while op(",") != nil
        try expect(")")
      }
      return fn(args)
    }
    var path = t.v
    var v = undefinedTop.contains(t.v) ? .undefined : try field(.object(root), t.v, path)
    while op(".") != nil {
      guard i < toks.count, toks[i].k == .i else { throw FinanceError("falta un nombre tras «\(path).»") }
      let k = toks[i]
      i += 1
      path += ".\(k.v)"
      v = try field(v, k.v, path)
    }
    return v
  }
}

/// A text with its {formula} holes filled: numbers in Spanish format, nothing for an empty result.
public func fill(_ text: String, _ data: CardData) throws(FinanceError) -> String {
  var out = "", rest = Substring(text)
  while let open = rest.firstIndex(of: "{") {
    let after = rest[rest.index(after: open)...]
    guard let close = after.firstIndex(where: { $0 == "}" || $0 == "{" }) else { break }
    if after[close] == "{" {  // `{a{b}`: the hole is the inner one
      out += rest[...open].dropLast() + "{"
      rest = after
      continue
    }
    out += rest[..<open]
    let v = try evaluate(String(after[..<close]), data)
    switch v {
    case .number(let n): out += n.isFinite ? es(n, 2) : "—"
    case .undefined, .null, .bool(false): break
    default: out += v.toString
    }
    rest = after[after.index(after: close)...]
  }
  return out + rest
}

/// A card as shown: a broken formula shows as one, instead of breaking the page.
public struct ShownCard: Sendable, Hashable {
  public enum Tone: String, Sendable { case success, error }
  public var label, value, hint: String
  public var tone: Tone?
  public var error: String?
  public var json: JSONValue {
    ["label": .string(label), "value": .string(value), "hint": .string(hint), "tone": tone.map { .string($0.rawValue) },
     "error": error.map(JSONValue.string)]
  }
}

public func showCard(_ card: Card, _ data: CardData) -> ShownCard {
  do {
    let hint = try fill(card.hint, data)
    let tone = try fill(card.tone, data)
    let label = try fill(card.label, data)
    let value = try fill(card.value, data)
    return ShownCard(label: label, value: value.isEmpty ? "—" : value, hint: hint.prefix(1).uppercased() + hint.dropFirst(),
                     tone: ShownCard.Tone(rawValue: tone))
  } catch {
    let label = card.label.replacing(#/\{[^{}]*\}/#, with: "…")
    return ShownCard(label: label, value: "—", hint: "Fórmula no válida: \(error.message)", error: error.message)
  }
}

private func randomId(_ n: Int) -> String {
  let chars = Array("abcdefghijklmnopqrstuvwxyz0123456789")
  return String((0..<n).map { _ in chars.randomElement()! })
}

/// Untrusted cards (an import, the AI) → ones safe to store: bounded, with a Lucide icon.
public func cleanCards(_ v: JSONValue?) -> [Card] {
  (v?.array ?? []).prefix(12).compactMap { c in
    let id = jsStr(c["id"], 32)
    let icon = c["icon"]?.string.flatMap { $0.wholeMatch(of: #/i-lucide-[a-z0-9-]{1,40}/#) != nil ? $0 : nil }
    let card = Card(id: id.isEmpty ? randomId(8) : id, label: jsStr(c["label"], 80), icon: icon ?? "i-lucide-sparkles",
                    value: jsStr(c["value"], 400), hint: jsStr(c["hint"], 400), tone: jsStr(c["tone"], 200))
    return card.label.isEmpty || card.value.isEmpty ? nil : card
  }
}
