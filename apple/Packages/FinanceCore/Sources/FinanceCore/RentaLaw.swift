import Foundation

// ← shared/utils/rentaLaw.ts. The laws come from Resources/laws.json (generated), so a new fiscal year needs no Swift.

public struct LawSource: Sendable, Hashable, Codable { public var id, title, publisher, url, updated: String }
public struct LawRule: Sendable, Hashable, Codable { public var topic, text, source, ref: String }

public struct RentaLaw: Sendable, Hashable, Codable {
  public struct Minimum: Sendable, Hashable, Codable { public var state, madrid: Double }
  public struct Cite: Sendable, Hashable, Codable { public var state, madrid, savings, minimum: String }
  /// The fiscal year these figures are for.
  public var year: Int
  public var checked: String
  public var sources: [LawSource]
  public var state: Scale
  public var madrid: Scale
  public var savings: Scale
  public var minimum: Minimum
  public var cite: Cite
  public var rules: [LawRule]
  /// `lawText(law)`: the rules as text for a model's prompt.
  public var text: String
}

/// Every fiscal year's law, oldest first (`LAWS`).
public let LAWS: [RentaLaw] = {
  let d = JSONDecoder()
  d.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "Infinity", negativeInfinity: "-Infinity",
                                                            nan: "NaN")
  let url = Bundle.module.url(forResource: "laws", withExtension: "json")!
  return try! d.decode([RentaLaw].self, from: Data(contentsOf: url))
}()

/// The rules for a fiscal year: its own entry, else the closest one before it, else the first.
public func lawFor(_ year: Double) -> RentaLaw { LAWS.last { Double($0.year) <= year } ?? LAWS[0] }
public func lawFor(_ year: Int) -> RentaLaw { lawFor(Double(year)) }
