import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Share sheet → FinBites: up to 20 PDFs or CSVs, each with what it is (a payslip, a bank or card statement, a broker's
/// statement, a work document) and where it goes (an account, or a new one with its bank). It never uses the network:
/// it leaves each file and its choices (ShareManifest) in the App Group's inbox, and the app files them the next time
/// it's open, uploading what needs the server once it answers (UploadQueue.swift). A share extension can't open its
/// app, so it says where they went.
final class ShareViewController: UIViewController {
  override func viewDidLoad() {
    super.viewDidLoad()
    let model = ShareModel(context: ShareContext.load())
    model.finish = { [weak self] saved in
      if saved { self?.extensionContext?.completeRequest(returningItems: nil) } else { self?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled)) }
    }
    let host = UIHostingController(rootView: ShareForm(model: model))
    addChild(host)
    host.view.frame = view.bounds
    host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(host.view)
    host.didMove(toParent: self)
    let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
    Task { await model.load(providers) }
  }
}

@MainActor @Observable
final class ShareModel {
  struct File: Identifiable {
    let id = UUID().uuidString
    let name: String
    /// A copy in the extension's temporary folder.
    let url: URL
    let pdf: Bool
    var kind: ShareManifest.Kind
  }
  static let limit = 20

  let context: ShareContext?
  var files: [File] = []
  var dropped = 0
  var loading = true
  var saved = false
  var error: String?
  /// One kind for every file that can be it; each file can then be changed on its own.
  var kind: ShareManifest.Kind = .payslip {
    didSet { for i in files.indices where allowed(files[i]).contains(kind) { files[i].kind = kind } }
  }
  var account = "new"
  var name = ""
  var institution = ""
  var type = "checking"
  var currency = "EUR"
  var broker = "new"
  var brokerName = ""
  var docKind = "otro"
  @ObservationIgnored var finish: ((Bool) -> Void)?

  init(context: ShareContext?) {
    self.context = context
    account = context?.accounts.first { $0.type != "brokerage" }?.id ?? "new"
    broker = context?.accounts.first { $0.type == "brokerage" }?.id ?? "new"
  }

  /// Without the app's word (it hasn't run since this version), offer everything: the app says if it can't.
  var server: Bool { context?.server ?? true }
  var accounts: [ShareContext.Account] { context?.accounts.filter { $0.type != "brokerage" } ?? [] }
  var brokerages: [ShareContext.Account] { context?.accounts.filter { $0.type == "brokerage" } ?? [] }
  func uses(_ k: ShareManifest.Kind) -> Bool { files.contains { $0.kind == k } }

  /// A PDF can be anything (but a statement or a broker's with no server to read it); a CSV is a statement.
  func allowed(_ f: File) -> [ShareManifest.Kind] {
    f.pdf ? (server ? ShareManifest.Kind.allCases : [.payslip, .workdoc]) : [.statement]
  }
  var kinds: [ShareManifest.Kind] { ShareManifest.Kind.allCases.filter { k in files.contains { allowed($0).contains(k) } } }

  /// A first guess from the file's name; a payslip when it says nothing.
  func guess(_ name: String, pdf: Bool) -> ShareManifest.Kind {
    guard pdf else { return .statement }
    let n = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    if n.contains("nomina") || n.contains("payslip") || n.contains("recibo de salario") { return .payslip }
    if !server { return n.contains("contrato") || n.contains("convenio") ? .workdoc : .payslip }
    let has = { (words: [String]) in words.contains { n.contains($0) } }
    if has(["holding", "broker", "plan", "acciones", "cartera", "portfolio"]) { return .broker }
    if has(["contrato", "convenio", "beneficios"]) { return .workdoc }
    // A bank's or card's statement, or one named by its period ("16_oct_2026_-_15_nov_2026").
    if has(["extracto", "statement", "estado de cuenta", "movimientos", "tarjeta", "_-_", " - "]) { return .statement }
    return .payslip
  }

  func load(_ providers: [NSItemProvider]) async {
    let tmp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    let types: [UTType] = [.pdf, .commaSeparatedText, .tabSeparatedText, .delimitedText]
    for p in providers {
      guard let type = types.first(where: { p.hasItemConformingToTypeIdentifier($0.identifier) }) else { continue }
      guard files.count < Self.limit else { dropped += 1; continue }
      let copy: (String, URL)? = await withCheckedContinuation { done in
        _ = p.loadFileRepresentation(for: type) { url, _, _ in
          guard let url else { return done.resume(returning: nil) }
          let to = tmp.appending(path: UUID().uuidString)
          done.resume(returning: (try? FileManager.default.copyItem(at: url, to: to)) != nil ? (url.lastPathComponent, to) : nil)
        }
      }
      if let (name, url) = copy {
        files.append(File(name: name, url: url, pdf: type == .pdf, kind: guess(name, pdf: type == .pdf)))
      }
    }
    let counts = Dictionary(grouping: files, by: \.kind)
    if let most = counts.max(by: { $0.value.count < $1.value.count })?.key { kind = most; for i in files.indices { files[i].kind = guess(files[i].name, pdf: files[i].pdf) } }
    loading = false
  }

  /// Each file and its manifest into the inbox, the manifest first: a file the app finds is never without its choices.
  func save() {
    guard let inbox = Snapshot.inbox else {
      error = String(localized: "Esta instalación de FinBites no puede recibir archivos: le falta su App Group.")
      return
    }
    do {
      try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
      for f in files {
        var m = ShareManifest(kind: f.kind)
        switch f.kind {
        case .statement:
          m.account = account
          if account == "new" { m.name = name; m.type = type; m.currency = currency; m.institution = institution }
        case .broker:
          m.account = broker
          if broker == "new" { m.name = brokerName }
        case .workdoc: m.docKind = docKind
        case .payslip: break
        }
        let id = UUID().uuidString
        try JSONEncoder().encode(m).write(to: inbox.appending(path: "\(id).share.json"), options: .atomic)
        try FileManager.default.copyItem(at: f.url, to: inbox.appending(path: "\(id)_\(f.name)"))
      }
      saved = true
      Task {
        try? await Task.sleep(for: .seconds(1.4))
        finish?(true)
      }
    } catch {
      self.error = error.localizedDescription
    }
  }
}

struct ShareForm: View {
  @Bindable var model: ShareModel

  var body: some View {
    NavigationStack {
      Group {
        if model.saved {
          ContentUnavailableView {
            Label("Guardado en FinBites", systemImage: "checkmark.circle.fill")
          } description: {
            if model.server { Text("Abre FinBites: los sube en cuanto tenga conexión.") } else { Text("Abre FinBites para leerlos.") }
          }
        } else if model.loading {
          ProgressView()
        } else if model.files.isEmpty {
          ContentUnavailableView("No hay ningún PDF ni CSV que guardar.", systemImage: "doc.questionmark")
        } else {
          form
        }
      }
      .navigationTitle("Guardar en FinBites")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { model.finish?(false) } }
        if !model.saved {
          ToolbarItem(placement: .confirmationAction) {
            Button("Guardar") { model.save() }.disabled(model.loading || model.files.isEmpty)
          }
        }
      }
    }
  }

  var form: some View {
    Form {
      if model.kinds.count > 1 {
        Section {
          Picker("Qué es", selection: $model.kind) {
            ForEach(model.kinds) { Label($0.label, systemImage: $0.icon).tag($0) }
          }
        } footer: {
          if model.files.count > 1 { Text("Para todos; cambia uno en su menú.") }
        }
      }
      Section {
        ForEach($model.files) { $f in
          HStack(spacing: 10) {
            Image(systemName: f.pdf ? "doc.richtext" : "tablecells").foregroundStyle(.secondary)
            Text(verbatim: f.name).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            if model.files.count > 1 && model.allowed(f).count > 1 {
              Menu {
                Picker("Qué es", selection: $f.kind) {
                  ForEach(model.allowed(f)) { Label($0.label, systemImage: $0.icon).tag($0) }
                }
              } label: {
                Image(systemName: f.kind.icon).accessibilityLabel(f.kind.label)
              }
            }
          }
        }
      } header: {
        if model.files.count == 1 { Text("Archivo") } else { Text("\(model.files.count) archivos") }
      } footer: {
        if model.dropped > 0 { Text("Solo se guardan los \(ShareModel.limit) primeros.") }
      }
      if model.uses(.statement) {
        Section {
          Picker("Cuenta", selection: $model.account) {
            Text("Una cuenta nueva").tag("new")
            ForEach(model.accounts) { a in Text(verbatim: a.institution.map { "\(a.name) · \($0)" } ?? a.name).tag(a.id) }
          }
          if model.account == "new" {
            TextField("Nombre", text: $model.name, prompt: Text("Por ejemplo, Tarjeta Renfe"))
            TextField("Banco", text: $model.institution, prompt: Text("Por ejemplo, American Express"))
            Picker("Tipo de cuenta", selection: $model.type) {
              ForEach(ShareManifest.accountTypes, id: \.0) { Text($0.1).tag($0.0) }
            }
            LabeledContent("Divisa") { TextField("Divisa", text: $model.currency).multilineTextAlignment(.trailing).textInputAutocapitalization(.characters) }
          }
        } header: {
          Text("Extracto")
        } footer: {
          Text("Los movimientos que ya estén en la cuenta no se repiten.")
        }
      }
      if model.uses(.broker) {
        Section("Cuenta de inversión") {
          Picker("Cuenta", selection: $model.broker) {
            Text("Una cuenta nueva").tag("new")
            ForEach(model.brokerages) { a in Text(verbatim: a.name).tag(a.id) }
          }
          if model.broker == "new" { TextField("Nombre", text: $model.brokerName, prompt: Text("Por ejemplo, Plan de acciones")) }
        }
      }
      if model.uses(.workdoc) {
        Section("Documento de trabajo") {
          Picker("Tipo de documento", selection: $model.docKind) {
            ForEach(ShareManifest.docKinds, id: \.0) { Text($0.1).tag($0.0) }
          }
        }
      }
      if let error = model.error { Section { Text(error).foregroundStyle(.red) } }
      Section {
      } footer: {
        if model.server {
          Text("Se guardan aquí y FinBites los sube al abrirlo; sin conexión, en cuanto vuelva.")
        } else {
          Text("Se guardan aquí y FinBites los lee al abrirlo, en este dispositivo.")
        }
      }
    }
  }
}
