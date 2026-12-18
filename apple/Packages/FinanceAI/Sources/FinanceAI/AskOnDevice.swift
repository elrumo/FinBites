#if canImport(FoundationModels)
import FinanceCore
import Foundation
import FoundationModels

// The Asistente on Apple Intelligence (AI.md, "On AppleOnDevice"): the full prompt doesn't fit 4K or 8K, so the
// compact one and five retrieval tools, whose code is ToolRunner's.

extension AppleOnDevice {
  func ask(_ input: AskInput, _ runner: ToolRunner, emit: @Sendable (AskEvent) -> Void) async throws {
    let question = input.messages.last!.content
    if input.mode == "dashboard" {
      try await dashboard(input, question, runner, emit: emit)
    } else {
      try await answer(input, question, earlier: input.messages.dropLast(), mode: input.mode, runner, emit: emit)
    }
    emit(.done(model: displayName))
  }

  /// One answer, streamed. The conversation so far goes in the prompt; if the context overflows before anything was
  /// said, a new session gets only a summary of it (its last two turns, cut) and the question.
  func answer(_ input: AskInput, _ question: String, earlier: ArraySlice<AIMessage>, mode: String?, _ runner: ToolRunner,
              emit: @Sendable (AskEvent) -> Void) async throws {
    let docs = input.docs.isEmpty ? "" : "\n\nSus documentos del trabajo (\(input.docs.map(\.name).joined(separator: ", "))): búscalos con buscar_documentos antes de responder sobre su contrato, su convenio o sus derechos, y di de cuál sale."
    let movements = input.movements.isEmpty ? "" : "\n\n" + MovementsTool.rule
    let system = Self.instructions(AskPrompts.compactSystem(who: input.who, payslips: input.payslips, company: input.company,
                                                         profiles: input.profiles, memories: input.memories, mode: mode, today: input.today) + docs + movements, speaks: Self.speaksAppLanguage)
    let talk = { (turns: ArraySlice<AIMessage>, cut: Int) in
      turns.map { "\($0.role == "user" ? "Usuario" : "Tú"): \(jsSlice($0.content, cut))" }.joined(separator: "\n")
    }
    let prompt = earlier.isEmpty ? question : "La conversación hasta ahora:\n\(talk(earlier.suffix(6), 1_000))\n\nSu pregunta ahora: \(question)"
    var said = false
    do {
      try await Self.stream(LanguageModelSession(model: .default, tools: Self.tools(runner, input), instructions: system), prompt, emit: emit, said: &said)
    } catch AIError.tooBig where !said && !earlier.isEmpty {
      let summary = "\n\nRESUMEN DE LA CONVERSACIÓN HASTA AHORA:\n" + talk(earlier.suffix(2), 300)
      try await Self.stream(LanguageModelSession(model: .default, tools: Self.tools(runner, input), instructions: system + summary), question,
                            emit: emit, said: &said)
    }
  }

  /// `streamResponse`'s snapshots are cumulative: each new suffix goes out as a token. `map`: the engine's errors.
  static func stream(_ session: LanguageModelSession, _ prompt: String, emit: @Sendable (AskEvent) -> Void, said: inout Bool,
                     map: (Error) -> Error = AppleOnDevice.map) async throws {
    var shown = ""
    do {
      for try await s in session.streamResponse(to: prompt) {
        let t = s.content
        guard t.count > shown.count, t.hasPrefix(shown) else { continue }
        emit(.token(String(t.dropFirst(shown.count))))
        shown = t
        said = true
      }
    } catch {
      throw map(error)
    }
  }

  /// A dashboard one widget per call (AI.md, "Dashboards"): its titles first, then each widget under its `## Title`.
  func dashboard(_ input: AskInput, _ question: String, _ runner: ToolRunner, emit: @Sendable (AskEvent) -> Void) async throws {
    let system = Self.instructions(AskPrompts.compactSystem(who: input.who, payslips: input.payslips, company: input.company,
                                                         profiles: input.profiles, memories: input.memories, today: input.today), speaks: Self.speaksAppLanguage)
    let titles = try await Self.run {
      try await LanguageModelSession(model: .default, instructions: system).respond(
        to: "Propón los widgets de un tablero que responda a esto: \(question)", generating: WidgetTitles.self)
    }.content.titles
    for (i, title) in titles.prefix(6).enumerated() {
      emit(.token("\(i == 0 ? "" : "\n\n")## \(title)\n\n"))
      try await answer(input, "\(question)\n\nAhora solo el widget «\(title)» de ese tablero: su contenido, sin título, introducción ni cierre. Breve: una cifra clave en negrita con una línea de contexto, una tabla corta o un gráfico en un bloque ```chart. Ningún otro bloque ```.",
                       earlier: [], mode: nil, runner, emit: emit)
    }
  }

  /// Five tools, said briefly: each definition costs context (about 600 tokens for the five); another when there are
  /// work documents, and one for the movements.
  static func tools(_ r: ToolRunner, _ input: AskInput) -> [any Tool] {
    (input.docs.isEmpty ? [] : [DeviceTool<DocsArgs>(name: "buscar_documentos", description: "Busca en su contrato, convenio y documentos del trabajo.", runner: r)])
    + (input.movements.isEmpty ? [] : [DeviceTool<MovementsArgs>(name: MovementsTool.name, description: MovementsTool.description, runner: r)]) + [
      DeviceTool<YearArgs>(name: "resumen_anual", description: "Las cifras de un año y su renta estimada.", runner: r),
      DeviceTool<PayslipsArgs>(name: "nominas", description: "Las nóminas de un año, una fila por mes con bruto, neto e IRPF; con mes, esa con sus conceptos.", runner: r),
      DeviceTool<ConceptsArgs>(name: "conceptos", description: "Los conceptos de las nóminas de un año, sumados; texto los filtra.", runner: r),
      DeviceTool<QuoteArgs>(name: "cotizacion", description: "Precio de hoy y cierres de un símbolo de Yahoo Finance (IBM, SAN.MC, ^IBEX, USDEUR=X), también en euros.", runner: r),
      DeviceTool<RentaArgs>(name: "renta", description: "Su renta (IRPF) de un ejercicio: lo guardado, la normativa de un tema y guardar datos nuevos.", runner: r),
    ]
  }
}

@available(iOS 27, macOS 27, *)
extension ApplePrivateCloud {
  /// The full prompt, as the server's AI gets it, with the device's tools: its movements, prices, renta, payslips and
  /// documents. The conversation goes in the prompt, as AppleOnDevice's does.
  func ask(_ input: AskInput, _ runner: ToolRunner, emit: @Sendable (AskEvent) -> Void) async throws {
    let model = PrivateCloudComputeLanguageModel()
    let speaks = (try? await model.supportsLocale(Locale(identifier: AppLanguage.code))) ?? false
    let system = AskPrompts.system(who: input.who, payslips: input.payslips, company: input.company, profiles: input.profiles,
                                   memories: input.memories, mode: input.mode, today: input.today)
      + [input.movements.isEmpty ? "" : MovementsTool.linkedRule, AppLanguage.rule.trimmingCharacters(in: .newlines)]
    let session = LanguageModelSession(model: model, tools: AppleOnDevice.tools(runner, input),
                                       instructions: AppleOnDevice.instructions(system.filter { !$0.isEmpty }.joined(separator: "\n\n"), speaks: speaks))
    var said = false
    try await AppleOnDevice.stream(session, AppleOnDevice.prompt(AIRequest(system: "", messages: input.messages)), emit: emit, said: &said, map: Self.map)
    emit(.done(model: displayName))
  }
}

/// A Foundation Models tool whose code is ToolRunner's: it tells the chat from inside `call`.
struct DeviceTool<Arguments: Generable>: Tool {
  let name: String
  let description: String
  let runner: ToolRunner
  func call(arguments: Arguments) async throws -> String {
    let args = (try? JSONValue.parse(arguments.generatedContent.jsonString)) ?? [:]
    return await runner.call(UUID().uuidString, name, args).stringify()
  }
}

@Generable struct YearArgs { var año: Int }

@Generable struct MovementsArgs {
  @Guide(description: "Comercio, persona o concepto, p. ej. Carrefour") var texto: String?
  @Guide(description: "Categoría, p. ej. supermercado, restaurantes, transporte, ocio, vivienda") var categoria: String?
  @Guide(description: "YYYY-MM-DD") var desde: String?
  @Guide(description: "YYYY-MM-DD") var hasta: String?
  @Guide(description: "gasto o ingreso", .anyOf(["gasto", "ingreso"])) var sentido: String?
}

@Generable struct DocsArgs {
  @Guide(description: "Las palabras que usaría el documento, p. ej. vacaciones días") var consulta: String
}

@Generable struct PayslipsArgs {
  var año: Int
  @Guide(.range(1...12)) var mes: Int?
}

@Generable struct ConceptsArgs {
  var año: Int
  var texto: String?
}

@Generable struct QuoteArgs {
  var simbolo: String
  @Guide(description: "YYYY-MM-DD; sin él, la última semana") var desde: String?
  @Guide(description: "YYYY-MM-DD") var hasta: String?
}

/// guardar_renta's `partidas` are left out: their schema alone costs ~400 tokens. The facts are saved; the Renta
/// wizard turns them into items.
@Generable struct RentaArgs {
  var año: Int
  @Guide(description: "p. ej. alquiler, hijos, planes de pensiones") var tema: String?
  @Guide(description: "Hechos nuevos que te ha contado, uno por frase") var datos: [String]?
}

@Generable struct WidgetTitles {
  @Guide(description: "Entre 4 y 6 títulos cortos, uno por widget", .maximumCount(6)) var titles: [String]
}
#endif
