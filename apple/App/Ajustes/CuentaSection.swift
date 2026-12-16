import FinanceServer
import SwiftUI

/// Ajustes › Cuenta (server mode): who is signed in where, the password, signing out and deleting the account.
struct CuentaSection: View {
  @Environment(AppModel.self) private var model
  @State private var changing = false
  @State private var deleting = false

  var body: some View {
    if let a = model.account {
      Section("Cuenta") {
        LabeledContent("Nombre", value: a.user.name.isEmpty ? "—" : a.user.name)
        LabeledContent("Email", value: a.user.email)
        LabeledContent("Servidor", value: a.base.absoluteString)
        Button("Cambiar contraseña", systemImage: "key") { changing = true }
        Button("Cerrar sesión", systemImage: "rectangle.portrait.and.arrow.right") { Task { await model.signOut() } }
        Button("Eliminar cuenta", systemImage: "person.crop.circle.badge.xmark", role: .destructive) { deleting = true }
          .foregroundStyle(.red)
      }
      .sheet(isPresented: $changing) { PasswordSheet() }
      .sheet(isPresented: $deleting) { DeleteAccountSheet() }
    }
  }
}

private struct PasswordSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var current = ""
  @State private var next = ""
  @State private var error: String?
  @State private var busy = false

  var body: some View {
    NavigationStack {
      Form {
        Section {
          SecureField("Contraseña actual", text: $current).textContentType(.password)
          SecureField("Nueva contraseña", text: $next, prompt: Text("Mínimo 8 caracteres")).textContentType(.newPassword)
        } footer: {
          Text("Se cerrarán tus otras sesiones.")
        }
        if let error { Text(error).foregroundStyle(.red) }
      }
      .formStyle(.grouped)
      .navigationTitle("Cambiar contraseña")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Guardar") {
            busy = true
            Task {
              defer { busy = false }
              do {
                try await model.changePassword(current: current, next: next)
                model.toast = Toast(text: String(localized: "Contraseña cambiada"))
                dismiss()
              } catch { self.error = (error as? APIError)?.message ?? error.localizedDescription }
            }
          }
          .disabled(current.isEmpty || next.count < 8 || busy)
        }
      }
    }
    .macSheet(width: 380, height: 300)
  }
}

/// App Store guideline 5.1.1(v): the password again, then a destructive confirmation that says what goes.
private struct DeleteAccountSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var password = ""
  @State private var confirm = false
  @State private var error: String?
  @State private var busy = false

  var body: some View {
    NavigationStack {
      Form {
        Section {
          SecureField("Contraseña", text: $password).textContentType(.password)
        } footer: {
          Text("Se borran del servidor todas tus nóminas y sus PDF, tus conversaciones, tableros y datos de la renta, tus tarjetas y memorias, y tus sesiones. No se puede deshacer.")
        }
        if let error { Text(error).foregroundStyle(.red) }
      }
      .formStyle(.grouped)
      .navigationTitle("Eliminar cuenta")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
        ToolbarItem(placement: .destructiveAction) {
          Button("Eliminar", role: .destructive) { confirm = true }.disabled(password.isEmpty || busy)
        }
      }
      .alert("¿Eliminar tu cuenta y todos tus datos?", isPresented: $confirm) {
        Button("Eliminar cuenta", role: .destructive) {
          busy = true
          Task {
            defer { busy = false }
            do {
              try await model.deleteAccount(password: password)
              dismiss()
            } catch { self.error = (error as? APIError)?.message ?? error.localizedDescription }
          }
        }
        Button("Cancelar", role: .cancel) {}
      } message: {
        Text("Tus nóminas, PDF, conversaciones, tableros, datos de la renta, tarjetas y memorias se borran del servidor para siempre.")
      }
    }
    .macSheet(width: 380, height: 300)
  }
}
