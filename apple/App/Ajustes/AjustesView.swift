import FinanceCore
import FinanceData
import FinanceUI
import SwiftUI

/// Ajustes (DESIGN.md): Datos, Privacidad and General for now; Inteligencia and Cuenta arrive with M4 and M3.
struct AjustesView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var confirmErase = false
  @State private var exporting: ExportFile?
  @State private var ticker = ""

  var body: some View {
    @Bindable var model = model
    let n = model.store.payslips.count
    Form {
      Section {
        if model.isDemo {
          LabeledContent {
            Button("Salir de la demo") { model.stopDemo() }
          } label: {
            Text("Estás en la demo")
            Text("\(n) nóminas de ejemplo. Las tuyas siguen guardadas y vuelven al salir; lo que subas en la demo se borra con ella.")
          }
        } else {
          LabeledContent {
            Text(syncText)
          } label: {
            Label("Dónde se guardan tus datos", systemImage: "internaldrive")
            Text("En este dispositivo")
          }
          if let last = model.store.lastSync {
            LabeledContent("Última sincronización", value: last.formatted(.relative(presentation: .named).locale(Locale(identifier: "es_ES"))))
          }
          Button("Sincronizar ahora", systemImage: "arrow.clockwise") { Task { await model.store.refresh() } }
          LabeledContent("Nóminas", value: "\(n)")
          Button("Ver demo", systemImage: "flask") { model.startDemo() }
        }
        Button("Exportar copia", systemImage: "curlybraces") {
          exporting = ExportFile(data: exportJSON(model.store.payslips), type: .json, name: "nominas.json")
        }
        .disabled(n == 0)
        Button("Exportar CSV", systemImage: "tablecells") {
          exporting = ExportFile(data: exportCSV(model.store.payslips), type: .commaSeparatedText, name: "nominas.csv")
        }
        .disabled(n == 0)
        if !model.isDemo {
          Button("Borrar todos mis datos", systemImage: "trash", role: .destructive) { confirmErase = true }
            .disabled(n == 0)
        }
      } header: {
        Text("Datos")
      }

      Section("Privacidad") {
        Toggle(isOn: $model.hideAmounts) {
          Text("Ocultar cifras")
          Text("Difumina los importes, para mirar en público")
        }
      }

      Section("General") {
        Picker("Apariencia", selection: $model.theme) {
          ForEach(Theme.allCases) { Text($0.label).tag($0) }
        }
        TextField("Ticker de tu empresa", text: $ticker, prompt: Text("p. ej. IBM"))
          .autocorrectionDisabled()
          #if os(iOS)
          .textInputAutocapitalization(.characters)
          #endif
          .onSubmit {
            let t = ticker.trimmingCharacters(in: .whitespaces).uppercased()
            ticker = t
            model.settings.ticker = t.isEmpty ? nil : t
          }
        LabeledContent("Versión", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
        Link("El proyecto en GitHub", destination: URL(string: "https://github.com/elrumo/finance-bites")!)
      }
    }
    .formStyle(.grouped)
    .navigationTitle("Ajustes")
    .toolbar {
      #if os(iOS)
      ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
      #endif
    }
    .onAppear { ticker = model.settings.ticker ?? "" }
    .confirmationDialog("¿Borrar las \(n) nóminas y sus PDF? No se puede deshacer.", isPresented: $confirmErase, titleVisibility: .visible) {
      Button("Borrar", role: .destructive) {
        Task { await model.run("Datos borrados") { try await model.store.eraseAll() } }
      }
    }
    .fileExporter(isPresented: Binding(get: { exporting != nil }, set: { if !$0 { exporting = nil } }), document: exporting,
                  contentType: exporting?.type ?? .json, defaultFilename: exporting?.name) { _ in }
  }

  var syncText: String {
    switch model.store.status {
    case .idle: "iCloud"
    case .syncing: "Sincronizando…"
    case .offline(let pending): pending > 0 ? "Sin conexión · \(pending) cambios pendientes" : "Sin conexión"
    case .error(let e): e
    case .signedOut: "Sin iCloud"
    case .localOnly: "Solo en este dispositivo"
    }
  }
}
