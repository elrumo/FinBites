import Foundation

// ← shared/utils/memories.ts: what the user tells the assistant that's worth knowing everywhere. The ones with a key
// feed the app's own figures too (the ESPP discount values the shares).

/// Memories the app's figures use, by key (`MEMORY_KEYS`).
public enum MemoryKey: String, Sendable, Codable, CaseIterable, Hashable {
  case esppDiscount
  public var label: String { "Descuento del plan ESPP (%)" }
}

/// Oldest first. `key` and `value`: one the figures use, e.g. key esppDiscount, value 15.
public struct Memory: Sendable, Hashable, Codable, Identifiable {
  public var id: String
  public var text: String
  public var key: MemoryKey?
  public var value: Double?
  public var updatedAt: String
  public var json: JSONValue {
    ["id": .string(id), "text": .string(text), "key": key.map { .string($0.rawValue) }, "value": value.map(JSONValue.number),
     "updatedAt": .string(updatedAt)]
  }
}

/// What the assistant's tool or the page asks for: no `id` adds one (or replaces the one with its `key`); `remove` drops it.
public struct MemoryChange: Sendable, Hashable {
  public var id, text, key: String?
  public var value: Double?
  public var remove = false
  public init(id: String? = nil, text: String? = nil, key: String? = nil, value: Double? = nil, remove: Bool = false) {
    self.id = id; self.text = text; self.key = key; self.value = value; self.remove = remove
  }
}

public let MAX_MEMORIES = 100

private func memoryId() -> String { newId() }
// ponytail: one range for every key while there's only the ESPP discount.
private func valueOf(_ v: JSONValue?) -> Double? {
  guard let v, v != .null, v != .string("") else { return nil }
  let n = jsRound(jsNumber(v) * 100) / 100
  return n.isFinite && n >= 0 && n <= 90 ? n : nil
}

/// Untrusted list → the memories to keep: text required, one per key (the latest), at most MAX_MEMORIES.
public func cleanMemories(_ v: JSONValue?) -> [Memory] {
  var out: [Memory] = []
  for m in v?.array ?? [] {
    let text = jsStr(m["text"], 500)
    if text.isEmpty { continue }
    var key = m["key"]?.string.flatMap(MemoryKey.init(rawValue:))
    let value = key == nil ? nil : valueOf(m["value"])
    if value == nil { key = nil }
    let id = m["id"]?.string.flatMap { $0.wholeMatch(of: #/[\w-]{1,32}/#.asciiOnlyWordCharacters()) != nil ? $0 : nil } ?? memoryId()
    let updatedAt = m["updatedAt"]?.string.flatMap { parseISODate($0) != nil ? $0 : nil } ?? isoString(Date())
    if let i = out.firstIndex(where: { $0.id == id || (key != nil && $0.key == key) }) { out.remove(at: i) }
    out.append(Memory(id: id, text: text, key: key, value: key == nil ? nil : value, updatedAt: updatedAt))
  }
  return Array(out.suffix(MAX_MEMORIES))
}

/// One change applied: `remove` drops `id`; else the one with its `id` (or `key`) is replaced, or it's added at the end.
public func mergeMemory(_ ms: [Memory], _ c: MemoryChange) -> [Memory] {
  let cKey = c.key.flatMap(MemoryKey.init(rawValue:))
  let old = ms.first { $0.id == c.id } ?? (cKey.flatMap { k in ms.first { $0.key == k } })
  if c.remove { return ms.filter { $0 != old } }
  let key = cKey ?? old?.key
  let value = c.value ?? old?.value
  var text = jsSlice(jsTrim(c.text ?? ""), 500)
  if text.isEmpty { text = old?.text ?? "" }
  if text.isEmpty, let key, let value, valueOf(.number(value)) != nil { text = "\(key.label): \(jsString(value))" }
  let next: JSONValue = ["id": .string(old?.id ?? memoryId()), "text": .string(text), "key": key.map { .string($0.rawValue) },
                         "value": value.map(JSONValue.number), "updatedAt": .string(isoString(Date()))]
  let list = old.map { o in ms.map { $0 == o ? next : $0.json } } ?? (ms.map(\.json) + [next])
  return cleanMemories(.array(list))
}

/// The value of the memory with `key`, if there is one.
public func memoryValue(_ ms: [Memory], _ key: MemoryKey) -> Double? { ms.first { $0.key == key }?.value }

/// What the app asks once the payslips show it needs a figure no memory has yet (MemoryQuestions, on Resumen and after
/// an upload). It looks at every payslip, so data stored before the question existed asks it too; the answer is the
/// memory, so it applies to all of them at once (0, «no», is an answer too).
public struct MemoryQuestion: Sendable, Identifiable {
  public let key: MemoryKey
  public let title, text, none: String
  /// The memory's text for an answer.
  public let said: @Sendable (Double) -> String
  /// What that answer does to the figures, shown while it's typed.
  public let effect: @Sendable (Double) -> String
  let needed: @Sendable ([Payslip]) -> Bool
  public var id: MemoryKey { key }
}

public let QUESTIONS = [MemoryQuestion(
  key: .esppDiscount,
  title: "¿Con qué descuento compra tu plan ESPP?",
  text: "Tus nóminas descuentan dinero para comprar acciones ESPP. Muchos planes las compran más baratas que en bolsa: con un 15 %, 100 € de la nómina compran 117,65 € en acciones. Dinos el tuyo y Tus acciones contará las que de verdad tienes.",
  none: "No tiene descuento",
  said: { v in v != 0 ? "Su plan ESPP compra las acciones con un \(esNumber(v)) % de descuento" : "Su plan ESPP compra las acciones sin descuento" },
  effect: { v in "100 € de la nómina compran \(eur(100 / (1 - v / 100))) en acciones." },
  needed: { ps in ps.contains { p in p.items.contains { $0.deduction > 0 && tagOf($0) == .shares } } }
)]

/// The questions to ask now: needed by the payslips and not answered by a memory.
public func pendingQuestions(_ ps: [Payslip], _ ms: [Memory]) -> [MemoryQuestion] {
  QUESTIONS.filter { memoryValue(ms, $0.key) == nil && $0.needed(ps) }
}

/// `Date.parse` for the ISO dates the app writes.
public func parseISODate(_ s: String) -> Date? { ISO_FRACTIONAL.date(from: s) ?? ISO_WHOLE.date(from: s) }
// Made once: a formatter is slow to make, and views parse dates as they draw. ISO8601DateFormatter is thread safe.
nonisolated(unsafe) private let ISO_FRACTIONAL = isoFormatter([.withInternetDateTime, .withFractionalSeconds])
nonisolated(unsafe) private let ISO_WHOLE = isoFormatter([.withInternetDateTime])
private func isoFormatter(_ o: ISO8601DateFormatter.Options) -> ISO8601DateFormatter {
  let f = ISO8601DateFormatter()
  f.formatOptions = o
  return f
}
