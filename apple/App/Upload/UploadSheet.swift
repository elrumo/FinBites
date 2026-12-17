import FinanceAI
import FinanceCore
import FinanceUI
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import VisionKit
#endif

/// Subir nóminas (DESIGN.md, "Upload"): pick PDFs, then the queue as each is read and checked.
struct UploadSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var picking = false
  @State private var importingJSON = false
  @State private var scanning = false
  @State private var targeted = false

  var uploads: Uploads { model.uploads }

  var title: LocalizedStringKey {
    uploads.jobs.isEmpty ? "Subir nóminas" : uploads.busy ? "Leyendo nóminas" : "Nóminas leídas"
  }

  var body: some View {
    NavigationStack {
      Group {
        if uploads.jobs.isEmpty { choose } else { queue }
      }
      .navigationTitle(title)
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button(uploads.busy ? "Cerrar" : "Hecho") { dismiss() } }
      }
    }
    .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
      if case .success(let urls) = result { add(urls) }
    }
    .fileImporter(isPresented: $importingJSON, allowedContentTypes: [.json]) { result in
      if case .success(let url) = result { Task { await model.importJSON(url); dismiss() } }
    }
    #if os(iOS)
    .fullScreenCover(isPresented: $scanning) {
      DocumentScanner { pdf in if let pdf { uploads.add([(String(localized: "Nómina escaneada.pdf"), pdf)]) }; scanning = false }.ignoresSafeArea()
    }
    #endif
    .macSheet(width: 480, height: 520)
  }

  func add(_ urls: [URL]) {
    let files = urls.compactMap { url -> (String, Data)? in
      let ok = url.startAccessingSecurityScopedResource()
      defer { if ok { url.stopAccessingSecurityScopedResource() } }
      return (try? Data(contentsOf: url)).map { (url.lastPathComponent, $0) }
    }
    uploads.add(files)
  }

  var choose: some View {
    ScrollView {
      VStack(spacing: 20) {
        VStack(spacing: 12) {
          Image(systemName: "doc.badge.arrow.up").font(.system(size: 40)).foregroundStyle(.tint)
          Text("Arrastra aquí tus nóminas en PDF").font(.headline)
          HStack {
            Button("Elegir PDF", systemImage: "doc") { picking = true }.buttonStyle(.borderedProminent)
            #if os(iOS)
            if VNDocumentCameraViewController.isSupported {
              Button("Escanear", systemImage: "doc.viewfinder") { scanning = true }.buttonStyle(.bordered)
            }
            #endif
          }
          Button("Importar copia JSON") { importingJSON = true }.buttonStyle(.borderless).font(.subheadline)
        }
        .frame(maxWidth: .infinity)
        .padding(28)
        .background(RoundedRectangle(cornerRadius: 16).strokeBorder(targeted ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), style: StrokeStyle(lineWidth: 2, dash: [6])))
        .dropDestination(for: URL.self) { urls, _ in
          let pdfs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
          add(pdfs)
          return !pdfs.isEmpty
        } isTargeted: { targeted = $0 }

        VStack(alignment: .leading, spacing: 12) {
          step("text.viewfinder", "Leer", "El texto del PDF, sin IBAN ni DNI")
          step("sparkles", "Extraer", "La IA saca cada concepto e importe")
          step("checkmark.circle", "Comprobar", "Bruto − deducciones = líquido")
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        AILine()
      }
      .padding()
    }
  }

  func step(_ symbol: String, _ title: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
    HStack(spacing: 12) {
      Image(systemName: symbol).foregroundStyle(.tint).frame(width: 28)
      VStack(alignment: .leading) { Text(title).font(.subheadline.weight(.semibold)); Text(text).font(.caption).foregroundStyle(.secondary) }
    }
  }

  var queue: some View {
    List {
      ForEach(uploads.jobs) { JobRow(job: $0) }
      // What the payslips just read need to know, e.g. the ESPP discount (MemoryQuestions.vue in UploadModal).
      if !uploads.busy {
        MemoryQuestions().listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0)).listRowBackground(Color.clear)
      }
    }
    .safeAreaInset(edge: .bottom) {
      VStack(spacing: 8) {
        if uploads.busy {
          Text("Puedes cerrar: sigue en segundo plano.").font(.footnote).foregroundStyle(.secondary)
        } else {
          HStack {
            Button("Subir más") { uploads.clear(); picking = true }
            let failed = uploads.jobs.filter { $0.state == .failed }.count
            if failed > 0 { Button("Reintentar \(failed)") { uploads.retryFailed() } }
            Spacer()
            Button("Hecho") { uploads.clear(); dismiss() }.buttonStyle(.borderedProminent)
          }
        }
      }
      .padding()
      .frame(maxWidth: .infinity)
      .background(.bar)
    }
  }
}

/// Which AI will read them, with a menu to change it.
private struct AILine: View {
  @Environment(AppModel.self) private var model
  @State private var names: [EngineID: String] = [:]
  @State private var current: String?

  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: "cpu").foregroundStyle(.secondary)
      if let current {
        Text(current).font(.subheadline)
      } else {
        Text("Elige una IA en Ajustes para leer tus nóminas. Importar una copia JSON no la necesita.").font(.subheadline).foregroundStyle(.secondary)
      }
      Spacer()
    }
    .padding(12)
    .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 10))
    .task(id: model.ai) {
      let e = await model.router(preferring: nil).engines(for: .payslip).first
      current = e.map { e in
        switch e.id {
        case .appleOnDevice: String(localized: "Apple Intelligence · En tu dispositivo, sin enviar nada")
        case .applePrivateCloud: String(localized: "Apple Intelligence · Con Private Cloud Compute; sin conexión, en tu dispositivo")
        case .server: String(localized: "La IA de tu servidor")
        case .custom: e.displayName
        }
      }
    }
  }
}

private struct JobRow: View {
  let job: UploadJob
  @Environment(AppModel.self) private var model
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { ctx in
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 10) {
          icon
          VStack(alignment: .leading, spacing: 2) {
            Text(job.fileName).lineLimit(1).truncationMode(.middle)
            Text(job.status(ctx.date)).font(.caption).foregroundStyle(.secondary)
          }
          if job.cancellable {
            Spacer()
            Button("Cancelar", systemImage: "xmark.circle.fill") { model.uploads.cancel(job) }
              .labelStyle(.iconOnly).foregroundStyle(.secondary).buttonStyle(.borderless)
          }
        }
        if job.state == .working || job.state == .failed {
          // All four labels where they fit; on a narrow screen only the current one keeps its word.
          ViewThatFits(in: .horizontal) { stages(titles: true); stages(titles: false) }
          if job.state == .working { Text(readingText(job.progress)).font(.caption).foregroundStyle(.secondary) }
        }
        if job.state == .done {
          FlowChips(payslips: job.payslips)
        }
        if let f = job.failure {
          Text(f.message).font(.caption).foregroundStyle(.red)
          if !f.hint.isEmpty { Text(f.hint).font(.caption).foregroundStyle(.secondary) }
          if let answer = f.answer {
            DisclosureGroup("Ver la respuesta de la IA") { Text(answer).font(.caption.monospaced()).textSelection(.enabled) }.font(.caption)
          }
          HStack {
            Button("Reintentar") { model.uploads.retry(job) }
            Menu("Reintentar con…") {
              ForEach(EngineID.allCases, id: \.self) { id in
                Button(id.label) { model.uploads.retry(job, with: id) }
              }
            }
          }
          .buttonStyle(.bordered).controlSize(.small)
        }
      }
      .padding(.vertical, 4)
    }
  }

  func stages(titles: Bool) -> some View {
    HStack(spacing: 6) {
      ForEach(Array(UploadJob.stages.enumerated()), id: \.offset) { i, s in
        let failed = job.state == .failed && i == job.stageIndex
        Label(s.label, systemImage: s.symbol)
          .labelStyle(titles || i == job.stageIndex ? AnyLabelStyle(.titleAndIcon) : AnyLabelStyle(.iconOnly))
          .font(.caption2.weight(.medium))
          .foregroundStyle(failed ? AnyShapeStyle(.red) : i <= job.stageIndex ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
          .symbolEffect(.pulse, isActive: !reduceMotion && job.state == .working && i == job.stageIndex)
      }
    }
    .fixedSize()
  }

  @ViewBuilder var icon: some View {
    switch job.state {
    case .waiting: Image(systemName: "clock").foregroundStyle(.secondary)
    case .working: ProgressView().controlSize(.small)
    case .done: Image(systemName: job.payslips.allSatisfy { $0.status == .ok } ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
      .foregroundStyle(job.payslips.allSatisfy { $0.status == .ok } ? .green : .orange)
    case .skipped: Image(systemName: "minus.circle").foregroundStyle(.secondary)
    case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
    }
  }
}

/// "Marzo 2026 · cuadra" chips that open each payslip.
private struct FlowChips: View {
  let payslips: [Payslip]
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    ScrollView(.horizontal) {
      HStack {
        ForEach(payslips) { p in
          Button(p.status == .ok ? "\(periodName(p)) · cuadra" : "\(periodName(p)) · revisar") { model.open(p); dismiss() }
            .buttonStyle(.bordered).controlSize(.small).tint(p.status == .ok ? .green : .orange)
        }
      }
    }
    .scrollIndicators(.hidden)
  }
}

extension EngineID {
  var label: String {
    switch self {
    case .appleOnDevice: "Apple Intelligence"
    case .applePrivateCloud: "Private Cloud Compute"
    case .server: String(localized: "La IA de tu servidor")
    case .custom: String(localized: "Tu propia IA")
    }
  }
}

#if os(iOS)
/// VisionKit's document camera → one PDF.
struct DocumentScanner: UIViewControllerRepresentable {
  let done: (Data?) -> Void
  func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
    let vc = VNDocumentCameraViewController()
    vc.delegate = context.coordinator
    return vc
  }
  func updateUIViewController(_ vc: VNDocumentCameraViewController, context: Context) {}
  func makeCoordinator() -> Coordinator { Coordinator(done: done) }

  final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
    let done: (Data?) -> Void
    init(done: @escaping (Data?) -> Void) { self.done = done }
    func documentCameraViewControllerDidCancel(_ c: VNDocumentCameraViewController) { done(nil) }
    func documentCameraViewController(_ c: VNDocumentCameraViewController, didFailWithError error: Error) { done(nil) }
    func documentCameraViewController(_ c: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
      let data = NSMutableData()
      UIGraphicsBeginPDFContextToData(data, .zero, nil)
      for i in 0..<scan.pageCount {
        let img = scan.imageOfPage(at: i)
        UIGraphicsBeginPDFPageWithInfo(CGRect(origin: .zero, size: img.size), nil)
        img.draw(at: .zero)
      }
      UIGraphicsEndPDFContext()
      done(data as Data)
    }
  }
}
#endif

/// A label style picked at run time.
struct AnyLabelStyle: LabelStyle {
  let make: (Configuration) -> AnyView
  init(_ style: some LabelStyle) { make = { AnyView(style.makeBody(configuration: $0)) } }
  func makeBody(configuration: Configuration) -> some View { make(configuration) }
}
