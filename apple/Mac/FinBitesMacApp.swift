import AppKit
import FinanceCore
import SwiftUI
import UserNotifications

/// FinBites on the Mac: a native AppKit-backed app (not Catalyst, not the iPad app), on the same model and screens as
/// iPhone and iPad, with the Mac's own window, sidebar, menus and Settings.
@main
struct FinBitesMacApp: App {
  @State private var model: AppModel
  @NSApplicationDelegateAdaptor private var delegate: AppDelegate

  init() {
    let model = AppModel.launched()
    _model = State(initialValue: model)
    AppDelegate.model = model
    UNUserNotificationCenter.current().delegate = ReminderPresenter.shared
    ReminderPresenter.model = model
  }

  var body: some Scene {
    WindowGroup {
      MacRootView().appEnvironment(model)
    }
    .defaultSize(width: 1180, height: 760)
    .commands { AppCommands(model: model) }
    WindowGroup("Nómina", for: String.self) { $id in
      if let id { PayslipWindow(id: id).appEnvironment(model) }
    }
    Settings {
      MacSettings().appEnvironment(model)
    }
  }
}

/// Registers the "Leer nóminas con FinBites" service (NSServices in Info.plist) as soon as the app launches, so it
/// also works when the service is what launches the app.
final class AppDelegate: NSObject, NSApplicationDelegate {
  @MainActor static weak var model: AppModel?

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.servicesProvider = self
    NSUpdateDynamicServices()
  }

  /// The PDFs selected in Finder go into the upload queue, like a drop on the window.
  @MainActor @objc func readPayslips(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
    let urls = pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    let files = urls.filter { $0.pathExtension.lowercased() == "pdf" }.compactMap { url in
      (try? Data(contentsOf: url)).map { (name: url.lastPathComponent, data: $0) }
    }
    guard let model = Self.model, !files.isEmpty else {
      error.pointee = String(localized: "No hay ningún PDF que leer.") as NSString
      return
    }
    model.uploads.add(files)
    model.uploads.showSheet = true
    NSApp.activate()
  }
}

/// The Mac's menus (DESIGN.md, "Mac menus").
struct AppCommands: Commands {
  let model: AppModel
  var payslip: Payslip? { model.openPayslip.flatMap { id in model.store.payslips.first { $0.id == id } } }
  var body: some Commands {
    CommandGroup(replacing: .newItem) {
      Button("Nueva conversación") { model.tab = .asistente; model.newChatRequest += 1 }.keyboardShortcut("n", modifiers: .command)
      Button("Nuevo tablero") { model.tab = .tableros; model.newBoardRequest += 1 }.keyboardShortcut("n", modifiers: [.command, .shift])
      Divider()
      Button("Subir nóminas…") { model.uploads.showSheet = true }.keyboardShortcut("o", modifiers: .command)
      Button("Importar copia JSON…") { model.importingJSON = true }.keyboardShortcut("o", modifiers: [.command, .shift])
      Button("Importar extracto…") { model.adding = .statement(account: nil) }
      Menu("Exportar") {
        Button("CSV (Excel)…") { model.exporting = .csv(model.store.payslips) }
        Button("JSON (copia completa)…") { model.exporting = .json(model.store.payslips) }
      }
      .disabled(model.store.payslips.isEmpty)
    }
    CommandMenu("Nómina") {
      Button("Anterior") { model.stepPayslip(-1) }.keyboardShortcut(.upArrow, modifiers: .command)
      Button("Siguiente") { model.stepPayslip(1) }.keyboardShortcut(.downArrow, modifiers: .command)
      Divider()
      Button("Releer") { model.rereadRequest += 1 }.keyboardShortcut("r", modifiers: .command).disabled(payslip?.hasPdf != true)
      Button("Mostrar PDF") { model.pdfRequest += 1 }.keyboardShortcut("y", modifiers: .command).disabled(payslip?.hasPdf != true)
    }
    CommandGroup(after: .sidebar) {
      Button(model.hideAmounts ? "Mostrar cifras" : "Ocultar cifras") { model.hideAmounts.toggle() }
        .keyboardShortcut("h", modifiers: [.command, .shift])
      Button("Ejercicio anterior") { model.step(year: -1) }.keyboardShortcut("[", modifiers: .command)
      Button("Ejercicio siguiente") { model.step(year: 1) }.keyboardShortcut("]", modifiers: .command)
      Divider()
      Button("Sincronizar ahora") { Task { await model.store.refresh() } }.keyboardShortcut("r", modifiers: [.command, .shift])
    }
    // Ir: every section of the sidebar, in its order; the five of iPhone's tab bar keep ⌘1…⌘5.
    CommandMenu("Ir") {
      ForEach(MacSection.all, id: \.tab) { s in
        if let key = s.key {
          Button { model.tab = s.tab } label: { Text(s.title) }.keyboardShortcut(key, modifiers: .command)
        } else {
          Button { model.tab = s.tab } label: { Text(s.title) }
        }
      }
    }
  }
}
