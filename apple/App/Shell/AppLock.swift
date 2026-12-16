import LocalAuthentication
import SwiftUI

/// Privacidad › Bloquear con Face ID: the app asks for Face ID, Touch ID or the device code when it comes back.
enum AppLock {
  /// "Face ID", "Touch ID", "Optic ID", or nil (only the code).
  static var biometry: String? {
    let c = LAContext()
    _ = c.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    return switch c.biometryType {
    case .faceID: "Face ID"
    case .touchID: "Touch ID"
    case .opticID: "Optic ID"
    default: nil
    }
  }

  static var available: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) }

  static func unlock() async -> Bool {
    (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: String(localized: "Desbloquear FinBites"))) ?? false
  }
}

struct LockView: View {
  @Environment(AppModel.self) private var model
  var body: some View {
    VStack(spacing: 16) {
      Image("Logo").resizable().frame(width: 72, height: 72).clipShape(.rect(cornerRadius: 16)).accessibilityHidden(true)
      Text("FinBites está bloqueada").font(.title3.weight(.semibold))
      Button("Desbloquear", systemImage: AppLock.biometry == "Touch ID" ? "touchid" : "faceid") { unlock() }
        .buttonStyle(.borderedProminent)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(.regularMaterial)
    .task { unlock() }
  }

  func unlock() {
    Task { if await AppLock.unlock() { model.locked = false } }
  }
}
