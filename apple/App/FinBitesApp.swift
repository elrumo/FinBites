import SwiftUI
import UserNotifications

/// FinBites on iPhone and iPad. The Mac's app is its own (Mac/FinBitesMacApp.swift), on the same code.
@main
struct FinBitesApp: App {
  @State private var model: AppModel

  init() {
    let model = AppModel.launched()
    _model = State(initialValue: model)
    UNUserNotificationCenter.current().delegate = ReminderPresenter.shared
    ReminderPresenter.model = model
  }

  var body: some Scene {
    WindowGroup {
      RootView().appEnvironment(model)
    }
    WindowGroup("Nómina", for: String.self) { $id in
      if let id { PayslipWindow(id: id).appEnvironment(model) }
    }
  }
}
