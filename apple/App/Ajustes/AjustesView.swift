import FinanceCore
import FinanceData
import FinanceUI
import SwiftUI

/// A pane of the Mac's Settings window; iPhone and iPad show every part in one form.
enum SettingsPane { case all, general, data, intelligence, privacy }

/// Ajustes (DESIGN.md): Datos, Cuenta (server mode), Inteligencia, Privacidad and General.
struct AjustesView: View {
  var pane = SettingsPane.all
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL
  @State private var confirmErase = false
  @State private var moving = false
  @State private var exporting: ExportFile?
  @State private var ticker = ""
  @State private var categories = false

  var body: some View {
    @Bindable var model = model
    let n = model.store.payslips.count
    Form {
      if shows(.data) {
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
              Label("Dónde se guardan tus datos", systemImage: model.storage == .server ? "server.rack" : "internaldrive")
              Text(model.account.map { $0.base.host() ?? $0.base.absoluteString } ?? String(localized: "En este dispositivo"))
            }
            Button(model.storage == .server ? "Pasar a este dispositivo…" : "Pasar a un servidor…", systemImage: "arrow.left.arrow.right") { moving = true }
            if let last = model.store.lastSync {
              LabeledContent("Última sincronización", value: last.formatted(.relative(presentation: .named)))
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
            Button(model.storage == .server ? "Borrar los datos de este dispositivo" : "Borrar todos mis datos", systemImage: "trash", role: .destructive) {
              confirmErase = true
            }
            .disabled(n == 0)
          }
        } header: {
          Text("Datos")
        }

        Section {
          Button("Tus categorías", systemImage: "tag") { categories = true }
        } footer: {
          Text("Cambia el nombre, el icono o el color de las que has creado, o bórralas.")
        }

        if model.storage == .server, !model.isDemo { CuentaSection() }

        ContactsSection()
      }

      if shows(.intelligence) {
        Section {
          AIChoice()
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        } header: {
          Text("Inteligencia")
        } footer: {
          Text("Lee tus nóminas en PDF y responde en el Asistente.")
        }
      }

      if shows(.privacy) {
        Section("Privacidad") {
          Toggle(isOn: $model.hideAmounts) {
            Text("Ocultar cifras")
            Text("Difumina los importes, para mirar en público")
          }
          Toggle(isOn: $model.aiComponents) {
            Text("Componentes interactivos de la IA")
            Text("Los ejecuta aislados, sin red. Apagados, se ven como código")
          }
          if AppLock.available {
            Toggle(isOn: Binding(get: { model.lockEnabled }, set: { on in
              // Turning it on asks first, so nobody locks themselves out by mistake.
              Task { let ok = on ? await AppLock.unlock() : true; if ok { model.lockEnabled = on } }
            })) {
              Text(lockTitle)
              Text("Al volver a FinBites te lo pide")
            }
          }
        }
      }

      if shows(.general) {
        #if os(iOS)
        Section {
          Button { openURL(URL(string: UIApplication.openSettingsURLString)!) } label: {
            LabeledContent("Idioma", value: language)
          }
          .foregroundStyle(.primary)
        } footer: {
          Text("FinBites usa el idioma de tu dispositivo. Puedes elegir otro solo para FinBites en Ajustes.")
        }
        #endif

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
          Link("El proyecto en GitHub", destination: URL(string: "https://github.com/elrumo/FinBites")!)
          Link("Política de privacidad", destination: URL(string: "https://helpbites.app/legal/pk_3a053991e0197609803e5b62/privacy")!)
          Link("Términos", destination: URL(string: "https://helpbites.app/legal/pk_3a053991e0197609803e5b62/terms")!)
        }
      }
    }
    .formStyle(.grouped)
    .sheet(isPresented: $moving) { MoveSheet(toServer: model.storage == .device) }
    .sheet(isPresented: $categories) { CategoriesSheet() }
    .navigationTitle("Ajustes")
    .toolbar {
      #if os(iOS)
      ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
      #endif
    }
    .onAppear { ticker = model.settings.ticker ?? "" }
    .alert(model.storage == .server ? "¿Borrar los datos de este dispositivo?" : "¿Borrar tus nóminas de todos tus dispositivos?",
           isPresented: $confirmErase) {
      if model.storage == .device {
        Button("Exportar copia") { exporting = ExportFile(data: exportJSON(model.store.payslips), type: .json, name: "nominas.json") }
      }
      Button("Borrar", role: .destructive) { Task { await model.eraseEverything() } }
      Button("Cancelar", role: .cancel) {}
    } message: {
      Text(model.storage == .server
        ? "Se borra la copia de este dispositivo. Tus nóminas siguen en el servidor y vuelven al sincronizar."
        : "Se borran de iCloud y de todos tus dispositivos. No se puede deshacer.")
    }
    .fileExporter(isPresented: Binding(get: { exporting != nil }, set: { if !$0 { exporting = nil } }), document: exporting,
                  contentType: exporting?.type ?? .json, defaultFilename: exporting?.name) { _ in }
  }

  var syncText: String {
    switch model.store.status {
    case .idle: model.storage == .server ? String(localized: "Sincronizado") : "iCloud"
    case .syncing: String(localized: "Sincronizando…")
    case .offline(let pending): pending > 0 ? String(localized: "Sin conexión · \(pending) cambios pendientes") : String(localized: "Sin conexión")
    case .error(let e): e
    case .signedOut: model.storage == .server ? String(localized: "Sesión caducada") : String(localized: "Sin iCloud")
    case .localOnly: String(localized: "Solo en este dispositivo")
    }
  }

  func shows(_ part: SettingsPane) -> Bool { pane == .all || pane == part }

  var lockTitle: LocalizedStringKey { AppLock.biometry.map { "Bloquear con \($0)" } ?? "Bloquear con el código" }

  /// The app's language, named in itself: "Català".
  var language: String {
    let code = Bundle.main.preferredLocalizations.first ?? "es"
    let locale = Locale(identifier: code)
    return locale.localizedString(forLanguageCode: code)?.capitalized(with: locale) ?? code
  }
}
