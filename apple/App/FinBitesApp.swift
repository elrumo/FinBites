import AppIntents
import FinanceUI
import SwiftUI

@main
struct FinBitesApp: App {
  @State private var model: AppModel

  init() {
    let model = AppModel()
    _model = State(initialValue: model)
    AppDependencyManager.shared.add(dependency: model)
  }

  var body: some Scene {
    WindowGroup {
      RootView()
        .environment(model)
        .environment(\.hideAmounts, model.hideAmounts)
        .preferredColorScheme(model.theme.scheme)
    }
    #if os(macOS)
    .commands { AppCommands(model: model) }
    #endif
    WindowGroup("Nómina", for: String.self) { $id in
      if let id {
        PayslipWindow(id: id)
          .environment(model)
          .environment(\.hideAmounts, model.hideAmounts)
          .preferredColorScheme(model.theme.scheme)
      }
    }
    #if os(macOS)
    Settings {
      AjustesView()
        .environment(model)
        .environment(\.hideAmounts, model.hideAmounts)
        .frame(width: 520, height: 560)
        .preferredColorScheme(model.theme.scheme)
    }
    #endif
  }
}
