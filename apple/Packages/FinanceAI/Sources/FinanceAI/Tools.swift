import FinanceCore
import Foundation

/// A tool the assistant can call, as the model sees it: name, description and JSON-schema parameters.
public struct AITool: Sendable, Equatable {
  public let name: String
  public let description: String
  public let parameters: JSONValue
  public var json: JSONValue { ["name": .string(name), "description": .string(description), "parameters": parameters] }
}

/// The server's tools (prompts.json): buscar_valor, cotizacion, normativa_renta, guardar_renta, guardar_memoria.
public enum AITools {
  public static let all: [AITool] = R["tools"]!.array!.map {
    AITool(name: $0["name"]!.string!, description: $0["description"]!.string!, parameters: $0["parameters"]!)
  }
  public static func named(_ name: String) -> AITool? { all.first { $0.name == name } }
}

/// `Math.trunc(Number(v))` as a year, nil when it isn't one.
private func yearOf(_ v: JSONValue?) -> Int? {
  let t = jsTrunc(jsNumber(v))
  return t.isFinite && t != 0 && abs(t) < 1e6 ? Int(t) : nil
}

/// The renta tools (server/utils/renta.ts).
public enum RentaTools {
  /// normativa_renta: the official rules of a fiscal year (that year's, or the closest one before).
  public static func normativa(_ args: JSONValue, today: Date = Date(), calendar: Calendar = .current) -> JSONValue {
    let year = yearOf(args["ejercicio"]) ?? RentaPrompts.rentaYear(today, calendar)
    let law = lawFor(year)
    return ["ejercicio": JSONValue(year), "normativa_de": JSONValue(law.year), "comprobada": .string(law.checked),
            "ambito": "Estado y Comunidad de Madrid",
            "fuentes": .array(law.sources.map { ["id": .string($0.id), "title": .string($0.title), "publisher": .string($0.publisher),
                                                 "url": .string($0.url), "updated": .string($0.updated)] }),
            "texto": .string(law.text)]
  }

  /// guardar_renta over one conversation: each call merges into what the conversation saved before.
  public struct Saver: Sendable {
    var kept: [Int: TaxProfile]
    public init(_ profiles: [TaxProfile]) { kept = Dictionary(profiles.map { ($0.year, $0) }) { _, b in b } }
    /// One call → its answer for the model and the profile to store.
    public mutating func run(_ args: JSONValue) -> (output: JSONValue, profile: TaxProfile) {
      let year = Int(clamping: Int64(exactly: jsTrunc(jsNumber(args["ejercicio"]))) ?? 0)
      let p = mergeProfile(kept[year] ?? emptyProfile(year), facts: args["datos"], items: args["partidas"])
      kept[year] = p
      return (["guardado": p.json], p)
    }
  }
}

/// guardar_memoria (server/utils/memories.ts memoryTool).
public enum MemoryTool {
  /// One call: `apply` stores the change and returns the whole list.
  public static func run(_ args: JSONValue, apply: (MemoryChange) async throws -> [Memory]) async rethrows -> JSONValue {
    let id = jsTruthy(args["id"]) ? jsString(args["id"]) : nil
    let texto = args["texto"].flatMap { $0 == .null ? nil : jsString($0) }
    let valor = args["valor"]
    let c = MemoryChange(id: id, text: texto, key: args["clave"]?.string, value: valor.map { jsNumber($0) },
                         remove: args["borrar"] == .bool(true))
    if c.remove && c.id == nil { return ["error": "Falta el id del dato que quitar"] }
    if !c.remove && jsTrim(texto ?? "").isEmpty && c.id == nil && valor == nil { return ["error": "Falta el texto del dato"] }
    let ms = try await apply(c)
    if c.remove { return ["borrado": c.id.map(JSONValue.string)] }
    let kept = ms.first { $0.id == c.id } ?? ms.first { c.key != nil && $0.key?.rawValue == c.key } ?? ms.last
    return ["guardado": kept?.json]
  }
}
