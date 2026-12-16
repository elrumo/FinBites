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
    #if DEBUG
    // `-FBDemo YES -FBTab nominas -FBPayslip last` opens straight into the demo, on a tab and a payslip, for
    // screenshots and checks (the release's screenshots come from the demo).
    let args = UserDefaults.standard
    if args.bool(forKey: "FBDemo") { model.startDemo(); model.onboarded = true }
    if let tab = args.string(forKey: "FBTab").flatMap(AppTab.init) { model.tab = tab }
    if args.string(forKey: "FBPayslip") == "last" { model.openPayslip = model.list.last?.id }
    #endif
  }

  var body: some Scene {
    WindowGroup {
      RootView()
        .environment(model)
        .environment(\.hideAmounts, model.hideAmounts)
        .preferredColorScheme(model.theme.scheme)
    }
    #if os(macOS)
    .defaultSize(width: 1180, height: 760)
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
