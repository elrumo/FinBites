#if canImport(FoundationModels)
import FinanceCore
import Foundation
import FoundationModels

/// Apple Intelligence on the device (`SystemLanguageModel.default`): nothing leaves it. Payslips are read with guided
/// generation and the compact prompt, in chunks when a page doesn't fit (AI.md, "Reading").
public struct AppleOnDevice: AIEngine {
  public init() {}

  public var id: EngineID { .appleOnDevice }
  public var displayName: String { "Apple Intelligence" }

  /// Apple's advice for other languages: say which one first, in every instructions string.
  static let spanish = "Responde siempre en español de España.\n"

  /// `system` (with or without `AppLanguage.rule` at its end) with its language said first: the app's when the model
  /// `speaks` it (English; docs/I18N.md), otherwise Spanish, and then the rule comes out.
  static func instructions(_ system: String, speaks: Bool, rule: String = AppLanguage.rule) -> String {
    guard !rule.isEmpty else { return spanish + system }
    let bare = system.replacingOccurrences(of: rule, with: "")
    return speaks ? rule.trimmingCharacters(in: .newlines) + "\n\n" + bare : spanish + bare
  }
  #if canImport(FoundationModels)
  static var speaksAppLanguage: Bool { SystemLanguageModel.default.supportsLocale(Locale(identifier: AppLanguage.code)) }
  #endif
  static let noSpanish = String(localized: "Apple Intelligence no está disponible en español en este dispositivo")

  public func availability() async -> EngineAvailability {
    let m = SystemLanguageModel.default
    switch m.availability {
    case .available: return m.supportsLocale(Locale(identifier: "es_ES")) ? .ready : .unavailable(Self.noSpanish)
    case .unavailable(.modelNotReady): return .downloading
    case .unavailable(.appleIntelligenceNotEnabled): return .unavailable(String(localized: "Activa Apple Intelligence en Ajustes"))
    case .unavailable: return .hidden
    }
  }

  public var contextTokens: Int { get async { SystemLanguageModel.default.contextSize } }

  public func tokenCount(_ text: String) async -> Int {
    (try? await SystemLanguageModel.default.tokenCount(for: text)) ?? estimateTokens(text)
  }

  /// ponytail: earlier turns go in the prompt as text; a Transcript when the Asistente (M6) needs real history.
  public func complete(_ request: AIRequest) async throws -> AIAnswer {
    let session = LanguageModelSession(model: .default, instructions: Self.instructions(request.system, speaks: Self.speaksAppLanguage))
    let r = try await Self.run { try await session.respond(to: Self.prompt(request), options: Self.options(request)) }
    return AIAnswer(text: r.content, model: displayName)
  }

  static func prompt(_ r: AIRequest) -> String {
    let earlier = r.messages.dropLast().map { "\($0.role == "assistant" ? "Tú" : "Usuario"): \($0.content)" }
    return (earlier + [r.messages.last?.content ?? ""]).joined(separator: "\n\n")
  }

  static func options(_ r: AIRequest) -> GenerationOptions {
    GenerationOptions(samplingMode: r.temperatureZero ? .greedy : nil, maximumResponseTokens: r.maxTokens)
  }

  // MARK: Payslips

  /// One part's payslips, as the server's JSON answer (for `readAnswer`): the compact prompt and guided generation,
  /// with the example if it fits, else without; else in chunks. `problems`: a retry, in a new session (the first
  /// answer doesn't fit). The layout goes as it is: AI.md's `|`-joined `@column` layout was no shorter on the sample
  /// (314 tokens vs 310), and the model read `@118 2.853,17` as 1182853.17.
  func readPayslips(_ layout: String, example: String, problems: [String]) async throws -> String {
    let model = SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)
    let budget = model.contextSize - AIRouter.reserve(.payslip)
    let schema = (try? await model.tokenCount(for: PayslipAnswer.generationSchema)) ?? 600
    let retry = problems.isEmpty ? "" : "\n\n" + PayslipPrompts.retry(problems)
    let prompt = layout + retry
    for ex in example.isEmpty ? [""] : [example, ""] {
      let instructions = Self.spanish + PayslipPrompts.compactSystem(example: ex)
      let size = await count(model, instructions) + count(model, prompt) + schema
      guard size <= budget else { continue }
      // The answer's length can't be counted first: one that runs over (the sample with a 4K model and another
      // company's example looped to 4,098 tokens) moves on, without the example, then to chunks.
      do {
        let session = LanguageModelSession(model: model, instructions: instructions)
        let r = try await Self.run { try await session.respond(to: prompt, generating: PayslipAnswer.self, options: GenerationOptions(samplingMode: .greedy)) }
        return JSONValue.object(JSONObject([("payslips", .array(r.content.payslips.map(\.json)))])).stringify()
      } catch AIError.tooBig { continue }
    }
    return try await readChunked(layout, model: model, problems: problems)
  }

  /// A payslip too big for the context, one call at a time: the first and last 15 rows give the period and totals,
  /// then each block of 25 rows (the column titles on top) its lines. ponytail: one payslip per part.
  func readChunked(_ text: String, model: SystemLanguageModel, problems: [String]) async throws -> String {
    let rows = text.split(separator: "\n").map(String.init)
    let instructions = Self.spanish + PayslipPrompts.compactSystem()
    let note = problems.isEmpty ? "" : "La lectura anterior tenía estos errores:\n\(problems.joined(separator: "\n"))\n\n"
    let ends = rows.count <= 30 ? rows : rows.prefix(15) + ["[…]"] + rows.suffix(15)
    let header = try await Self.run {
      try await LanguageModelSession(model: model, instructions: instructions).respond(
        to: note + "El principio y el final de la nómina. Saca solo el periodo, el tipo, los totales, el porcentaje de IRPF, las bases, los acumulados y lo que cotiza la empresa:\n" + ends.joined(separator: "\n"),
        generating: PayslipHeader.self, options: GenerationOptions(samplingMode: .greedy))
    }.content
    let titles = rows.first { $0.range(of: "DEVENGO|DEDUCC|CONCEPTO|IMPORTE", options: [.regularExpression, .caseInsensitive]) != nil }
    var items: [ReadingLine] = []
    for start in stride(from: 0, to: rows.count, by: 25) {
      let block = Array(rows[start..<min(start + 25, rows.count)])
      let lines = (titles.map { block.contains($0) ? [] : [$0] } ?? []) + block
      items += try await Self.run {
        try await LanguageModelSession(model: model, instructions: instructions).respond(
          to: note + "Un trozo de la nómina, con los títulos de las columnas encima. Saca solo los conceptos (items) de este trozo, ninguno si no tiene:\n" + lines.joined(separator: "\n"),
          generating: LinesAnswer.self, options: GenerationOptions(samplingMode: .greedy))
      }.content.items
    }
    return JSONValue.object(JSONObject([("payslips", [header.json(items)])])).stringify()
  }

  private func count(_ model: SystemLanguageModel, _ text: String) async -> Int {
    (try? await model.tokenCount(for: text)) ?? estimateTokens(text)
  }

  // MARK: Errors

  /// A call, once more after 2 s when the model is busy, or at once when it failed to answer (AI.md's error table).
  static func run<T>(_ call: () async throws -> T) async throws -> T {
    do { return try await call() } catch {
      let e = map(error)
      switch e as? AIError {
      case .busy: try await Task.sleep(for: .seconds(2))
      case .failed: break
      default: throw e
      }
      do { return try await call() } catch { throw map(error) }
    }
  }

  /// Foundation Models' errors on 26 and 27 → AIError.
  static func map(_ error: Error) -> Error {
    if error is CancellationError || error is AIError { return error }
    let tooBig = AIError.tooBig(suggestion: String(localized: "Es demasiado largo para Apple Intelligence en este dispositivo. Activa Private Cloud Compute o elige tu propia IA en Ajustes."))
    let failed = AIError.failed(String(localized: "Apple Intelligence no ha podido responder: inténtalo de nuevo"))
    if let e = error as? LanguageModelSession.GenerationError {
      switch e {
      case .exceededContextWindowSize: return tooBig
      case .guardrailViolation, .refusal: return AIError.refused
      case .rateLimited, .concurrentRequests: return AIError.busy
      case .unsupportedLanguageOrLocale: return AIError.unavailable(noSpanish)
      case .assetsUnavailable: return AIError.unavailable(String(localized: "El modelo se está descargando"))
      default: return failed
      }
    }
    if #available(iOS 27, macOS 27, *) {
      if let e = error as? LanguageModelError {
        switch e {
        case .contextSizeExceeded: return tooBig
        case .guardrailViolation, .refusal: return AIError.refused
        case .rateLimited: return AIError.busy
        case .unsupportedLanguageOrLocale: return AIError.unavailable(noSpanish)
        default: return failed
        }
      }
      if error is LanguageModelSession.Error { return AIError.busy }
      if error is SystemLanguageModel.Error { return AIError.unavailable(String(localized: "El modelo se está descargando")) }
    }
    return failed
  }
}

// MARK: Guided generation (AI.md, "Reading")

@Generable(description: "Una nómina española")
struct PayslipReading {
  @Guide(description: "Año del periodo liquidado") var year: Int
  @Guide(description: "Mes del periodo liquidado, 1 a 12", .range(1...12)) var month: Int
  @Guide(description: "Ordinaria, Paga extra, Atrasos…") var kind: String
  @Guide(description: "Cada concepto que suma a los totales", .maximumCount(200)) var items: [ReadingLine]
  @Guide(.maximumCount(50)) var employer: [EmployerReading]
  var gross: Double
  var ded: Double
  var net: Double
  var rate: Double
  var ssbase: Double
  var ssacc: Double
  var taxbaseacc: Double
  var taxacc: Double
  var pensionMonthly: Double

  var json: JSONValue {
    .object(JSONObject([("year", JSONValue(year)), ("month", JSONValue(month)), ("kind", .string(kind)),
                        ("items", .array(items.map(\.json))), ("employer", .array(employer.map(\.json))),
                        ("gross", .number(gross)), ("ded", .number(ded)), ("net", .number(net)), ("rate", .number(rate)),
                        ("ssbase", .number(ssbase)), ("ssacc", .number(ssacc)), ("taxbaseacc", .number(taxbaseacc)),
                        ("taxacc", .number(taxacc)), ("pensionMonthly", .number(pensionMonthly))]))
  }
}

@Generable struct ReadingLine {
  var concept: String
  var earning: Double
  var deduction: Double
  var tag: ReadingTag
  var json: JSONValue { [.string(concept), .number(earning), .number(deduction), .string("\(tag)")] }
}

@Generable enum ReadingTag { case fixed, variable, prior, arrears, kind, shares, allowance, tax, other, ss, advance }

@Generable struct EmployerReading {
  var concept: String
  var amount: Double
  var json: JSONValue { [.string(concept), .number(amount)] }
}

@Generable struct PayslipAnswer {
  @Guide(.maximumCount(12)) var payslips: [PayslipReading]
}

/// Chunked reading, pass 1: everything but the lines.
@Generable(description: "La cabecera y los totales de una nómina española")
struct PayslipHeader {
  @Guide(description: "Año del periodo liquidado") var year: Int
  @Guide(description: "Mes del periodo liquidado, 1 a 12", .range(1...12)) var month: Int
  @Guide(description: "Ordinaria, Paga extra, Atrasos…") var kind: String
  @Guide(.maximumCount(50)) var employer: [EmployerReading]
  var gross: Double
  var ded: Double
  var net: Double
  var rate: Double
  var ssbase: Double
  var ssacc: Double
  var taxbaseacc: Double
  var taxacc: Double
  var pensionMonthly: Double

  func json(_ items: [ReadingLine]) -> JSONValue {
    PayslipReading(year: year, month: month, kind: kind, items: items, employer: employer, gross: gross, ded: ded, net: net,
                   rate: rate, ssbase: ssbase, ssacc: ssacc, taxbaseacc: taxbaseacc, taxacc: taxacc,
                   pensionMonthly: pensionMonthly).json
  }
}

/// Chunked reading, pass 2: a block's lines.
@Generable struct LinesAnswer {
  @Guide(.maximumCount(60)) var items: [ReadingLine]
}
#endif

/// Private Cloud Compute (OS 27, the managed entitlement), tried before the device's model: the router falls back to that
/// one when PCC can't answer. Without the entitlement the first prompt crashes the app, so the app registers it only in
/// builds signed with it (`FB_PCC`; AI.md, "Private Cloud Compute").
public struct ApplePrivateCloud: AIEngine {
  public init() {}
  public var id: EngineID { .applePrivateCloud }
  public var displayName: String { "Private Cloud Compute" }

  public func availability() async -> EngineAvailability {
    #if canImport(FoundationModels)
    if #available(iOS 27, macOS 27, *) {
      let m = PrivateCloudComputeLanguageModel()
      switch m.availability {
      case .available:
        if m.quotaUsage.isLimitReached { return .unavailable(Self.quota(m.quotaUsage.resetDate)) }
        return (try? await m.supportsLocale(Locale(identifier: "es_ES"))) == false ? .hidden : .ready
      case .unavailable(.systemNotReady): return .unavailable(String(localized: "Private Cloud Compute no está listo todavía"))
      case .unavailable: return .hidden
      }
    }
    #endif
    return .hidden
  }
  public var contextTokens: Int { get async { 32_000 } }
  public func tokenCount(_ text: String) async -> Int { estimateTokens(text) }

  public func complete(_ request: AIRequest) async throws -> AIAnswer {
    #if canImport(FoundationModels)
    if #available(iOS 27, macOS 27, *) {
      let model = PrivateCloudComputeLanguageModel()
      let speaks = (try? await model.supportsLocale(Locale(identifier: AppLanguage.code))) ?? false
      let session = LanguageModelSession(model: model, instructions: AppleOnDevice.instructions(request.system, speaks: speaks))
      do {
        let r = try await session.respond(to: AppleOnDevice.prompt(request), options: AppleOnDevice.options(request))
        return AIAnswer(text: r.content, model: displayName)
      } catch { throw Self.map(error) }
    }
    #endif
    throw AIError.unavailable(String(localized: "Private Cloud Compute no está disponible"))
  }

  #if canImport(FoundationModels)
  /// PCC's errors → AIError: unavailable, so the router tries the device's model; any other as AppleOnDevice's.
  @available(iOS 27, macOS 27, *)
  static func map(_ error: Error) -> Error {
    guard let e = error as? PrivateCloudComputeLanguageModel.Error else { return AppleOnDevice.map(error) }
    switch e {
    case .networkFailure: return AIError.unavailable(String(localized: "Sin conexión con Private Cloud Compute"))
    case .quotaLimitReached(let q): return AIError.unavailable(Self.quota(q.resetDate))
    default: return AIError.unavailable(String(localized: "Private Cloud Compute no está disponible ahora"))
    }
  }
  #endif

  static func quota(_ reset: Date?) -> String {
    guard let reset else { return String(localized: "Has llegado al límite diario de Private Cloud Compute.") }
    return String(localized: "Has llegado al límite diario de Private Cloud Compute. Vuelve a estar disponible \(reset.formatted(.relative(presentation: .named))).")
  }
}
