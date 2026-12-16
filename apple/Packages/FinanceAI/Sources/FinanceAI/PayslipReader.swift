import FinanceCore
import Foundation
import Synchronization

/// How far a PDF's reading has gone (`Progress` in shared/utils/payroll.ts): each update patches the last. The server's
/// SSE `step` events have the same shape; its `save` stage is `check` here.
public struct ReadingProgress: Sendable, Equatable {
  /// The upload sheet's four steps: Enviar, Leer, Extraer, Comprobar.
  public enum Stage: String, Sendable { case upload, text, ai, check }
  public var stage: Stage
  public var pages: Int?
  /// 1 while the AI finds where each payslip in a long PDF starts, 0 after (the web's `split: boolean`).
  public var split: Int?
  /// The payslips (or parts of the PDF) the AI reads, and how many it has read.
  public var parts: Int?
  public var read: Int?
  /// What didn't add up while the AI reads it again: `retry` of them, `problems` themselves; 0 and [] once it has.
  public var retry: Int?
  public var problems: [String] = []

  public init(stage: Stage = .upload, pages: Int? = nil, split: Int? = nil, parts: Int? = nil, read: Int? = nil, retry: Int? = nil) {
    self.stage = stage; self.pages = pages; self.split = split; self.parts = parts; self.read = read; self.retry = retry
  }

  /// The first event of an upload, from the server's `step` JSON.
  public init(_ json: JSONValue) {
    self.init()
    apply(json)
  }

  /// The next `step` event, over this one.
  public mutating func apply(_ json: JSONValue) {
    if let s = json["stage"]?.string { stage = s == "save" ? .check : Stage(rawValue: s) ?? stage }
    let int = { (k: String) in json[k]?.number.flatMap { Int(exactly: $0.rounded()) } }
    if let n = int("pages") { pages = n }
    if let b = json["split"]?.bool { split = b ? 1 : 0 }
    if let n = int("parts") { parts = n }
    if let n = int("read") { read = n }
    if let r = json["retry"]?.array {
      problems = r.compactMap(\.string)
      retry = problems.count
    }
  }

  /// What is happening right now, in the web's words (UploadModal.vue, activity).
  public var text: String {
    switch stage {
    case .upload: return "Enviando el PDF…"
    case .text: return "Leyendo su texto y ocultando IBAN y DNI…"
    case .check: return "Comprobando que cuadra y guardando…"
    case .ai:
      if (retry ?? 0) > 0 { return "La primera lectura tenía errores: la IA lo intenta de nuevo…" }
      if (split ?? 0) > 0 { return "Buscando dónde empieza cada nómina en sus \(pages.map(String.init) ?? "") páginas…" }
      if let parts, parts > 1 { return "La IA lee \(parts) nóminas: \(read ?? 0) de \(parts) listas…" }
      return "La IA lee \(pages == 1 ? "la página" : pages.map { "las \($0) páginas" } ?? "las páginas") y extrae cada concepto…"
    }
  }
}

public struct ReadResult: Sendable {
  /// Cleaned; a reading that doesn't add up (`problem`) is stored with status `review`.
  public var readings: [Reading]
  /// What still didn't add up, after the retry.
  public var problems: [String]
  public var model: String
  /// The start of the model's reply, for "Ver la respuesta de la IA".
  public var answer: String
}

#if canImport(PDFKit)
import PDFKit

/// Reads payslips in the app (AI.md, "Reading a payslip"), with any engine but the server's (that one gets the PDF).
public struct PayslipReader: Sendable {
  let router: AIRouter
  public init(router: AIRouter) { self.router = router }

  /// The whole pipeline of AI.md "Reading a payslip": layout text, redactIds, scanned → Vision OCR
  /// (RecognizeDocumentsRequest at 300 dpi, rows rebuilt with the same rules, then redactIds), split past 6 pages
  /// (PAYSLIP_SPLIT + pageRanges; parts one at a time on device, 3 at a time remote), read (exact server prompt on
  /// remote engines + readAnswer; guided generation + compact prompt on device, chunked header + line blocks when it
  /// doesn't fit), clean + check, one retry keeping the better reading.
  /// `example`: the latest payslip that adds up. Throws `AIError` (`badAnswer` carries the problems and the answer).
  public func read(pdf: Data, example: Payslip?, progress: @escaping @Sendable (ReadingProgress) -> Void) async throws -> ReadResult {
    let step = Steps(progress)
    // The text, ids out. A scan's text comes from Vision, so it never leaves the app unredacted either.
    guard let doc = PDFDocument(data: pdf), doc.pageCount > 0 else { throw AIError.badPDF }
    var pages = layoutPages(doc).map(redactIds)
    if pages.joined().replacing(#/--- Página \d+ ---|\s/#, with: "").utf16.count < 80 { pages = try await ocrPages(doc).map(redactIds) }
    step { $0.stage = .ai; $0.pages = pages.count }
    let sample = example.map(PayslipPrompts.example) ?? ""
    let system = PayslipPrompts.system(example: sample)

    // The first engine that holds the text; on a context error, the next one allowed, once.
    let engines = await router.engines(for: .payslip)
    let engine = try await router.engine(for: .payslip, size: estimateTokens(system + jsSlice(pages.joined(separator: "\n\n"), 60_000)))
    do {
      return try await read(pages, engine, system, sample, step)
    } catch let e as AIError {
      guard case .tooBig = e, let i = engines.firstIndex(where: { $0.id == engine.id }), i + 1 < engines.count else { throw e }
      return try await read(pages, engines[i + 1], system, sample, step)
    }
  }

  private func read(_ pages: [String], _ engine: any AIEngine, _ system: String, _ sample: String, _ step: Steps) async throws -> ReadResult {
    let device = engine.id == .appleOnDevice
    // A long document (a year in one file) is split into its payslips first, so no one answer has to hold them all.
    var ranges: [ClosedRange<Int>] = []
    if pages.count > 6 {
      step { $0.split = 1 }
      // Each page's start and end; fewer lines on the device.
      let (head, tail) = device ? (8, 4) : (20, 8)
      let brief = { (page: String) -> String in
        let l = page.split(separator: "\n", omittingEmptySubsequences: false)
        return l.count > head + tail + 2 ? (l.prefix(head) + ["[…]"] + l.suffix(tail)).joined(separator: "\n") : page
      }
      let request = AIRequest(system: PayslipPrompts.split, messages: [AIMessage(role: "user", content: jsSlice(pages.map(brief).joined(separator: "\n\n"), 60_000))],
                              temperatureZero: true)
      // ponytail: a split that fails or comes back empty reads the whole document at once, which may miss some.
      do { ranges = pageRanges(try await engine.complete(request).text, pages: pages.count) } catch is CancellationError { throw CancellationError() } catch {}
    }
    let parts = ranges.isEmpty ? [pages.joined(separator: "\n\n")] : ranges.map { pages[($0.lowerBound - 1)...($0.upperBound - 1)].joined(separator: "\n\n") }
    step { $0.split = 0; $0.parts = parts.count; $0.read = 0 }

    let results = try await inTurns(parts, device ? 1 : 3) { part in
      let r = try await readPart(jsSlice(part, 60_000), engine, system, sample, step)
      step { $0.read = ($0.read ?? 0) + 1 }
      return r
    }
    step { $0.stage = .check }
    return ReadResult(readings: results.flatMap(\.read.data), problems: results.flatMap(\.read.problems),
                      model: results.first?.model ?? engine.displayName,
                      answer: (results.first { !$0.read.problems.isEmpty } ?? results.first)?.answer ?? "")
  }

  typealias Attempt = (read: ReadAnswer, answer: String, model: String)

  /// One part's payslips (server/utils/payslips.ts readPayslips).
  private func readPart(_ text: String, _ engine: any AIEngine, _ system: String, _ sample: String, _ step: Steps) async throws -> Attempt {
    #if canImport(FoundationModels)
    if let device = engine as? AppleOnDevice {
      // The retry is a new session with the problems: the first answer doesn't fit in the context.
      return try await retrying(step) { problems, _ in
        do {
          let a = try await device.readPayslips(text, example: sample, problems: problems)
          return (readAnswer(a), a, device.displayName)
        } catch AIError.refused {
          throw AIError.failed("Apple Intelligence no ha podido leer esta nómina")
        }
      }
    }
    #endif
    // The server's prompt as it is; the retry gets the conversation and what's wrong.
    let request = AIRequest(system: system, messages: [AIMessage(role: "user", content: text)], maxTokens: 16_000, temperatureZero: true)
    return try await retrying(step) { problems, previous in
      var r = request
      if !problems.isEmpty {
        r.messages += [AIMessage(role: "assistant", content: previous.isEmpty ? "(sin respuesta)" : previous),
                       AIMessage(role: "user", content: PayslipPrompts.retry(problems))]
      }
      let a = try await engine.complete(r)
      return (readAnswer(a.text), a.text, a.model)
    }
  }

  /// A reading, and one more when it doesn't parse or add up, told what's wrong (`attempt(problems, answer)`). The
  /// retry wins when it reads something and the first didn't, or as many payslips with fewer problems.
  private func retrying(_ step: Steps, _ attempt: ([String], String) async throws -> Attempt) async throws -> Attempt {
    let first = try await attempt([], "")
    var best = first
    if !first.read.problems.isEmpty {
      step { $0.retry = first.read.problems.count; $0.problems = first.read.problems }
      let second: Attempt?
      do { second = try await attempt(first.read.problems, first.answer) } catch is CancellationError { throw CancellationError() } catch { second = nil }
      step { $0.retry = 0; $0.problems = [] }
      if let s = second, !s.read.data.isEmpty,
         first.read.data.isEmpty || (s.read.data.count >= first.read.data.count && s.read.problems.count < first.read.problems.count) { best = s }
    }
    best.answer = String(best.answer.prefix(2_000))
    guard !best.read.data.isEmpty else { throw AIError.badAnswer(problems: best.read.problems, answer: best.answer) }
    return best
  }
}

/// The progress so far, patched from parts read at once, and told to the caller after each patch.
final class Steps: Sendable {
  let state = Mutex(ReadingProgress(stage: .text))
  let send: @Sendable (ReadingProgress) -> Void
  init(_ send: @escaping @Sendable (ReadingProgress) -> Void) { self.send = send; send(ReadingProgress(stage: .text)) }
  func callAsFunction(_ patch: (inout ReadingProgress) -> Void) { send(state.withLock { patch(&$0); return $0 }) }
}

/// `fn` over `xs`, `n` at a time, the results in order.
func inTurns<T: Sendable, R: Sendable>(_ xs: [T], _ n: Int, _ fn: @escaping @Sendable (T) async throws -> R) async throws -> [R] {
  try await withThrowingTaskGroup(of: (Int, R).self) { group in
    var out = [R?](repeating: nil, count: xs.count), k = 0
    for x in xs.prefix(n) { let i = k; group.addTask { (i, try await fn(x)) }; k += 1 }
    while let done = try await group.next() {
      out[done.0] = done.1
      if k < xs.count { let i = k, x = xs[i]; group.addTask { (i, try await fn(x)) }; k += 1 }
    }
    return out.map { $0! }
  }
}
#endif
