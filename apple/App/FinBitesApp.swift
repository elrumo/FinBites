import AppIntents
import FinanceCore
import FinanceData
import FinanceUI
import SwiftUI

@main
struct FinBitesApp: App {
  @State private var model: AppModel

  #if os(macOS)
  @NSApplicationDelegateAdaptor private var delegate: AppDelegate
  #endif

  init() {
    let model = AppModel()
    _model = State(initialValue: model)
    AppDependencyManager.shared.add(dependency: model)
    CrashReports.start()
    #if os(macOS)
    AppDelegate.model = model
    #endif
    #if DEBUG
    // `-FBDemo YES -FBTab nominas -FBPayslip last` opens straight into the demo, on a tab and a payslip, for
    // screenshots and checks (the release's screenshots come from the demo).
    let args = UserDefaults.standard
    // `-FBInitCloudKitSchema YES`: every record type and field in CloudKit's development environment, then quit. Run it
    // before deploying the schema to production (DATA_AND_SYNC.md).
    if args.bool(forKey: "FBInitCloudKitSchema") {
      do { try DeviceStore.initializeCloudKitSchema(); print("CloudKit schema initialized") } catch { print("CloudKit schema failed: \(error)") }
      exit(0)
    }
    if args.bool(forKey: "FBDemo") { model.startDemo(); model.onboarded = true }
    if let tab = args.string(forKey: "FBTab").flatMap(AppTab.init) { model.tab = tab }
    if args.string(forKey: "FBPayslip") == "last" { model.openPayslip = model.list.last?.id }
    // `-FBSampleVue YES`: a board with an AI-style Vue widget, to check AIComponentView (data, data.shares, quote, no network).
    if args.bool(forKey: "FBSampleVue") {
      let vue = """
      ```vue
      <template><div class="box"><b>{{ data.payslips.length }} nóminas</b> · {{ last }}<p>{{ price }}</p><p>{{ net }}</p><p>{{ shares }}</p></div></template>
      <script>
      import { ref, computed } from 'vue'
      export default { props: ['data'], setup(props) {
        const price = ref('Consultando IBM…'), net = ref('Probando la red…')
        fetch('https://example.com').then(() => net.value = 'Red ABIERTA', () => net.value = 'Red bloqueada')
        quote('IBM').then(q => price.value = 'IBM: ' + q.eur.toFixed(2) + ' €', e => price.value = 'Sin cotización: ' + e.message)
        const last = computed(() => { const y = props.data.years[props.data.years.length - 1]; return y.year + ': ' + Math.round(y.net) + ' € netos' })
        const shares = computed(() => { const s = props.data.shares, y = s.years[0]; return 'ESPP ' + y.year + ' al ' + s.discount + ' %: ' + Math.round(y.espp) + ' € → ' + Math.round(y.esppMarket) + ' € a mercado, hoy ' + (y.value === null ? '—' : Math.round(y.value) + ' €') })
        return { price, last, net, shares }
      } }
      </script>
      <style>.box{padding:12px;border:1px solid var(--border);border-radius:10px;background:var(--bg-elevated)}b{color:var(--primary)}</style>
      ```
      """
      Task { _ = try? await model.store.save(dashboard: Dashboard(title: "Prueba Vue", widgets: [Widget(title: "Componente", prompt: "", body: vue, wide: true)])) }
    }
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

#if os(macOS)
import AppKit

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
#endif
