import FinanceCore
import Foundation

// The Asistente on the app's own engines (AI.md, "The Asistente"): server/utils/ask.ts askStream and litellm.ts
// llmStream's tool loop. `CustomEndpoint` gets the full prompt and the web's tools; `AppleOnDevice` the compact
// prompt and its retrieval tools (AskOnDevice.swift). The tools' code is here, for both.

/// One answer as it arrives: the server's ask events (SERVER_API.md).
public enum AskEvent: Sendable, Equatable {
  case reasoning(String)
  /// Sent when a tool starts (`result` nil), then with its result (long arrays shortened, as `brief` does).
  case tool(id: String, name: String, args: JSONValue, result: JSONValue?)
  case token(String)
  /// guardar_renta (or the device's renta) saved this profile.
  case renta(TaxProfile)
  /// guardar_memoria changed the memories: the whole list.
  case memories([Memory])
  case done(model: String)
}

/// What the assistant knows. `messages`: the conversation, the question last.
public struct AskInput: Sendable {
  public var who: String
  public var messages: [AIMessage]
  public var payslips: [Payslip]
  public var profiles: [TaxProfile]
  public var memories: [Memory]
  /// The company's quote, when there's a ticker.
  public var company: Quote?
  /// nil, "dashboard" or "widget" (Tableros).
  public var mode: String?
  public var today: Date
  /// The person's work documents with their text, for buscar_documentos.
  public var docs: [WorkDoc]
  /// Their movements (not those of hidden accounts), for movimientos; with each account's name and each payee's (by
  /// payeeKey: who the profile says it is, «Carrefour» for «CARREF AUGUSTA»).
  public var movements: [Txn]
  public var accountNames: [String: String]
  public var payeeNames: [String: String]
  public init(who: String, messages: [AIMessage], payslips: [Payslip], profiles: [TaxProfile], memories: [Memory] = [],
              company: Quote? = nil, mode: String? = nil, today: Date = Date(), docs: [WorkDoc] = [],
              movements: [Txn] = [], accountNames: [String: String] = [:], payeeNames: [String: String] = [:]) {
    self.who = who; self.messages = messages; self.payslips = payslips; self.profiles = profiles; self.memories = memories
    self.company = company; self.mode = mode; self.today = today; self.docs = docs
    self.movements = movements; self.accountNames = accountNames; self.payeeNames = payeeNames
  }
}

/// movimientos, for every engine on the device (the server's assistant has its account tools: mcp.ts accountTools).
public enum MovementsTool {
  static let name = "movimientos"
  static let description = "Sus movimientos bancarios: lo gastado e ingresado en euros (sin el dinero entre sus cuentas), por año, comercio y categoría, y los últimos. Filtra por comercio, persona o concepto (también por el nombre del comercio: «Carrefour» aunque el banco lo escriba cortado), categoría, fechas y sentido."
  /// What the assistant is told when it has them.
  static let rule = "MOVIMIENTOS: tienes sus cuentas y todos sus movimientos bancarios con la herramienta movimientos. Úsala siempre que pregunte por gastos, compras, comercios, ingresos o categorías, de cualquier fecha: tienes acceso a ellos, nunca digas que no."
  /// And when últimos carries ids (the models with room, not the device's): link to them, as the server's assistant
  /// does (ask.ts ACCOUNTS_RULE); the app opens the movement (TabStack).
  static let linkedRule = rule + " Enlaza cada movimiento que muestres con su id de últimos: [Mercadona](/movimiento/ID), en una tabla en el texto (comercio o concepto) y nunca en la cifra; sin id, sin enlace."
  /// For the engines that take JSON-schema tools (CustomEndpoint).
  public static let tool = AITool(name: name, description: description, parameters: [
    "type": "object",
    "properties": [
      "texto": ["type": "string", "description": "Comercio, persona o concepto, p. ej. Carrefour"],
      "categoria": ["type": "string", "description": .string("Id de categoría: \(TXN_CATEGORIES.map(\.id).joined(separator: " "))")],
      "desde": ["type": "string", "description": "YYYY-MM-DD"],
      "hasta": ["type": "string", "description": "YYYY-MM-DD"],
      "sentido": ["type": "string", "enum": ["gasto", "ingreso"]],
    ],
  ])
}

/// What the tools need from the app: Yahoo (FinanceServer's MarketClient) and the stores.
public struct AskTools: Sendable {
  /// MarketClient.quote: symbol, interval ("1d", "1wk" or "1mo"), from and to (YYYY-MM-DD).
  public var quote: @Sendable (String, String, String?, String?) async throws -> Quote
  /// MarketClient.searchSymbols, as `[{symbol, name, exchange, type}]`.
  public var search: @Sendable (String) async throws -> JSONValue
  /// Stores a profile guardar_renta changed.
  public var saveProfile: @Sendable (TaxProfile) async throws -> Void
  /// Stores a memory change; returns every memory.
  public var changeMemory: @Sendable (MemoryChange) async throws -> [Memory]
  public init(quote: @escaping @Sendable (String, String, String?, String?) async throws -> Quote,
              search: @escaping @Sendable (String) async throws -> JSONValue,
              saveProfile: @escaping @Sendable (TaxProfile) async throws -> Void,
              changeMemory: @escaping @Sendable (MemoryChange) async throws -> [Memory]) {
    self.quote = quote; self.search = search; self.saveProfile = saveProfile; self.changeMemory = changeMemory
  }
}

/// The answer to the conversation's last question, streamed. `CustomEndpoint` and `AppleOnDevice` run the tools here;
/// any other engine (`ServerAI`, whose server runs them) gets the full prompt as it is.
public func ask(_ input: AskInput, on engine: any AIEngine, tools: AskTools) -> AsyncThrowingStream<AskEvent, Error> {
  AsyncThrowingStream { c in
    let task = Task {
      do {
        var input = input
        input.messages = input.messages.suffix(20).filter { $0.role == "user" || $0.role == "assistant" }
        guard input.messages.last?.role == "user" else { throw AIError.failed(String(localized: "Escribe una pregunta")) }
        let emit: @Sendable (AskEvent) -> Void = { c.yield($0) }
        switch engine {
        case let e as CustomEndpoint:
          try await e.ask(input, ToolRunner(input, tools, points: 300, emit: emit), emit: emit)
        #if canImport(FoundationModels)
        case let e as AppleOnDevice:
          try await e.ask(input, ToolRunner(input, tools, points: 30, emit: emit), emit: emit)
        case let e as ApplePrivateCloud:
          // Only offered on OS 27 (its availability).
          guard #available(iOS 27, macOS 27, *) else { throw AIError.unavailable(String(localized: "Private Cloud Compute no está disponible")) }
          try await e.ask(input, ToolRunner(input, tools, points: 300, emit: emit), emit: emit)
        #endif
        default:
          // An engine without tools: from the work documents, the passages that match the question, since it can't
          // search them.
          let system = AskPrompts.system(who: input.who, payslips: input.payslips, company: input.company, profiles: input.profiles,
                                         memories: input.memories, mode: input.mode, today: input.today)
          let found = WorkDocs.search(input.docs, input.messages.last?.content ?? "")
          let passages = found.isEmpty ? "" : "\n\nFRAGMENTOS DE SUS DOCUMENTOS DEL TRABAJO (los que más tienen que ver con su pregunta):\n"
            + found.map { "[\($0.doc)]\n\($0.text)" }.joined(separator: "\n\n")
          for try await e in engine.stream(AIRequest(system: system.joined(separator: "\n\n") + passages + AppLanguage.rule, messages: input.messages, maxTokens: 8192)) {
            switch e {
            case .token(let t): emit(.token(t))
            case .reasoning(let t): emit(.reasoning(t))
            case .done(let m): emit(.done(model: m))
            }
          }
        }
        c.finish()
      } catch { c.finish(throwing: error) }
    }
    c.onTermination = { _ in task.cancel() }
  }
}

// MARK: The tools

/// The tools' code for one answer: what they read, what they change (renta profiles, memories) and the events they
/// send. One round's calls run concurrently.
actor ToolRunner {
  let input: AskInput
  let tools: AskTools
  /// Closes cotizacion returns: 300 to remote models, 30 to the device's.
  let points: Int
  let emit: @Sendable (AskEvent) -> Void
  var saver: RentaTools.Saver
  /// The rows movimientos lists: fewer for the device's model.
  var rows: Int { points > 30 ? 25 : 8 }
  /// Whether its rows carry each movement's id, to link to (MovementsTool.linkedRule): not for the device's model.
  var ids: Bool { points > 30 }

  init(_ input: AskInput, _ tools: AskTools, points: Int, emit: @escaping @Sendable (AskEvent) -> Void) {
    self.input = input; self.tools = tools; self.points = points; self.emit = emit
    saver = RentaTools.Saver(input.profiles)
  }

  /// One call, told before and after (with its result, brief); a failure is the model's `{ error }`.
  func call(_ id: String, _ name: String, _ args: JSONValue) async -> JSONValue {
    emit(.tool(id: id, name: name, args: args, result: nil))
    let out: JSONValue
    do { out = try await run(name, args) } catch { out = ["error": .string(error.localizedDescription)] }
    emit(.tool(id: id, name: name, args: args, result: brief(out)))
    return out
  }

  func run(_ name: String, _ a: JSONValue) async throws -> JSONValue {
    switch name {
    // The web's (prompts.json › tools; server/utils/market.ts, renta.ts, memories.ts).
    case "buscar_valor":
      let texto = str(a["texto"])
      return ["fuente": "Yahoo Finance", "url": .string("https://finance.yahoo.com/lookup?s=\(uriComponent(texto))"),
              "resultados": try await tools.search(texto)]
    case "cotizacion":
      return try await cotizacion(str(a["simbolo"]), from: str(a["desde"]), to: str(a["hasta"]), interval: str(a["intervalo"]))
    case "normativa_renta":
      return RentaTools.normativa(a, today: input.today)
    case "guardar_renta":
      let (output, p) = saver.run(a)
      try await tools.saveProfile(p)
      emit(.renta(p))
      return output
    case "guardar_memoria":
      let tools = tools, emit = emit
      return try await MemoryTool.run(a) { c in
        let ms = try await tools.changeMemory(c)
        emit(.memories(ms))
        return ms
      }
    // The device's (AI.md, "On AppleOnDevice").
    case "buscar_documentos": return WorkDocs.run(input.docs, a)
    case "resumen_anual": return resumen(a)
    case "nominas": return nominas(a)
    case "conceptos": return conceptos(a)
    case "renta": return try await renta(a)
    case MovementsTool.name: return movimientos(a)
    default: return ["error": .string("No existe la herramienta \(name)")]
    }
  }

  /// marketTools' cotizacion: from a week ago by default, daily up to 3 months, weekly up to 2 years, then monthly.
  func cotizacion(_ symbol: String, from: String, to: String, interval: String) async throws -> JSONValue {
    let from = from.isEmpty ? day(input.today.addingTimeInterval(-7 * 86_400)) : from
    let end = try to.isEmpty ? input.today.timeIntervalSince1970 : seconds(to)
    let days = try (end - seconds(from)) / 86_400
    let interval = ["1d", "1wk", "1mo"].contains(interval) ? interval : days <= 92 ? "1d" : days <= 730 ? "1wk" : "1mo"
    let q = try await tools.quote(symbol, interval, from, to.isEmpty ? nil : to)
    let points = q.points.suffix(self.points)
    let r4 = { (v: Double) in JSONValue(jsRound(v * 10_000) / 10_000) }
    var o = JSONObject([("fuente", "Yahoo Finance"), ("url", .string("https://finance.yahoo.com/quote/\(uriComponent(q.symbol))"))])
    for (k, v) in q.json.object ?? JSONObject() { o[k] = v }
    o["price"] = r4(q.price); o["eur"] = r4(q.eur); o["rate"] = r4(q.rate)
    o["points"] = .array(points.map { [.string($0.date), r4($0.close), r4($0.eur)] })
    o["interval"] = .string(interval)
    o["desde"] = points.first.map { .string($0.date) }
    o["hasta"] = points.last.map { .string($0.date) }
    o["points_format"] = "[fecha, cierre en su moneda, cierre en euros]"
    return .object(o)
  }

  /// A year's figures, as the full prompt's yearly summaries have them.
  func resumen(_ a: JSONValue) -> JSONValue {
    let years = AskPrompts.summaries(input.payslips, profiles: input.profiles).array ?? []
    let y = int(a["año"])
    guard let s = years.first(where: { $0["year"]?.number == Double(y) }) else { return missing(y) }
    return rounded(s)
  }

  /// A year's payslips, one row each (the month by name: the device's model misreads a number); with `mes`, that
  /// month's whole, concepts included.
  func nominas(_ a: JSONValue) -> JSONValue {
    let y = int(a["año"]), m = int(a["mes"])
    let list = stableSorted(input.payslips.filter { $0.year == y }, by: byPeriod)
    guard !list.isEmpty else { return missing(y) }
    if (1...12).contains(m) {
      let month = list.filter { $0.month == m }
      guard !month.isEmpty else { return ["error": .string("No hay nómina de \(periodLabel(year: y, month: m))"), "meses": .array(list.map { JSONValue($0.month) })] }
      return ["año": JSONValue(y), "mes": JSONValue(m), "nominas": .array(month.map { p in
        rounded(["kind": p.kind.map(JSONValue.string), "items": .array(p.items.map { [.string($0.concept), .number($0.earning), .number($0.deduction), .string(tagOf($0).rawValue)] }),
                 "gross": .number(p.gross), "ded": .number(p.ded), "net": .number(p.net), "rate": .number(p.rate), "ssbase": .number(p.ssbase),
                 "ssacc": .number(p.ssacc), "taxbaseacc": .number(p.taxbaseacc), "taxacc": .number(p.taxacc), "pensionMonthly": .number(p.pensionMonthly)])
      }), "items_format": "[concepto, devengo, deducción, tipo]"]
    }
    return ["año": JSONValue(y), "formato": "[mes, tipo, bruto, deducciones, líquido, IRPF retenido, % IRPF]", "nominas": rounded(.array(list.map { p in
      [.string(MONTHS[p.month - 1]), p.kind.map(JSONValue.string) ?? .null, .number(p.gross), .number(p.ded), .number(p.net),
       .number(sum(p.items.filter { tagOf($0) == .tax }) { $0.deduction }), .number(p.rate)]
    })), "nota": "Con mes, esa nómina con todos sus conceptos"]
  }

  /// Desglose's "Todos los conceptos" of a year, those whose name or kind has `texto`.
  func conceptos(_ a: JSONValue) -> JSONValue {
    let y = int(a["año"])
    let list = input.payslips.filter { $0.year == y }
    guard !list.isEmpty else { return missing(y) }
    var order: [String] = [], rows: [String: (cat: String, earning: Double, deduction: Double, months: Int)] = [:]
    for x in list.flatMap(\.items) {
      if rows[x.concept] == nil { order.append(x.concept) }
      var r = rows[x.concept] ?? (x.deduction != 0 ? category(x).label : "Devengo", 0, 0, 0)
      r.earning += x.earning; r.deduction += x.deduction; r.months += 1
      rows[x.concept] = r
    }
    // Any word of `texto` in the name or kind, dots left out ("irpf" finds "Retención I.R.P.F.").
    let words = jsFold(str(a["texto"])).split { !$0.isLetter }.filter { $0.count >= 3 }
    let has = { (c: String) in words.isEmpty || words.contains { jsFold("\(c) \(rows[c]!.cat)").replacing(".", with: "").contains($0) } }
    let shown = stableSorted(order.filter(has)) { x, y in
      let r = rows[x]!, s = rows[y]!
      return r.deduction != s.deduction ? r.deduction > s.deduction : r.earning > s.earning
    }
    return ["año": JSONValue(y), "formato": "[concepto, tipo, devengado, deducido, meses]", "conceptos": rounded(.array(shown.prefix(30).map { c in
      let r = rows[c]!
      return [.string(c), .string(r.cat), .number(r.earning), .number(r.deduction), JSONValue(r.months)]
    }))]
  }

  /// normativa_renta and guardar_renta (facts only) in one, smaller: the profile, and the rules of one topic (or the
  /// topics).
  func renta(_ a: JSONValue) async throws -> JSONValue {
    let y = int(a["año"])
    guard y > 1900 else { return ["error": "Falta el ejercicio (año)"] }
    var profile = saver.kept[y] ?? emptyProfile(y)
    if !(a["datos"]?.array ?? []).isEmpty {
      profile = saver.run(["ejercicio": JSONValue(y), "datos": a["datos"]]).profile
      try await tools.saveProfile(profile)
      emit(.renta(profile))
    }
    let law = lawFor(y)
    let words = jsFold(str(a["tema"])).split { !$0.isLetter }.filter { $0.count >= 4 }
    let rules = words.isEmpty ? [] : law.rules.filter { r in words.contains { jsFold("\(r.topic) \(r.text)").contains($0) } }.prefix(6)
    var o = JSONObject([("ejercicio", JSONValue(y)), ("normativa_de", JSONValue(law.year)), ("comprobada", .string(law.checked)),
                        ("guardado", ["datos": .array(profile.facts.map(JSONValue.string)), "partidas": .array(profile.items.map(\.json))])])
    if rules.isEmpty {
      o["temas"] = .array(law.rules.map { .string($0.topic) })
    } else {
      o["normativa"] = .array(rules.map { .string("\($0.topic): \($0.text) [\($0.source), \($0.ref)]") })
      o["fuentes"] = .array(law.sources.filter { s in rules.contains { $0.source == s.id } }.map { ["id": .string($0.id), "title": .string($0.title), "url": .string($0.url)] })
    }
    return .object(o)
  }

  /// The movements that match, added up in euros: what was spent and earned (money moving between their own accounts
  /// apart, as bucketOf says), by year, payee and category, and the newest. A payee is found by its profile's name too.
  func movimientos(_ a: JSONValue) -> JSONValue {
    let text = jsFold(jsTrim(str(a["texto"]))), wanted = jsFold(jsTrim(str(a["categoria"])))
    let cat = TXN_CATEGORIES.first { $0.id == wanted || jsFold($0.label) == wanted }?.id ?? wanted
    let from = str(a["desde"]), to = str(a["hasta"]), dir = str(a["sentido"])
    let names = input.payeeNames
    let label = { (c: String?) in c.flatMap { c in TXN_CATEGORIES.first { $0.id == c }?.label ?? c } ?? "Sin categoría" }
    let list = input.movements.filter { t in
      (from.isEmpty || t.bookingDate >= from) && (to.isEmpty || t.bookingDate <= String(to.prefix(10)))
        && (dir != "gasto" || t.amount < 0) && (dir != "ingreso" || t.amount > 0)
        && (cat.isEmpty || t.category == cat || t.subcategories?.contains(cat) == true)
        && (text.isEmpty || jsFold("\(t.description)\n\(t.counterparty)\n\(t.note)\n\(names[payeeKey(t)] ?? "")").contains(text))
    }.sorted { $0.bookingDate > $1.bookingDate }
    guard !list.isEmpty else { return ["movimientos": 0, "nota": "Ningún movimiento con eso"] }
    // In euros: its own, the euros the bank says it cost, else what the server worked out (nil: no rate, left out).
    let eur = { (t: Txn) in inEuros(t, [:]) ?? t.eur }
    let money = { (cents: Int) in JSONValue.number(Double(cents) / 100) }
    var missing: [String] = []
    func add(_ ts: [Txn]) -> (out: Int, in: Int) {
      ts.reduce(into: (out: 0, in: 0)) { r, t in
        guard let e = eur(t) else { if !missing.contains(t.currency) { missing.append(t.currency) }; return }
        if e < 0 { r.out -= e } else { r.in += e }
      }
    }
    let moving = list.filter { bucketOf($0, $0.category) == .transfer }
    let counted = list.filter { bucketOf($0, $0.category) != .transfer }
    let payee = { (t: Txn) in names[payeeKey(t)] ?? payeeOf(t) }
    /// The groups with most money first: [name, spent, earned, movements].
    func by(_ key: (Txn) -> String, top: Int) -> JSONValue {
      let groups = Dictionary(grouping: counted, by: key).map { k, ts in (k, add(ts), ts.count) }
        .sorted { ($0.1.out + $0.1.in, $1.0) > ($1.1.out + $1.1.in, $0.0) }
      return .array(groups.prefix(top).map { [.string($0.0), money($0.1.out), money($0.1.in), JSONValue($0.2)] })
    }
    let total = add(counted), between = add(moving)
    var o = JSONObject([
      ("movimientos", JSONValue(list.count)), ("desde", .string(list.last!.bookingDate)), ("hasta", .string(list[0].bookingDate)),
      ("gastado", money(total.out)), ("ingresado", money(total.in)),
      ("formato_grupos", "[nombre, gastado, ingresado, movimientos]"),
      ("por_año", by({ String($0.bookingDate.prefix(4)) }, top: 50)),
      ("por_comercio", by(payee, top: min(rows, 10))),
      ("por_categoría", by({ label($0.category) }, top: min(rows, 10))),
      ("formato_últimos", .string(ids ? "[id, fecha, comercio, euros, categoría, cuenta]" : "[fecha, comercio, euros, categoría, cuenta]")),
      ("últimos", .array(list.prefix(rows).map { t -> JSONValue in
        let row: [JSONValue] = [.string(t.bookingDate), .string(payee(t)), eur(t).map(money) ?? .null, .string(label(t.category)), .string(input.accountNames[t.account] ?? "")]
        return .array(ids ? [.string(t.id)] + row : row)
      })),
    ])
    if !moving.isEmpty { o["entre_sus_cuentas"] = ["movimientos": JSONValue(moving.count), "salido": money(between.out), "entrado": money(between.in)] }
    if !missing.isEmpty { o["sin_cambio_a_euros"] = .array(missing.map(JSONValue.string)) }
    return .object(o)
  }

  func missing(_ y: Int) -> JSONValue {
    ["error": .string("No hay nóminas de \(y)"), "años": .array(byYear(input.payslips).map { JSONValue($0.year) })]
  }
}

/// `Math.trunc(Number(v))`, 0 when it isn't a number.
func int(_ v: JSONValue?) -> Int {
  let t = jsTrunc(jsNumber(v))
  return t.isFinite && abs(t) < 1e9 ? Int(t) : 0
}

/// `String(v || '')`.
func str(_ v: JSONValue?) -> String { jsTruthy(v) ? jsString(v) : "" }

/// `encodeURIComponent`.
func uriComponent(_ s: String) -> String {
  s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")) ?? s
}

/// market.ts `seconds`: a YYYY-MM-DD day as Unix seconds.
func seconds(_ day: String) throws -> Double {
  guard day.wholeMatch(of: #/\d{4}-\d{2}-\d{2}/#) != nil, let d = parseISODate(day + "T00:00:00Z") else {
    throw FinanceError("Fecha no válida: \(day) (YYYY-MM-DD)")
  }
  return d.timeIntervalSince1970
}

/// What the chat shows of a result: arrays over 20 as "N elementos" (ask.ts `brief`).
func brief(_ v: JSONValue) -> JSONValue {
  switch v {
  case .array(let a): a.count > 20 ? .string("\(a.count) elementos") : .array(a.map(brief))
  case .object(let o): .object(JSONObject(o.map { ($0.key, brief($0.value)) }))
  default: v
  }
}

/// Numbers to 2 decimals: shorter for the device's model.
func rounded(_ v: JSONValue) -> JSONValue {
  switch v {
  case .number(let n): .number(jsRound(n * 100) / 100)
  case .array(let a): .array(a.map(rounded))
  case .object(let o): .object(JSONObject(o.map { ($0.key, rounded($0.value)) }))
  default: v
  }
}

// MARK: The tool loop on the user's own AI

extension CustomEndpoint {
  /// llmStream with tools: up to 6 rounds, each streams its text and collects the tool calls, which run concurrently,
  /// and whose results go back in the provider's shape (AI.md, "Wire formats").
  func ask(_ input: AskInput, _ runner: ToolRunner, emit: @Sendable (AskEvent) -> Void) async throws {
    let model = config.model
    guard !model.isEmpty else { throw AIError.failed(String(localized: "Elige un modelo en Ajustes")) }
    let anthropic = config.provider == .anthropic
    let system = AskPrompts.system(who: input.who, payslips: input.payslips, company: input.company, profiles: input.profiles,
                                   memories: input.memories, docs: input.docs, mode: input.mode, today: input.today)
      + [AppLanguage.rule.trimmingCharacters(in: .newlines), input.movements.isEmpty ? "" : MovementsTool.linkedRule].filter { !$0.isEmpty }
    let turns: [JSONValue] = input.messages.map { ["role": .string($0.role), "content": .string($0.content)] }
    var tools = AITools.all + (input.docs.isEmpty ? [] : [WorkDocs.tool]) + (input.movements.isEmpty ? [] : [MovementsTool.tool])
    var after: [JSONValue] = []
    // Prompt caching (litellm.ts): the first system part is the one to cache.
    let ephemeral: JSONValue = ["type": "ephemeral"]
    func body() -> JSONValue {
      if anthropic {
        let defs: [JSONValue] = tools.map { ["name": .string($0.name), "description": .string($0.description), "input_schema": $0.parameters] }
        let blocks: [JSONValue] = system.enumerated().map { i, t in ["type": "text", "text": .string(t), "cache_control": i == 0 ? ephemeral : JSONValue?.none] }
        return ["model": .string(model), "system": .array(blocks), "messages": .array(cacheTail(turns + after, ephemeral)), "stream": true,
                "max_tokens": 8192, "tools": defs.isEmpty ? nil : .array(defs)]
      }
      let defs: [JSONValue] = tools.map { ["type": "function", "function": $0.json] }
      let all: [JSONValue] = [["role": "system", "content": .string(system.joined(separator: "\n\n"))]] + turns + after
      // Only OpenAI's own API takes prompt_cache_key; other compatible servers may refuse fields they don't know.
      let key = URL(string: config.base)?.host == "api.openai.com" ? "fb-" + sha256Hex(Data(system[0].utf8)).prefix(32) : nil
      return ["model": .string(model), "messages": .array(all), "stream": true, "tools": defs.isEmpty ? nil : .array(defs),
              "prompt_cache_key": key.map(JSONValue.string)]
    }
    let path = anthropic ? "/messages" : "/chat/completions"
    for round in 0... {
      let lines: AsyncLineSequence<URLSession.AsyncBytes>
      do {
        lines = try await stream(path, body())
      } catch let e where round == 0 && !tools.isEmpty && !(e is CancellationError) {
        // An endpoint or model without tool support refuses them: ask again without.
        tools = []
        lines = try await stream(path, body())
      }
      var calls: [Int: (id: String, name: String, args: String)] = [:]
      var text = ""
      for try await raw in lines {
        let line = raw.trimmingCharacters(in: .whitespaces)
        guard line.hasPrefix("data:") else { continue }
        let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if data == "[DONE]" { break }
        guard let e = try? JSONValue.parse(data) else { continue }  // a partial or keepalive line
        if let f = e["error"], jsTruthy(f) {
          let why = f["message"]?.string ?? f["code"]?.string ?? f.string ?? ""
          throw AIError.failed(why.isEmpty ? String(localized: "Tu IA no respondió") : String(localized: "Tu IA respondió: \(String(why.prefix(200)))"))
        }
        // OpenAI chunks, or Anthropic's content_block_delta events.
        let d = e["choices"]?[0]?["delta"]
        if let t = d?["content"]?.string ?? (e["delta"]?["type"] == "text_delta" ? e["delta"]?["text"]?.string : nil), !t.isEmpty {
          text += t
          emit(.token(t))
        }
        if let t = d?["reasoning_content"]?.string ?? d?["reasoning"]?.string
          ?? (e["delta"]?["type"] == "thinking_delta" ? e["delta"]?["thinking"]?.string : nil), !t.isEmpty {
          emit(.reasoning(t))
        }
        // Tool calls: OpenAI's come in pieces by index, Anthropic's as tool_use blocks.
        for c in d?["tool_calls"]?.array ?? [] {
          let i = Int(c["index"]?.number ?? 0)
          var call = calls[i] ?? ("", "", "")
          if call.id.isEmpty { call.id = c["id"]?.string ?? "" }
          if call.name.isEmpty { call.name = c["function"]?["name"]?.string ?? "" }
          call.args += c["function"]?["arguments"]?.string ?? ""
          calls[i] = call
        }
        if e["type"] == "content_block_start", e["content_block"]?["type"] == "tool_use", let i = e["index"]?.number {
          calls[Int(i)] = (e["content_block"]?["id"]?.string ?? "", e["content_block"]?["name"]?.string ?? "", "")
        }
        if e["delta"]?["type"] == "input_json_delta", let i = e["index"]?.number.map({ Int($0) }), calls[i] != nil {
          calls[i]!.args += e["delta"]?["partial_json"]?.string ?? ""
        }
      }

      let todo = calls.sorted { $0.key < $1.key }.enumerated().map { i, c in
        let args = c.value.args.isEmpty ? "{}" : c.value.args
        // The model wrote broken JSON: run with no arguments.
        return (id: c.value.id.isEmpty ? "call_\(round)_\(i)" : c.value.id, name: c.value.name, args: args,
                input: (try? JSONValue.parse(args)) ?? [:])
      }
      if todo.isEmpty { break }
      if round + 1 >= 6 {
        emit(.token("\n\n_(Demasiadas consultas seguidas; prueba con una pregunta más concreta.)_"))
        break
      }
      let results = await withTaskGroup(of: (Int, JSONValue).self) { g in
        for (i, c) in todo.enumerated() { g.addTask { (i, await runner.call(c.id, c.name, c.input)) } }
        var out = [JSONValue](repeating: .null, count: todo.count)
        for await (i, r) in g { out[i] = r }
        return out.map { $0.stringify() }
      }
      if anthropic {
        after.append(["role": "assistant", "content": .array((text.isEmpty ? [] : [["type": "text", "text": .string(text)]])
          + todo.map { ["type": "tool_use", "id": .string($0.id), "name": .string($0.name), "input": $0.input] })])
        after.append(["role": "user", "content": .array(zip(todo, results).map { ["type": "tool_result", "tool_use_id": .string($0.id), "content": .string($1)] })])
      } else {
        after.append(["role": "assistant", "content": text.isEmpty ? .null : .string(text),
                      "tool_calls": .array(todo.map { ["id": .string($0.id), "type": "function", "function": ["name": .string($0.name), "arguments": .string($0.args)]] })])
        after += zip(todo, results).map { ["role": "tool", "tool_call_id": .string($0.id), "content": .string($1)] }
      }
      if !text.isEmpty { emit(.token("\n\n")) }
    }
    emit(.done(model: model))
  }
}

/// Anthropic (litellm.ts cacheTail): every message's text as blocks, and `mark` on the last block of the last message,
/// so the next request (the next tool round, the next question) reads all of it from the cache.
func cacheTail(_ messages: [JSONValue], _ mark: JSONValue) -> [JSONValue] {
  var ms = messages.map { m -> JSONValue in
    guard case .object(var o) = m, let t = o["content"]?.string, !t.isEmpty else { return m }
    o["content"] = [["type": "text", "text": .string(t)]]
    return .object(o)
  }
  guard case .object(var last)? = ms.last, case .array(var blocks)? = last["content"], case .object(var b)? = blocks.last else { return ms }
  b["cache_control"] = mark
  blocks[blocks.count - 1] = .object(b)
  last["content"] = .array(blocks)
  ms[ms.count - 1] = .object(last)
  return ms
}
