import FinanceAI
import FinanceCore
import FinanceData
import FinanceServer
import Foundation
import Observation
#if os(iOS)
import BackgroundTasks
import OSLog
#endif

/// One PDF in the upload queue (UploadModal.vue's job).
@MainActor @Observable
final class UploadJob: Identifiable {
  enum State { case waiting, working, done, skipped, failed }
  struct Failure { var message: String; var hint: String; var answer: String? }

  let id = UUID()
  let fileName: String
  let data: Data
  var state = State.waiting
  var progress = ReadingProgress(["stage": "upload"])
  var started: Date?
  var ended: Date?
  var model = ""
  var payslips: [Payslip] = []
  var failure: Failure?
  /// "Reintentar con…": the engine to use next time.
  var engine: EngineID?
  /// Its reading, while it runs: «Cancelar» stops it.
  @ObservationIgnored var task: Task<Void, Never>?
  /// «Cancelar» until it reaches «Comprobar», right before it's stored.
  var cancellable: Bool { state == .waiting || state == .working && progress.stage != .check }

  init(fileName: String, data: Data) { self.fileName = fileName; self.data = data }

  static let stages: [(stage: ReadingProgress.Stage, label: String, symbol: String)] = [
    (.upload, String(localized: "Enviar"), "arrow.up.doc"), (.text, String(localized: "Leer"), "text.viewfinder"),
    (.ai, String(localized: "Extraer"), "sparkles"), (.check, String(localized: "Comprobar"), "checkmark.circle"),
  ]
  var stageIndex: Int { Self.stages.firstIndex { $0.stage == progress.stage } ?? 0 }

  func elapsed(_ now: Date) -> String {
    guard let started else { return "" }
    let s = max(0, Int(((ended ?? now).timeIntervalSince(started)).rounded()))
    return "\(s / 60):\(String(format: "%02d", s % 60))"
  }

  /// The row's sub-line.
  func status(_ now: Date) -> String {
    switch state {
    case .waiting: failure == nil ? String(localized: "En cola") : String(localized: "En cola para reintentar")
    case .working: [model, elapsed(now)].filter { !$0.isEmpty }.joined(separator: " · ")
    case .skipped: String(localized: "No se ha subido: ya estaba")
    case .failed: String(localized: "Falló en el paso «\(Self.stages[stageIndex].label)» · \(elapsed(now))")
    case .done: ([String(localized: "\(payslips.count) nóminas")] + [model, elapsed(now)].filter { !$0.isEmpty }).joined(separator: " · ")
    }
  }
}

/// The upload queue: one PDF at a time, read on this device or by the server, then stored.
@MainActor @Observable
final class Uploads {
  var jobs: [UploadJob] = []
  var showSheet = false
  /// Shown once when the queue ends while the sheet is closed.
  var finishedBanner: String?
  @ObservationIgnored private var worker: Task<Void, Never>?
  @ObservationIgnored weak var model: AppModel?
  #if os(iOS)
  /// Keeps the queue reading when the app leaves the screen, with the system's progress (BGContinuedProcessingTask).
  @ObservationIgnored private var background: BGContinuedProcessingTask?
  #endif

  var busy: Bool { jobs.contains { $0.state == .waiting || $0.state == .working } }
  var finished: Int { jobs.count - jobs.filter { $0.state == .waiting || $0.state == .working }.count }
  var slips: [Payslip] { jobs.flatMap(\.payslips) }

  func add(_ files: [(name: String, data: Data)]) {
    jobs += files.map { UploadJob(fileName: $0.name, data: $0.data) }
    start()
  }

  func retry(_ job: UploadJob, with engine: EngineID? = nil) {
    job.engine = engine
    job.state = .waiting
    job.progress = ReadingProgress(["stage": "upload"])
    start()
  }

  func retryFailed() { for j in jobs where j.state == .failed { retry(j) } }

  /// «Cancelar»: stops reading it, so nothing of it is stored (the server stops when the app hangs up, `withProgress`),
  /// and takes it off the list.
  func cancel(_ job: UploadJob) {
    job.task?.cancel()
    jobs.removeAll { $0 === job }
    reportProgress()
  }

  func clear() { if !busy { jobs = [] } }

  private func start() {
    guard worker == nil else { return }
    keepAlive()
    worker = Task {
      while let job = jobs.first(where: { $0.state == .waiting }) {
        let reading = Task { await read(job) }
        job.task = reading
        // Its own task, so «Cancelar» stops this one; the queue's being stopped stops it too.
        await withTaskCancellationHandler { await reading.value } onCancel: { reading.cancel() }
        job.task = nil
        reportProgress()
      }
      worker = nil
      #if os(iOS)
      background?.setTaskCompleted(success: true)
      background = nil
      #endif
      if !showSheet, !jobs.isEmpty {
        finishedBanner = String(localized: "\(slips.count) nóminas leídas") + " " + String(localized: "de \(jobs.count) PDF")
      }
    }
  }

  private func read(_ job: UploadJob) async {
    guard let model else { return }
    job.state = .working
    job.started = .now
    job.ended = nil
    job.failure = nil
    defer { job.ended = .now }
    do {
      if model.store.hasPDF(sha256: sha256Hex(job.data)) { job.state = .skipped; return }
      let router = model.router(preferring: job.engine)
      let engines = await router.engines(for: .payslip)
      guard let engine = engines.first else {
        throw APIError(status: 0, message: Self.noAI)
      }
      job.model = engine.displayName
      if engine.id == .server, let server = model.server {
        job.payslips = try await server.upload(pdf: job.data, fileName: job.fileName) { step in
          Task { @MainActor in job.progress = ReadingProgress(step); self.reportProgress() }
        }
      } else {
        job.progress = ReadingProgress(["stage": "text"])
        let example = stableSorted(model.store.payslips, by: byPeriod).last { $0.status == .ok }
        let result = try await PayslipReader(router: router).read(pdf: job.data, example: example) { p in
          Task { @MainActor in job.progress = p; self.reportProgress() }
        }
        if !result.model.isEmpty { job.model = result.model }
        guard !result.readings.isEmpty else {
          throw ReadFailure(problems: result.problems, answer: result.answer)
        }
        try Task.checkCancellation()
        job.progress = ReadingProgress(["stage": "save"])
        job.payslips = try await model.store.add(pdf: job.data, fileName: job.fileName, readings: result.readings)
      }
      job.state = .done
    } catch let e as APIError where e.status == 409 {
      job.state = .skipped
    } catch is CancellationError {
      job.state = .waiting
    } catch {
      job.state = .failed
      job.failure = Self.failure(error)
    }
  }

  struct ReadFailure: Error { var problems: [String]; var answer: String }

  /// Asks iOS to let the queue finish in the background. Each run registers its own identifier (one registration per
  /// identifier is allowed), under the `upload.*` wildcard in Info.plist.
  private func keepAlive() {
    #if os(iOS)
    let id = "\(Bundle.main.bundleIdentifier ?? "finbites").upload.\(UUID().uuidString)"
    let ok = BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { [weak self] task in
      MainActor.assumeIsolated {
        guard let self, let task = task as? BGContinuedProcessingTask, self.worker != nil else { return task.setTaskCompleted(success: false) }
        self.background = task
        // Stopped from the system's progress: what's left waits for the app.
        task.expirationHandler = { [weak self] in
          Task { @MainActor in
            self?.worker?.cancel()
            self?.background?.setTaskCompleted(success: false)
            self?.background = nil
          }
        }
        self.reportProgress()
      }
    }
    guard ok else { return }
    let request = BGContinuedProcessingTaskRequest(identifier: id, title: String(localized: "Leyendo nóminas"), subtitle: subtitle)
    request.strategy = .fail
    do { try BGTaskScheduler.shared.submit(request) } catch {
      // Not allowed now (another app's task, a simulator): the queue goes on while the app is open.
      Logger(subsystem: "finbites", category: "uploads").notice("Sin lectura en segundo plano: \(error.localizedDescription, privacy: .public)")
    }
    #endif
  }

  private var subtitle: String { String(localized: "\(finished) de \(jobs.count) PDF") }

  /// Four steps a PDF, as the sheet shows them.
  private func reportProgress() {
    #if os(iOS)
    guard let background else { return }
    background.progress.totalUnitCount = Int64(jobs.count * 4)
    background.progress.completedUnitCount = Int64(jobs.reduce(0) { n, j in
      n + (j.state == .working ? j.stageIndex : j.state == .waiting ? 0 : 4)
    })
    background.updateTitle(String(localized: "Leyendo nóminas"), subtitle: subtitle)
    #endif
  }

  static var noAI: String { String(localized: "Elige una IA en Ajustes para leer tus nóminas") }

  /// The message and what to try (UploadModal.vue's hints).
  static func failure(_ error: Error) -> UploadJob.Failure {
    if let r = error as? ReadFailure {
      return .init(message: r.problems.first ?? String(localized: "La IA no encontró ninguna nómina en el PDF"),
                   hint: String(localized: "Lo intentó dos veces. Prueba con un modelo más potente."), answer: r.answer.isEmpty ? nil : r.answer)
    }
    if let e = error as? APIError {
      let hint = switch e.status {
      case 422: String(localized: "Usa el PDF original de tu portal de nóminas o, si solo lo tienes escaneado, un modelo que lea PDF.")
      case 413: String(localized: "Cada PDF puede ocupar hasta 10 MB.")
      case 429: String(localized: "Has subido muchos PDF en poco tiempo. Espera un rato y reinténtalo.")
      case 0: e.message.contains("IA") || e.message == noAI ? "" : String(localized: "Comprueba tu conexión y reinténtalo.")
      default: String(localized: "Reinténtalo en un rato o con otro modelo.")
      }
      let problems = e.data?["problems"]?.array?.compactMap(\.string) ?? []
      return .init(message: problems.isEmpty ? e.message : e.message + ": " + problems.joined(separator: "; "),
                   hint: problems.isEmpty ? hint : String(localized: "Lo intentó dos veces. Prueba con un modelo más potente."), answer: e.data?["answer"]?.string)
    }
    return .init(message: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription,
                 hint: String(localized: "Comprueba en Ajustes que tu IA está conectada y que el modelo existe, y reinténtalo."), answer: nil)
  }
}

/// `ReadingProgress.text` in the person's language: FinanceAI writes it in Spanish, as the web does.
func readingText(_ p: ReadingProgress) -> String {
  switch p.stage {
  case .upload: return String(localized: "Enviando el PDF…")
  case .text: return String(localized: "Leyendo su texto y ocultando IBAN y DNI…")
  case .check: return String(localized: "Comprobando que cuadra y guardando…")
  case .ai:
    if (p.retry ?? 0) > 0 { return String(localized: "La primera lectura tenía errores: la IA lo intenta de nuevo…") }
    if (p.split ?? 0) > 0 {
      return p.pages.map { String(localized: "Buscando dónde empieza cada nómina en sus \($0) páginas…") } ?? String(localized: "Buscando dónde empieza cada nómina…")
    }
    if let parts = p.parts, parts > 1 { return String(localized: "La IA lee \(parts) nóminas: \(p.read ?? 0) de \(parts) listas…") }
    if p.pages == 1 { return String(localized: "La IA lee la página y extrae cada concepto…") }
    return p.pages.map { String(localized: "La IA lee las \($0) páginas y extrae cada concepto…") } ?? String(localized: "La IA lee las páginas y extrae cada concepto…")
  }
}
