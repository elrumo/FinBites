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

  init(fileName: String, data: Data) { self.fileName = fileName; self.data = data }

  static let stages: [(stage: ReadingProgress.Stage, label: String, symbol: String)] = [
    (.upload, "Enviar", "arrow.up.doc"), (.text, "Leer", "text.viewfinder"), (.ai, "Extraer", "sparkles"), (.check, "Comprobar", "checkmark.circle"),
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
    case .waiting: failure == nil ? "En cola" : "En cola para reintentar"
    case .working: [model, elapsed(now)].filter { !$0.isEmpty }.joined(separator: " · ")
    case .skipped: "No se ha subido: ya estaba"
    case .failed: "Falló en el paso «\(Self.stages[stageIndex].label)» · \(elapsed(now))"
    case .done: "\(payslips.count) \(payslips.count == 1 ? "nómina" : "nóminas") · " + [model, elapsed(now)].filter { !$0.isEmpty }.joined(separator: " · ")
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

  func clear() { if !busy { jobs = [] } }

  private func start() {
    guard worker == nil else { return }
    keepAlive()
    worker = Task {
      while let job = jobs.first(where: { $0.state == .waiting }) {
        await read(job)
        reportProgress()
      }
      worker = nil
      #if os(iOS)
      background?.setTaskCompleted(success: true)
      background = nil
      #endif
      if !showSheet, !jobs.isEmpty {
        finishedBanner = "\(slips.count) \(slips.count == 1 ? "nómina leída" : "nóminas leídas") de \(jobs.count) PDF"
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
        throw APIError(status: 0, message: "Elige una IA en Ajustes para leer tus nóminas")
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
    let request = BGContinuedProcessingTaskRequest(identifier: id, title: "Leyendo nóminas", subtitle: subtitle)
    request.strategy = .fail
    do { try BGTaskScheduler.shared.submit(request) } catch {
      // Not allowed now (another app's task, a simulator): the queue goes on while the app is open.
      Logger(subsystem: "finbites", category: "uploads").notice("Sin lectura en segundo plano: \(error.localizedDescription, privacy: .public)")
    }
    #endif
  }

  private var subtitle: String { "\(finished) de \(jobs.count) PDF" }

  /// Four steps a PDF, as the sheet shows them.
  private func reportProgress() {
    #if os(iOS)
    guard let background else { return }
    background.progress.totalUnitCount = Int64(jobs.count * 4)
    background.progress.completedUnitCount = Int64(jobs.reduce(0) { n, j in
      n + (j.state == .working ? j.stageIndex : j.state == .waiting ? 0 : 4)
    })
    background.updateTitle("Leyendo nóminas", subtitle: subtitle)
    #endif
  }

  /// The message and what to try (UploadModal.vue's hints).
  static func failure(_ error: Error) -> UploadJob.Failure {
    if let r = error as? ReadFailure {
      return .init(message: r.problems.first ?? "La IA no encontró ninguna nómina en el PDF",
                   hint: "Lo intentó dos veces. Prueba con un modelo más potente.", answer: r.answer.isEmpty ? nil : r.answer)
    }
    if let e = error as? APIError {
      let hint = switch e.status {
      case 422: "Usa el PDF original de tu portal de nóminas o, si solo lo tienes escaneado, un modelo que lea PDF."
      case 413: "Cada PDF puede ocupar hasta 10 MB."
      case 429: "Has subido muchos PDF en poco tiempo. Espera un rato y reinténtalo."
      case 0: e.message.contains("IA") ? "" : "Comprueba tu conexión y reinténtalo."
      default: "Reinténtalo en un rato o con otro modelo."
      }
      let problems = e.data?["problems"]?.array?.compactMap(\.string) ?? []
      return .init(message: problems.isEmpty ? e.message : e.message + ": " + problems.joined(separator: "; "),
                   hint: problems.isEmpty ? hint : "Lo intentó dos veces. Prueba con un modelo más potente.", answer: e.data?["answer"]?.string)
    }
    return .init(message: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription,
                 hint: "Comprueba en Ajustes que tu IA está conectada y que el modelo existe, y reinténtalo.", answer: nil)
  }
}
