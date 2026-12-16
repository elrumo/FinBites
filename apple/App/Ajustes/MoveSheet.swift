import FinanceServer
import SwiftUI

/// Ajustes › Datos › Cambiar…: the move to a server, or back to this device (DATA_AND_SYNC.md, "Moving between modes").
struct MoveSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var started = false
  @State private var error: String?
  @State private var askErase = false
  let toServer: Bool

  var body: some View {
    NavigationStack {
      Group {
        if let m = model.move {
          VStack(spacing: 16) {
            ProgressView(value: Double(m.done), total: Double(max(m.total, 1)))
            Text("Copiando \(m.done) de \(nominas(m.total))…").foregroundStyle(.secondary)
          }
          .padding(32)
        } else if let error {
          ContentUnavailableView("No se pudo copiar", systemImage: "exclamationmark.triangle", description: Text(error))
        } else if toServer {
          ServerStep(done: { _ in }) { client, user in await run { try await model.moveToServer(client, user: user) } }
        } else {
          VStack(alignment: .leading, spacing: 16) {
            Text("Copia tus nóminas, sus PDF, tu renta y tus tarjetas de \(model.account?.base.host() ?? String(localized: "tu servidor")) a este dispositivo. Se guardarán en tu iCloud.")
            Text("Tu cuenta del servidor sigue ahí: podrás cerrar sesión o eliminarla después.").foregroundStyle(.secondary)
            Button("Copiar a este dispositivo") { Task { await run { try await model.moveToDevice() } } }
              .buttonStyle(.borderedProminent).disabled(started)
          }
          .padding()
          .frame(maxHeight: .infinity, alignment: .top)
        }
      }
      .navigationTitle(toServer ? "Pasar a un servidor" : "Pasar a este dispositivo")
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() }.disabled(model.move != nil) }
      }
    }
    .interactiveDismissDisabled(model.move != nil)
    .alert("¿Borrar la copia de iCloud?", isPresented: $askErase) {
      Button("Mantenerla", role: .cancel) { dismiss() }
      Button("Borrar", role: .destructive) {
        Task { await model.run(String(localized: "Copia de iCloud borrada")) { try await model.device().eraseAll() }; dismiss() }
      }
    } message: {
      Text("Tus nóminas ya están en el servidor. Si la mantienes, seguirá en tus dispositivos por si vuelves.")
    }
    .macSheet(width: 440, height: 420)
  }

  func run(_ action: () async throws -> Void) async {
    started = true
    do {
      try await action()
      model.toast = Toast(text: toServer ? String(localized: "Tus datos están en el servidor") : String(localized: "Tus datos están en este dispositivo"))
      if toServer { askErase = true } else { dismiss() }
    } catch {
      self.error = (error as? APIError)?.message ?? error.localizedDescription
    }
  }
}
