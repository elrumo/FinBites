import FinanceCore
import Foundation

// The person's work documents (shared/utils/workdocs.ts) for the assistant to look things up in (buscar_documentos),
// and what each concept of their payslips is (server/utils/concepts.ts). At parity with prompts.json `docs` and
// `concepts`.

public enum DocKind: String, Codable, Sendable, CaseIterable, Identifiable {
  case contrato, retribucion, convenio, otro
  public var id: String { rawValue }
  /// The web's label (Spanish: the app's catalog has them as keys) and its Lucide icon.
  public var label: String {
    switch self {
    case .contrato: "Contrato de trabajo"
    case .retribucion: "Retribución y beneficios"
    case .convenio: "Convenio colectivo"
    case .otro: "Otro documento"
    }
  }
  public var icon: String {
    switch self {
    case .contrato: "i-lucide-file-signature"
    case .retribucion: "i-lucide-hand-coins"
    case .convenio: "i-lucide-scale"
    case .otro: "i-lucide-file-text"
    }
  }
}

public struct WorkDoc: Codable, Sendable, Identifiable, Equatable {
  public var id: String
  public var kind: DocKind
  public var name: String
  /// Empty in a server's list (it keeps the text); the whole text on the device.
  public var text: String
  public var chars: Int?
  public var createdAt: String?
  public init(id: String, kind: DocKind, name: String, text: String, chars: Int? = nil, createdAt: String? = nil) {
    self.id = id; self.kind = kind; self.name = name; self.text = text; self.chars = chars; self.createdAt = createdAt
  }
}

public enum WorkDocs {
  /// About 300 pages; a longer convenio is cut here.
  public static let maxChars = 600_000

  /// A document's text tidied as the server stores it (cleanDoc), IBANs and ids taken out; nil when it has none (a scan).
  public static func clean(_ text: String) -> String? {
    var t = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    t = t.replacing(/[ \t]+\n/, with: "\n").replacing(/\n{3,}/, with: "\n\n")
    t = jsSlice(jsTrim(t), maxChars)
    return t.utf16.count < 20 ? nil : redactIds(t)
  }

  private static let STOP: Set<String> = ["que", "los", "las", "del", "por", "para", "con", "una", "uno", "unos", "unas", "como", "mas", "pero", "sus",
    "les", "este", "esta", "estos", "estas", "ese", "esa", "son", "hay", "sin", "sobre", "entre", "cuando", "cual", "cuanto", "cuantos", "cuanta",
    "cuantas", "donde", "tiene", "tengo", "mis", "mio", "esto", "eso", "the", "and", "for", "what", "how", "many", "much", "does", "have", "with"]
  private static func stem(_ w: String) -> String { w.count >= 6 ? String(w.dropLast(2)) : w }
  private static func words(_ s: String) -> [String] {
    jsFold(s).split(whereSeparator: { !(("a"..."z").contains($0) || ("0"..."9").contains($0)) }).map(String.init)
      .filter { $0.count >= 3 && !STOP.contains($0) }
  }

  /// A text in passages of about `size` characters, cut between paragraphs (or lines, for a long paragraph).
  public static func passages(_ text: String, size: Int = 1200) -> [String] {
    var out: [String] = []
    var cur = ""
    let paras = text.split(separator: /\n\s*\n/, omittingEmptySubsequences: false).map(String.init)
      .flatMap { $0.utf16.count > size ? $0.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) : [$0] }
    for para in paras {
      let p = jsTrim(para)
      if p.isEmpty { continue }
      if !cur.isEmpty, cur.utf16.count + p.utf16.count + 2 > size { out.append(cur); cur = "" }
      cur = cur.isEmpty ? jsSlice(p, size * 2) : "\(cur)\n\n\(p)"
    }
    if !cur.isEmpty { out.append(cur) }
    return out
  }

  public struct Found: Sendable, Equatable { public let doc: String, kind: DocKind, text: String }

  /// The passages that best match a query: each query word (its stem) found in a passage counts by how rare it is
  /// across all of them and how often it's there (up to 3 times), best first; up to `limit`.
  public static func search(_ docs: [WorkDoc], _ query: String, limit: Int = 5) -> [Found] {
    var terms: [String] = []
    for t in words(query).map(stem) where !terms.contains(t) { terms.append(t) }
    let all = docs.flatMap { d in passages(d.text).map { (doc: d.name, kind: d.kind, text: $0, ws: words($0).map(stem)) } }
    guard !terms.isEmpty, !all.isEmpty else { return [] }
    let df = Dictionary(uniqueKeysWithValues: terms.map { t in (t, all.filter { $0.ws.contains { $0.hasPrefix(t) } }.count) })
    let scored = all.enumerated().map { i, p in
      var score = 0.0
      for t in terms {
        let n = p.ws.filter { $0.hasPrefix(t) }.count
        if n > 0 { score += Double(min(n, 3)) * Foundation.log(1 + Double(all.count) / Double(df[t]!)) }
      }
      return (i: i, score: score, found: Found(doc: p.doc, kind: p.kind, text: p.text))
    }
    return scored.filter { $0.score > 0 }.sorted { $0.score != $1.score ? $0.score > $1.score : $0.i < $1.i }.prefix(limit).map(\.found)
  }

  /// What the assistant reads about the documents (askPrompt.ts), nothing when there are none.
  public static func prompt(_ docs: [WorkDoc]) -> String {
    guard !docs.isEmpty else { return "" }
    return """
DOCUMENTOS DEL TRABAJO (los subió la persona): \(docs.map { "\($0.name) (\($0.kind.label))" }.joined(separator: "; ")).
Antes de responder sobre su contrato, su convenio, su retribución o beneficios, sus derechos laborales (vacaciones, permisos, jornada, horas extra, pagas, despido) o qué es un concepto de su nómina, búscalo en ellos con buscar_documentos, y di de qué documento sale lo que cuentas. Si no está en ellos, dilo.
"""
  }

  /// buscar_documentos, as the model sees it (prompts.json `docsTool`).
  public static let tool = AITool(name: R["docsTool"]!["name"]!.string!, description: R["docsTool"]!["description"]!.string!, parameters: R["docsTool"]!["parameters"]!)

  /// buscar_documentos run on these documents.
  public static func run(_ docs: [WorkDoc], _ args: JSONValue) -> JSONValue {
    let found = search(docs, args["consulta"]?.string ?? "")
    guard !found.isEmpty else { return ["resultados": [], "nota": "No hay nada sobre eso en sus documentos"] }
    return ["resultados": .array(found.map { ["documento": .string($0.doc), "tipo": .string($0.kind.label), "texto": .string($0.text)] })]
  }
}

/// What each concept of the payslips is (server/utils/concepts.ts), for the user's own AI and Apple's.
public enum ConceptPrompts {
  public static let system = R["conceptsSystem"]!.string!

  public struct Concept: Sendable, Equatable, Hashable {
    public let concept: String, sign: String, tag: String
    /// `+Salario Base` or `-Retención I.R.P.F.`: how descriptions are kept.
    public var key: String { "\(sign)\(concept)" }
  }

  /// Each concept of the payslips once: earnings (+) and deductions (-), with the type of its latest line.
  public static func concepts(_ ps: [Payslip]) -> [Concept] {
    var order: [String] = []
    var byKey: [String: Concept] = [:]
    func set(_ c: Concept) { if byKey.updateValue(c, forKey: c.key) == nil { order.append(c.key) } }
    for p in stableSorted(ps, by: { a, b in a.year != b.year ? a.year < b.year : a.month < b.month }) {
      for x in p.items {
        if x.earning != 0 && !x.earning.isNaN { set(Concept(concept: x.concept, sign: "+", tag: tagOf(x).rawValue)) }
        if x.deduction != 0 && !x.deduction.isNaN { set(Concept(concept: x.concept, sign: "-", tag: tagOf(x).rawValue)) }
      }
    }
    return order.map { byKey[$0]! }
  }

  /// The user message: the concepts, numbered, with ids taken out.
  public static func request(_ list: [Concept]) -> String {
    JSONValue.array(list.enumerated().map { i, c in
      ["i": JSONValue(i), "concepto": .string(redactIds(c.concept)), "sentido": .string(c.sign == "+" ? "devengo" : "deducción"), "tipo": .string(c.tag)]
    }).stringify()
  }

  /// A model's answer → the description of each concept it named, by `Concept.key`.
  public static func read(_ answer: String, _ list: [Concept]) -> [String: String] {
    var picks = JSONObject()
    if let a = answer.firstIndex(of: "{"), let b = answer.lastIndex(of: "}"), a < b,
       case .object(let o)? = try? JSONValue.parse(String(answer[a...b])) { picks = o }
    var out: [String: String] = [:]
    for (i, c) in list.enumerated() {
      guard let s = picks[String(i)]?.string else { continue }
      let text = jsSlice(jsTrim(s), 300)
      if !text.isEmpty { out[c.key] = text }
    }
    return out
  }
}
