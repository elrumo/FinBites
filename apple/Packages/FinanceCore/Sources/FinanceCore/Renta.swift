import Foundation

// ← shared/utils/renta.ts: the tax return beyond the payslips, one profile per fiscal year.

/// Where an item's amount goes: the TaxInput field it adds to (`RENTA_KINDS`, in order).
public enum RentaKind: String, Sendable, Codable, CaseIterable, Hashable {
  case general, savings, expenses, reduction, family, extraDed, withheld
  public var label: String {
    switch self {
    case .general: "Otros ingresos (base general)"
    case .savings: "Base del ahorro"
    case .expenses: "Gastos deducibles"
    case .reduction: "Reducciones de la base"
    case .family: "Mínimo familiar"
    case .extraDed: "Deducciones en la cuota"
    case .withheld: "Retenciones y pagos a cuenta"
    }
  }
}

public struct RentaItem: Sendable, Hashable, Codable {
  public var kind: RentaKind
  public var label: String
  public var amount: Double
  public var note: String
  public init(kind: RentaKind, label: String, amount: Double, note: String = "") {
    self.kind = kind; self.label = label; self.amount = amount; self.note = note
  }
  public var json: JSONValue {
    ["kind": .string(kind.rawValue), "label": .string(label), "amount": .number(amount), "note": .string(note)]
  }
}

public struct RentaQuestion: Sendable, Hashable, Codable {
  public enum Input: String, Sendable, Codable, Hashable { case text, number }
  public var text: String
  public var why: String
  public var options: [String]
  public var input: Input
  public var json: JSONValue {
    ["text": .string(text), "why": .string(why), "options": .array(options.map(JSONValue.string)),
     "input": .string(input.rawValue)]
  }
}

/// `next`: the wizard's question waiting for an answer (nil: nothing left to ask, or not started).
public struct TaxProfile: Sendable, Hashable, Codable {
  public var year: Int
  public var facts: [String]
  public var items: [RentaItem]
  public var next: RentaQuestion?
  public var summary: String
  public init(year: Int, facts: [String] = [], items: [RentaItem] = [], next: RentaQuestion? = nil, summary: String = "") {
    self.year = year; self.facts = facts; self.items = items; self.next = next; self.summary = summary
  }
  public var json: JSONValue {
    ["year": JSONValue(year), "facts": .array(facts.map(JSONValue.string)), "items": .array(items.map(\.json)),
     "next": next?.json ?? .null, "summary": .string(summary)]
  }
}

public func emptyProfile(_ year: Int) -> TaxProfile { TaxProfile(year: year) }

private func list(_ v: JSONValue?) -> [JSONValue] { v?.array ?? [] }

/// Untrusted items (the model, an import) → the ones the estimate can use.
public func cleanRentaItems(_ v: JSONValue?) -> [RentaItem] {
  list(v).prefix(40).compactMap { x in
    guard let kind = x["kind"]?.string.flatMap(RentaKind.init(rawValue:)) else { return nil }
    let label = jsStr(x["label"], 80)
    let amount = jsRound(jsNumber(x["amount"]) * 100) / 100
    let ok = !label.isEmpty && amount.isFinite && (amount > 0 || (amount < 0 && (kind == .general || kind == .savings)))
    return ok ? RentaItem(kind: kind, label: label, amount: amount, note: jsStr(x["note"], 500)) : nil
  }
}

public func cleanRentaQuestion(_ q: JSONValue?) -> RentaQuestion? {
  let text = jsStr(q?["text"], 300)
  guard !text.isEmpty else { return nil }
  return RentaQuestion(text: text, why: jsStr(q?["why"], 300),
                       options: Array(list(q?["options"]).map { jsStr($0, 60) }.filter { !$0.isEmpty }.prefix(6)),
                       input: q?["input"] == .string("number") ? .number : .text)
}

/// Untrusted profile → one safe to store. Throws on a bad year.
public func cleanProfile(_ p: JSONValue?) throws(FinanceError) -> TaxProfile {
  let year = jsTrunc(jsNumber(p?["year"]))
  guard year >= 2000 && year <= 2100 else { throw FinanceError("Ejercicio no válido") }
  var seen = Set<String>(), facts: [String] = []
  for f in list(p?["facts"]).map({ jsStr($0, 600) }) where !f.isEmpty && seen.insert(f).inserted { facts.append(f) }
  return TaxProfile(year: Int(year), facts: Array(facts.suffix(80)), items: cleanRentaItems(p?["items"]),
                    next: cleanRentaQuestion(p?["next"]), summary: jsStr(p?["summary"], 1500))
}

/// A list of untrusted profiles → the valid ones.
public func cleanProfiles(_ v: JSONValue?) -> [TaxProfile] {
  list(v).prefix(50).compactMap { try? cleanProfile($0) }
}

/// New facts appended, and items put in by label: one with a label already there replaces it, amount 0 removes it.
public func mergeProfile(_ p: TaxProfile, facts: JSONValue?, items: JSONValue?) -> TaxProfile {
  func key(_ x: JSONValue?) -> String { jsStr(x?["label"], 80).lowercased() }
  let changed = Set(list(items).map(key))
  let kept = p.items.filter { !changed.contains(key($0.json)) }.map(\.json)
  let merged: JSONValue = ["year": JSONValue(p.year), "facts": .array(p.facts.map(JSONValue.string) + list(facts)),
                           "items": .array(kept + cleanRentaItems(items).map(\.json)), "next": p.next?.json ?? .null,
                           "summary": .string(p.summary)]
  return (try? cleanProfile(merged)) ?? p
}

/// The payslips' tax input with the profile's items added.
public func withProfile(_ i: TaxInput, _ p: TaxProfile?) -> TaxInput {
  var out = i
  for x in p?.items ?? [] {
    switch x.kind {
    case .general: out.general += x.amount
    case .savings: out.savings += x.amount
    case .expenses: out.expenses += x.amount
    case .reduction: out.reduction += x.amount
    case .family: out.family += x.amount
    case .extraDed: out.extraDed += x.amount
    case .withheld: out.withheld += x.amount
    }
  }
  return out
}
