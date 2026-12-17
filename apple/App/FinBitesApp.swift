import SwiftUI

/// FinBites on iPhone and iPad. The Mac's app is its own (Mac/FinBitesMacApp.swift), on the same code.
@main
struct FinBitesApp: App {
  @State private var model = AppModel.launched()

  var body: some Scene {
    WindowGroup {
      RootView().appEnvironment(model)
    }
    WindowGroup("Nómina", for: String.self) { $id in
      if let id { PayslipWindow(id: id).appEnvironment(model) }
    }
  }
}
