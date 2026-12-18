import FinanceCore
import Foundation
import Synchronization
import Testing
#if canImport(FoundationModels)
import FoundationModels
#endif
@testable import FinanceAI

/// What the app's side of the tools was asked, in order.
final class Log: Sendable {
  let all = Mutex<[String]>([])
  var list: [String] { all.withLock { $0 } }
  func add(_ s: String) { all.withLock { $0.append(s) } }

  var tools: AskTools {
    AskTools(quote: { s, i, f, t in self.add("quote \(s) \(i) \(f ?? "-") \(t ?? "-")"); return quote },
             search: { t in self.add("search \(t)"); return [] },
             saveProfile: { p in self.add("profile \(p.year) \(p.facts.joined(separator: "; "))") },
             changeMemory: { c in self.add("memory \(c.text ?? "")"); return mergeMemory([], c) })
  }
}

func events(_ s: AsyncThrowingStream<AskEvent, Error>) async throws -> [AskEvent] {
  var out: [AskEvent] = []
  for try await e in s { out.append(e) }
  return out
}
func text(_ es: [AskEvent]) -> String { es.map { if case .token(let t) = $0 { t } else { "" } }.joined() }
func sse(_ events: [String]) -> String { events.map { "data: \($0)\n\n" }.joined() }

let question = AskInput(who: "Ana", messages: [AIMessage(role: "user", content: "¿Cuánto valen hoy mis acciones? Y recuerda que prefiero respuestas cortas")],
                        payslips: demo, profiles: profiles, today: today)

/// The tool loop on the user's own AI, against recorded-shape streams (CustomEndpointTests' Stub, so serialized with it).
extension CustomEndpointTests {
  /// OpenAI-compatible: two calls in one round, their arguments in pieces by index, run, sent back as `tool` messages.
  @Test func askOpenAI() async throws {
    Stub.reset([
      (200, sse([#"{"choices":[{"delta":{"reasoning_content":"Pienso"}}]}"#,
                 #"{"choices":[{"delta":{"content":"Miro "}}]}"#,
                 #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_a","type":"function","function":{"name":"cotizacion","arguments":"{\"simbolo\":"}}]}}]}"#,
                 #"{"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\"IBM\"}"}}]}}]}"#,
                 #"{"choices":[{"delta":{"tool_calls":[{"index":1,"id":"call_b","type":"function","function":{"name":"guardar_memoria","arguments":"{\"texto\":\"Prefiere respuestas cortas\"}"}}]}}]}"#,
                 "[DONE]"])),
      (200, sse([#"{"choices":[{"delta":{"content":"IBM vale "}}]}"#, #"{"choices":[{"delta":{"content":"250 €."}}]}"#, "[DONE]"])),
    ])
    let log = Log()
    let e = CustomEndpoint(config: CustomEndpointConfig(provider: .openAI, url: "http://localhost:4000/v1", model: "gpt-x"), key: "k", session: Stub.session)
    let es = try await events(ask(question, on: e, tools: log.tools))

    #expect(es.first == .reasoning("Pienso"))
    #expect(text(es) == "Miro \n\nIBM vale 250 €.")
    #expect(es.last == .done(model: "gpt-x"))
    let tools = es.compactMap { if case .tool(let id, let name, let args, let result) = $0 { (id, name, args, result) } else { nil } }
    #expect(tools.count == 4 && tools.filter { $0.3 == nil }.count == 2)
    #expect(tools.contains { $0.0 == "call_a" && $0.1 == "cotizacion" && $0.2 == ["simbolo": "IBM"] && $0.3?["fuente"] == "Yahoo Finance" })
    #expect(es.contains { if case .memories(let ms) = $0 { ms.map(\.text) == ["Prefiere respuestas cortas"] } else { false } })
    // The closures got the tool's arguments: a week back, daily.
    #expect(Set(log.list) == ["quote IBM 1d \(day(today.addingTimeInterval(-7 * 86_400))) -", "memory Prefiere respuestas cortas"])

    let calls = Stub.calls.withLock { $0 }
    #expect(calls.count == 2)
    #expect(calls.map { $0.request.url!.absoluteString } == Array(repeating: "http://localhost:4000/v1/chat/completions", count: 2))
    #expect(calls[0].request.value(forHTTPHeaderField: "Authorization") == "Bearer k")
    let first = try #require(calls[0].body)
    #expect(first.object?.keys == ["model", "messages", "stream", "tools"])
    #expect(first["stream"] == true)
    #expect(first["tools"] == .array(AITools.all.map { ["type": "function", "function": $0.json] }))
    // The app's language rule goes last, as its own part (in the test runner, its language).
    let system = (AskPrompts.system(who: "Ana", payslips: demo, profiles: profiles, today: today) + languagePart).joined(separator: "\n\n")
    #expect(first["messages"] == [["role": "system", "content": .string(system)], ["role": "user", "content": .string(question.messages[0].content)]])

    // Round 2: the conversation, the assistant's calls, then each result as a `tool` message, in call order.
    let m = try #require(calls[1].body?["messages"]?.array)
    #expect(m.count == 5)
    #expect(m[2].stringify() == #"{"role":"assistant","content":"Miro ","tool_calls":[{"id":"call_a","type":"function","function":{"name":"cotizacion","arguments":"{\"simbolo\":\"IBM\"}"}},{"id":"call_b","type":"function","function":{"name":"guardar_memoria","arguments":"{\"texto\":\"Prefiere respuestas cortas\"}"}}]}"#)
    #expect(m[3]["role"] == "tool" && m[3]["tool_call_id"] == "call_a" && m[4]["tool_call_id"] == "call_b")
    let quoted = try JSONValue.parse(try #require(m[3]["content"]?.string))
    #expect(quoted["fuente"] == "Yahoo Finance" && quoted["symbol"] == .string(quote.symbol) && quoted["interval"] == "1d")
    #expect(quoted.object?.keys.prefix(3) == ["fuente", "url", "symbol"] && quoted.object?.keys.suffix(4) == ["interval", "desde", "hasta", "points_format"])
    let saved = try JSONValue.parse(try #require(m[4]["content"]?.string))
    #expect(saved["guardado"]?["text"] == "Prefiere respuestas cortas")
  }

  /// Anthropic: a tool_use block whose input comes as input_json_delta, its result back as a user tool_result.
  @Test func askAnthropic() async throws {
    Stub.reset([
      (200, "event: message_start\n" + sse([
        #"{"type":"message_start","message":{"id":"msg_1","model":"claude-x"}}"#,
        #"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}"#,
        #"{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"Lo guardo"}}"#,
        #"{"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#,
        #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Lo apunto."}}"#,
        #"{"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"toolu_1","name":"guardar_renta","input":{}}}"#,
        #"{"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"{\"ejercicio\": 2025, \"datos\": [\"Vive de alquiler"}}"#,
        #"{"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":" en Madrid\"]}"}}"#,
        #"{"type":"content_block_stop","index":2}"#,
        #"{"type":"message_delta","delta":{"stop_reason":"tool_use"}}"#,
        #"{"type":"message_stop"}"#,
      ])),
      (200, sse([#"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#,
                 #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Guardado."}}"#, #"{"type":"message_stop"}"#])),
    ])
    let log = Log()
    let e = CustomEndpoint(config: CustomEndpointConfig(provider: .anthropic, model: "claude-x"), key: "sk-ant", session: Stub.session)
    let input = AskInput(who: "Ana", messages: [AIMessage(role: "user", content: "Vivo de alquiler en Madrid")], payslips: demo, profiles: profiles, today: today)
    let es = try await events(ask(input, on: e, tools: log.tools))

    #expect(es.first == .reasoning("Lo guardo"))
    #expect(text(es) == "Lo apunto.\n\nGuardado.")
    #expect(es.last == .done(model: "claude-x"))
    let renta = try #require(es.compactMap { if case .renta(let p) = $0 { p } else { nil } }.first)
    #expect(renta.year == 2025 && renta.facts.last == "Vive de alquiler en Madrid")
    #expect(log.list == ["profile 2025 \(renta.facts.joined(separator: "; "))"])
    let args: JSONValue = ["ejercicio": 2025, "datos": ["Vive de alquiler en Madrid"]]
    #expect(es.contains(.tool(id: "toolu_1", name: "guardar_renta", args: args, result: nil)))
    #expect(es.contains(.tool(id: "toolu_1", name: "guardar_renta", args: args, result: ["guardado": renta.json])))

    let calls = Stub.calls.withLock { $0 }
    #expect(calls.count == 2 && calls[1].request.url?.absoluteString == "https://api.anthropic.com/v1/messages")
    #expect(calls[1].request.value(forHTTPHeaderField: "x-api-key") == "sk-ant")
    #expect(calls[1].request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
    let first = try #require(calls[0].body)
    #expect(first.object?.keys == ["model", "system", "messages", "stream", "max_tokens", "tools"])
    // Prompt caching: the system's first part and the last message's last block are marked.
    let system = AskPrompts.system(who: "Ana", payslips: demo, profiles: profiles, today: today) + languagePart
    #expect(first["system"] == .array(system.enumerated().map { i, t in ["type": "text", "text": .string(t), "cache_control": i == 0 ? ["type": "ephemeral"] : JSONValue?.none] }))
    #expect(first["messages"] == [["role": "user", "content": [["type": "text", "text": "Vivo de alquiler en Madrid", "cache_control": ["type": "ephemeral"]]]]])
    #expect(first["max_tokens"] == 8192)
    #expect(first["tools"] == .array(AITools.all.map { ["name": .string($0.name), "description": .string($0.description), "input_schema": $0.parameters] }))
    let m = try #require(calls[1].body?["messages"]?.array)
    #expect(m.count == 3)
    #expect(m[0] == ["role": "user", "content": [["type": "text", "text": "Vivo de alquiler en Madrid"]]])
    #expect(m[1] == ["role": "assistant", "content": [["type": "text", "text": "Lo apunto."], ["type": "tool_use", "id": "toolu_1", "name": "guardar_renta", "input": args]]])
    #expect(m[2] == ["role": "user", "content": [["type": "tool_result", "tool_use_id": "toolu_1", "content": .string((["guardado": renta.json] as JSONValue).stringify()),
                                                  "cache_control": ["type": "ephemeral"]]]])
  }

  /// An endpoint that refuses tools is asked again without them; a provider error says why.
  @Test func askWithoutTools() async throws {
    Stub.reset([(400, #"{"error":{"message":"tools are not supported"}}"#), (200, sse([#"{"choices":[{"delta":{"content":"Hola"}}]}"#, "[DONE]"]))])
    let e = CustomEndpoint(config: CustomEndpointConfig(provider: .openAI, model: "llama"), key: "", session: Stub.session)
    #expect(text(try await events(ask(question, on: e, tools: Log().tools))) == "Hola")
    let calls = Stub.calls.withLock { $0 }
    #expect(calls.count == 2 && calls[0].body?["tools"] != nil && calls[1].body?["tools"] == nil)
    // OpenAI's own API (no URL) gets prompt_cache_key from the cached part.
    let cached = AskPrompts.system(who: "Ana", payslips: demo, profiles: profiles, today: today)[0]
    #expect(calls[0].body?["prompt_cache_key"] == .string("fb-" + sha256Hex(Data(cached.utf8)).prefix(32)))

    Stub.reset([(401, #"{"error":{"message":"invalid key"}}"#), (401, #"{"error":{"message":"invalid key"}}"#)])
    await #expect(throws: AIError.provider(status: 401, message: "invalid key")) { try await events(ask(question, on: e, tools: Log().tools)) }
  }
}

@Suite struct AskOnDeviceTests {
  /// The language said first: Spanish, or the app's when Apple Intelligence speaks it (the rule moves to the top).
  @Test func instructionsLanguage() {
    let rule = "\n\nIDIOMA: inglés."
    #expect(AppleOnDevice.instructions("S", speaks: true, rule: "") == AppleOnDevice.spanish + "S")
    #expect(AppleOnDevice.instructions("S" + rule, speaks: true, rule: rule) == "IDIOMA: inglés.\n\nS")
    #expect(AppleOnDevice.instructions("S" + rule, speaks: false, rule: rule) == AppleOnDevice.spanish + "S")
    #expect(AppleOnDevice.instructions("S", speaks: false, rule: rule) == AppleOnDevice.spanish + "S")
  }

  /// AI.md: who, today, the chart fence only, at most 3 years, the renta in 3 lines; ≤ 1,500 tokens.
  @Test func compactPrompt() async throws {
    let p = AskPrompts.compactSystem(who: "Ana", payslips: payslips + demo, company: quote, profiles: profiles, memories: memories, today: today, calendar: utc)
    #expect(p.hasPrefix("Eres el asistente financiero de Ana") && p.contains("Hoy es \(day(today))."))
    #expect(p.contains("```chart") && !p.contains("```vue"))
    let years = byYear(payslips + demo).map(\.year)
    let rows = p.split(separator: "\n").filter { l in years.contains { l.hasPrefix("\($0) | ") } }
    #expect(rows.count == min(3, years.count) && rows.last?.hasPrefix("\(years.last!) | ") == true)
    #expect(p.contains("ACCIONES DE SU EMPRESA (\(quote.symbol)"))
    #expect(estimateTokens(p) <= 1_500, "\(estimateTokens(p)) tokens estimated")
    #expect(AskPrompts.compactSystem(who: "Ana", payslips: [], profiles: []).contains("AÑOS CON NÓMINAS: ninguno todavía"))
    #expect(AskPrompts.compactSystem(who: "Ana", payslips: demo, profiles: [], mode: "widget").hasSuffix(AskPrompts.modes["widget"]!))
    #if canImport(FoundationModels)
    guard SystemLanguageModel.default.isAvailable else { return }
    let m = SystemLanguageModel.default
    let n = try await m.tokenCount(for: AppleOnDevice.spanish + p)
    // With every tool there is: movimientos too.
    var all = question
    all.movements = [Txn(id: "t", account: "a", Incoming(amount: -100, bookingDate: "2026-01-01", description: "x"))]
    let tools = try await m.tokenCount(for: AppleOnDevice.tools(ToolRunner(all, Log().tools, points: 30, emit: { _ in }), all))
    #expect(n <= 1_500, "compactSystem is \(n) tokens")
    // With the tools' definitions and a chat answer's reserve, it leaves room for the question and the tools' results.
    #expect(n + tools + AIRouter.reserve(.ask) <= 4_096 - 300, "\(n) + \(tools) tokens")
    #endif
  }

  /// The device's tools, without the model.
  @Test func tools() async throws {
    let log = Log()
    let r = ToolRunner(AskInput(who: "Ana", messages: [], payslips: demo, profiles: profiles, today: today), log.tools, points: 30, emit: { _ in })
    let year = try await r.run("resumen_anual", ["año": 2025])
    #expect(year["year"] == 2025 && year["estimate"]?["refund"] != nil)
    #expect(try await r.run("resumen_anual", ["año": 1990]) == ["error": "No hay nóminas de 1990", "años": [2025, 2026]])
    let slips = try await r.run("nominas", ["año": 2025])
    #expect(slips["nominas"]?.array?.count == demo.filter { $0.year == 2025 }.count && slips["nominas"]?[2]?[0] == "Marzo")
    let march = try await r.run("nominas", ["año": 2025, "mes": 3])
    #expect(march["nominas"]?[0]?["items"]?.array?.isEmpty == false)
    let concepts = try await r.run("conceptos", ["año": 2025, "texto": "retención irpf"])
    #expect(concepts["conceptos"]?[0]?[0] == "Retención I.R.P.F." && concepts["conceptos"]?.array?.count == 1)
    let topics = try await r.run("renta", ["año": 2025])
    #expect(topics["temas"]?.array?.count == lawFor(2025).rules.count && log.list.isEmpty)
    let rent = try await r.run("renta", ["año": 2025, "tema": "alquiler", "datos": ["Vive de alquiler"]])
    #expect(rent["normativa"]?.array?.isEmpty == false && rent["fuentes"]?.array?.isEmpty == false)
    #expect(rent["guardado"]?["datos"]?.array?.last == "Vive de alquiler" && log.list.count == 1)
    let q = try await r.run("cotizacion", ["simbolo": "IBM", "desde": "2025-01-01", "hasta": "2026-01-01"])
    #expect(log.list.last == "quote IBM 1wk 2025-01-01 2026-01-01" && (q["points"]?.array?.count ?? 0) <= 30)
    #expect(brief(["a": .array((0..<21).map { JSONValue($0) }), "b": [1, 2]]) == ["a": "21 elementos", "b": [1, 2]])
  }

  /// movimientos: a payee by its profile's name, money between their own accounts apart, other currencies in euros.
  @Test func movements() async throws {
    func t(_ id: String, _ day: String, _ cents: Int, _ who: String, account: String = "n26", category: String? = nil, currency: String = "EUR", eur: Int? = nil) -> Txn {
      var x = Txn(id: id, account: account, Incoming(amount: cents, currency: currency, bookingDate: day, description: "PMNT", counterparty: who))
      x.category = category; x.eur = eur
      return x
    }
    let ts = [t("1", "2025-03-02", -1996, "CARREF AUGUSTA", category: "supermercado"), t("2", "2026-10-13", -2504, "CARREF AUGUSTA"),
              t("3", "2026-10-20", -5000, "Mercadona", category: "supermercado"), t("4", "2026-11-01", -100000, "Ana", category: "transferencias"),
              t("5", "2026-11-02", 250000, "ACME SL", category: "ingresos"), t("6", "2026-11-03", -1200, "CARREFOUR LONDON", currency: "GBP", eur: -1400)]
    let input = AskInput(who: "Ana", messages: [], payslips: [], profiles: [], today: today, movements: ts,
                         accountNames: ["n26": "N26"], payeeNames: ["carref augusta": "Carrefour"])
    let r = ToolRunner(input, Log().tools, points: 300, emit: { _ in })
    let shop = try await r.run("movimientos", ["texto": "carrefour"])
    #expect(shop["movimientos"] == 3 && shop["gastado"] == 59 && shop["ingresado"] == 0)
    #expect(shop["desde"] == "2025-03-02" && shop["hasta"] == "2026-11-03")
    #expect(shop["por_año"] == [["2026", .number(39.04), 0, 2], ["2025", .number(19.96), 0, 1]])
    #expect(shop["últimos"]?[1] == ["2", "2026-10-13", "Carrefour", .number(-25.04), "Sin categoría", "N26"])
    // The device's model, short of room, gets them without ids (and isn't told to link).
    let small = try await ToolRunner(input, Log().tools, points: 30, emit: { _ in }).run("movimientos", ["texto": "carrefour"])
    #expect(small["últimos"]?[1] == ["2026-10-13", "Carrefour", .number(-25.04), "Sin categoría", "N26"])
    let groceries = try await r.run("movimientos", ["categoria": "Supermercado", "desde": "2026-01-01"])
    #expect(groceries["movimientos"] == 1 && groceries["gastado"] == 50)
    let all = try await r.run("movimientos", [:])
    #expect(all["gastado"] == 109 && all["ingresado"] == 2500)
    #expect(all["entre_sus_cuentas"] == ["movimientos": 1, "salido": 1000, "entrado": 0])
    #expect(all["por_categoría"]?[0]?[0] == "Ingresos")
    #expect(try await r.run("movimientos", ["texto": "lidl"])["movimientos"] == 0)
    #expect(try await r.run("movimientos", ["sentido": "ingreso"])["ingresado"] == 2500)
  }

  #if canImport(FoundationModels)
  /// The real thing, where Apple Intelligence is on: two of the web's suggestions on this device.
  @Test(.enabled(if: SystemLanguageModel.default.isAvailable), .timeLimit(.minutes(5)))
  func onDevice() async throws {
    for q in ["¿Cuánto he cobrado en incentivos cada año?", "¿Qué mes tuvo la retención de IRPF más alta y por qué?"] {
      let input = AskInput(who: "Ana", messages: [AIMessage(role: "user", content: q)], payslips: demo, profiles: profiles, today: today)
      let es = try await events(ask(input, on: AppleOnDevice(), tools: Log().tools))
      let answer = text(es)
      let used = es.compactMap { if case .tool(_, let name, let args, let result) = $0, result != nil { "\(name) \(args.stringify())" } else { nil } }
      print("— \(q)\n  tools: \(used)\n\(answer)\n")
      #expect(!answer.isEmpty && es.last == .done(model: "Apple Intelligence"))
    }
  }

  /// A dashboard on the device: titles first, then one widget per call.
  @Test(.enabled(if: SystemLanguageModel.default.isAvailable), .timeLimit(.minutes(5)))
  func onDeviceDashboard() async throws {
    let prompt = "Mi sueldo año a año: bruto, neto, IRPF y cómo ha crecido"
    let input = AskInput(who: "Ana", messages: [AIMessage(role: "user", content: prompt)], payslips: demo, profiles: profiles, mode: "dashboard", today: today)
    let answer = text(try await events(ask(input, on: AppleOnDevice(), tools: Log().tools)))
    let widgets = toWidgets(answer, prompt)
    print("— \(widgets.map(\.title))\n\(answer)\n")
    #expect(widgets.count >= 2, "\(answer)")
  }
  #endif
}

/// What `ask` adds after the assistant's prompt: the app's language rule, when it isn't Spanish.
let languagePart = [AppLanguage.rule.trimmingCharacters(in: .newlines)].filter { !$0.isEmpty }
