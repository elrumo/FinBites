import AppIntents
import FinanceCore
import FinanceData
import FinanceUI
import SwiftUI
import UniformTypeIdentifiers

extension AppModel {
  /// The model both apps (FinBitesApp on iPhone and iPad, FinBitesMacApp on the Mac) start with: their intents' dependency,
  /// crash reports, and in Debug the launch arguments.
  static func launched() -> AppModel {
    let model = AppModel()
    AppDependencyManager.shared.add(dependency: model)
    CrashReports.start()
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
    // `-FBTxn first`: Movimientos with its newest movement open (once the demo has loaded).
    if args.string(forKey: "FBTxn") == "first" {
      Task { try? await Task.sleep(for: .seconds(1)); model.focusTxn = model.countedTransactions.first?.id }
    }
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
    return model
  }
}

extension View {
  /// What every window's content gets from the app: the model, the privacy switch and the appearance.
  func appEnvironment(_ model: AppModel) -> some View {
    environment(model)
      .environment(\.hideAmounts, model.hideAmounts)
      .preferredColorScheme(model.theme.scheme)
  }
}

/// What the main window carries whatever its navigation (RootView's tabs on iPhone and iPad, MacRootView's sidebar on
/// the Mac): «Añadir»'s sheets, onboarding, the upload queue, import and export, dropped PDFs, the toast, the lock,
/// and the syncs and snapshots that follow the data.
struct AppChrome: ViewModifier {
  @Environment(AppModel.self) private var model
  @Environment(\.scenePhase) private var phase
  @Environment(\.openURL) private var openURL

  /// ```vue fences run in AIComponentView unless Ajustes turns them off.
  var vueRenderer: (@MainActor (String, Bool) -> AnyView)? {
    guard model.aiComponents else { return nil }
    return { code, streaming in AnyView(AIComponentView(code: code, streaming: streaming)) }
  }

  func body(content: Content) -> some View {
    @Bindable var model = model
    content
      .sheet(item: $model.adding) { sheet in
        switch sheet {
        case .statement(let account, let preset): ImportSheet(account: account, preset: preset)
        case .bank: BankPicker { openURL($0) }
        case .account: AccountEditor(account: nil)
        }
      }
      #if os(iOS)
      .sheet(item: Binding(get: { model.openAccount.map(OpenAccount.init) }, set: { model.openAccount = $0?.id })) { AccountDetail(id: $0.id) }
      #endif
      .overlay(alignment: .top) { VStack(spacing: 8) { ToastBanner(); SimilarBanner() } }
      .sheet(isPresented: $model.similarOpen) { if let o = model.similar { SimilarSheet(offer: o) } }
      .modifier(Onboarding(show: !model.onboarded))
      .sheet(isPresented: Binding(get: { model.uploads.showSheet && model.onboarded }, set: { model.uploads.showSheet = $0 })) { UploadSheet() }
      .onChange(of: model.uploads.finishedBanner) { _, text in
        if let text { model.toast = Toast(text: text); model.uploads.finishedBanner = nil }
      }
      .task(id: model.account) { await model.loadServerInfo(); await model.loadBankLive() }
      .fileImporter(isPresented: $model.importingJSON, allowedContentTypes: [.json]) { result in
        if case .success(let url) = result { Task { await model.importJSON(url) } }
      }
      .fileExporter(isPresented: Binding(get: { model.exporting != nil }, set: { if !$0 { model.exporting = nil } }), document: model.exporting,
                    contentType: model.exporting?.type ?? .json, defaultFilename: model.exporting?.name) { result in
        if case .failure(let e) = result { model.toast = Toast(text: e.localizedDescription, isError: true) }
      }
      .dropDestination(for: URL.self) { urls, _ in
        let pdfs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
        guard !pdfs.isEmpty else { return false }
        model.uploads.add(pdfs.compactMap { url in
          let ok = url.startAccessingSecurityScopedResource()
          defer { if ok { url.stopAccessingSecurityScopedResource() } }
          return (try? Data(contentsOf: url)).map { (url.lastPathComponent, $0) }
        })
        model.uploads.showSheet = true
        return true
      }
      .sheet(isPresented: Binding(get: { model.needsSignIn && model.onboarded }, set: { model.needsSignIn = $0 })) { SignInAgainSheet() }
      // Amounts never show in the app switcher.
      .overlay { if phase != .active { PrivacyCover() } }
      .overlay { if model.locked { LockView() } }
      .onChange(of: phase) { _, now in if now == .background && model.lockEnabled { model.locked = true } }
      .task(id: model.settings.ticker) { await model.loadQuote() }
      .onChange(of: phase, initial: true) { _, p in
        if p == .active {
          Task { await model.store.refresh(); await model.loadBankLive() }
          if model.onboarded { model.takeInbox() }
        }
      }
      .onChange(of: model.snapshot, initial: true) { _, s in model.publish(s) }
      .modifier(ReminderScheduler())
      .onChange(of: model.shareContext, initial: true) { _, c in ShareContext.save(c) }
      .environment(\.vueRenderer, vueRenderer)
      .task(id: model.isDemo ? [] : model.store.payslips.map(\.id)) { await model.indexPayslips() }
  }
}
