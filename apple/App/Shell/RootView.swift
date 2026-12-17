import FinanceCore
import FinanceUI
import SwiftUI
import UniformTypeIdentifiers

/// The navigation (DESIGN.md, "Navigation"): a tab bar on iPhone, a sidebar on iPad and Mac.
struct RootView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.scenePhase) private var phase
  @Environment(\.openURL) private var openURL
  #if os(iOS)
  @Environment(\.horizontalSizeClass) private var sizeClass
  #endif

  var compact: Bool {
    #if os(iOS)
    sizeClass == .compact
    #else
    false
    #endif
  }

  /// ```vue fences run in AIComponentView unless Ajustes turns them off.
  var vueRenderer: (@MainActor (String, Bool) -> AnyView)? {
    guard model.aiComponents else { return nil }
    return { code, streaming in AnyView(AIComponentView(code: code, streaming: streaming)) }
  }

  var body: some View {
    @Bindable var model = model
    // iPhone's tab bar: Inicio · Movimientos · Análisis · Sueldo · Asistente; the rest are pushed from them
    // (AppTab.phoneHome).
    TabView(selection: $model.tab) {
      TabSection("Tu dinero") {
        Tab("Inicio", systemImage: "house", value: AppTab.inicio) { InicioView() }
        if !compact {
          Tab("Cuentas", systemImage: "wallet.bifold", value: AppTab.cuentas) { CuentasView() }
        }
        Tab("Movimientos", systemImage: "arrow.left.arrow.right", value: AppTab.movimientos) { MovimientosView() }
        Tab("Análisis", systemImage: "chart.bar", value: AppTab.analisis) { AnalisisView() }
        if !compact {
          Tab("Inversiones", systemImage: "chart.xyaxis.line", value: AppTab.inversiones) { InversionesView() }
        }
      }
      TabSection("Sueldo e impuestos") {
        Tab("Sueldo", systemImage: "banknote", value: AppTab.sueldo) { SueldoView() }
        if !compact {
          Tab("Nóminas", systemImage: "doc.text", value: AppTab.nominas) { NominasView() }
          Tab("Desglose", systemImage: "list.bullet.rectangle", value: AppTab.desglose) { DesgloseView() }
          Tab("Renta", systemImage: "building.columns", value: AppTab.renta) { RentaView() }
        }
      }
      TabSection("Con IA") {
        Tab("Asistente", systemImage: "sparkles", value: AppTab.asistente) { AsistenteView() }
        if !compact {
          Tab("Tableros", systemImage: "square.grid.2x2", value: AppTab.tableros) { TablerosView() }
        }
      }
      // A compact tab bar holds five tabs, search included: on iPhone, Nóminas' own search field stands in.
      if !compact {
        Tab(value: AppTab.buscar, role: .search) { BuscarView() }
      }
    }
    .tabViewStyle(.sidebarAdaptable)
    #if os(iOS)
    .tabBarMinimizeBehavior(.onScrollDown)
    .tabViewSidebarBottomBar { AccountButton(titled: true) }
    .environment(\.isCompact, compact)
    .sheet(isPresented: $model.showSettings) { NavigationStack { AjustesView() } }
    #endif
    .onChange(of: compact, initial: true) { _, c in model.compact = c }
    .sheet(item: $model.adding) { sheet in
      switch sheet {
      case .statement(let account, let preset): ImportSheet(account: account, preset: preset)
      case .bank: BankPicker { openURL($0) }
      case .account: AccountEditor(account: nil)
      }
    }
    .overlay(alignment: .top) { ToastBanner() }
    .modifier(Onboarding(show: !model.onboarded))
    .sheet(isPresented: Binding(get: { model.uploads.showSheet && model.onboarded }, set: { model.uploads.showSheet = $0 })) { UploadSheet() }
    #if os(iOS)
    .tabViewBottomAccessory(isEnabled: model.uploads.busy) { UploadAccessory() }
    #endif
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
    .onChange(of: model.shareContext, initial: true) { _, c in ShareContext.save(c) }
    .environment(\.vueRenderer, vueRenderer)
    .task(id: model.isDemo ? [] : model.store.payslips.map(\.id)) { await model.indexPayslips() }
  }
}

/// Onboarding over everything: full screen on iPhone, a sheet on iPad and Mac.
private struct Onboarding: ViewModifier {
  let show: Bool
  @Environment(AppModel.self) private var model
  #if os(iOS)
  @Environment(\.horizontalSizeClass) private var sizeClass
  #endif

  func body(content: Content) -> some View {
    let binding = Binding(get: { show }, set: { if !$0 { model.onboarded = true } })
    #if os(iOS)
    if sizeClass == .compact {
      content.fullScreenCover(isPresented: binding) { OnboardingView() }
    } else {
      content.sheet(isPresented: binding) { OnboardingView().frame(minWidth: 520, minHeight: 640) }
    }
    #else
    content.sheet(isPresented: binding) { OnboardingView().frame(width: 560, height: 680) }
    #endif
  }
}

extension EnvironmentValues {
  /// iPhone-sized: lists instead of tables, pushed detail instead of an inspector.
  @Entry var isCompact = false
}

/// A screen with payslip data: its title and context, the year, the privacy switch and adding payslips.
/// `title` and `subtitle` are already in the person's language (String(localized:)).
struct DataScreen: ViewModifier {
  let title: String
  let subtitle: String
  @Environment(AppModel.self) private var model
  @Environment(\.isCompact) private var compact

  func body(content: Content) -> some View {
    @Bindable var model = model
    content
      .navigationTitle(title)
      .navigationSubtitle(subtitle)
      .toolbar {
        ToolbarItemGroup(placement: .primaryAction) {
          YearMenu()
          Toggle(isOn: $model.hideAmounts) {
            Label("Ocultar cifras", systemImage: model.hideAmounts ? "eye.slash" : "eye")
          }
          .help("Ocultar cifras")
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) { AddMenu() }
        if model.isDemo {
          ToolbarItem(placement: .navigation) { DemoMenu() }
        }
      }
      .refreshable { await model.store.refresh() }
  }
}

extension View {
  func dataScreen(_ title: String, subtitle: String = "") -> some View { modifier(DataScreen(title: title, subtitle: subtitle)) }
}

/// "2026 ⌄": the year shared by Sueldo, Nóminas, Desglose and Renta.
struct YearMenu: View {
  @Environment(AppModel.self) private var model
  var body: some View {
    if let year = model.year {
      Menu {
        Picker("Ejercicio", selection: Binding(get: { year }, set: { model.year = $0 })) {
          ForEach(model.years, id: \.self) { Text(verbatim: String($0)).tag($0) }
        }
        .pickerStyle(.inline)
      } label: {
        Text(verbatim: String(year)).monospacedDigit()
      }
      .accessibilityLabel("Ejercicio \(String(year))")
      .help("Ejercicio")
    }
  }
}

/// iPhone: Ajustes as a sheet, like the App Store's account button; iPad: the same at the foot of the sidebar.
/// A dot in demo mode.
struct AccountButton: View {
  var titled = false
  @Environment(AppModel.self) private var model
  var body: some View {
    Button { model.showSettings = true } label: {
      Label("Ajustes", systemImage: "person.crop.circle")
        .labelStyle(titled ? AnyLabelStyle(.titleAndIcon) : AnyLabelStyle(.iconOnly))
        .overlay(alignment: .topTrailing) {
          if model.isDemo && !titled { Circle().fill(.orange).frame(width: 8, height: 8).offset(x: 2, y: -2) }
        }
    }
  }
}

/// iPhone: the account button at the top trailing corner of a tab (Inicio has it leading).
private struct AccountToolbar: ViewModifier {
  @Environment(\.isCompact) private var compact
  func body(content: Content) -> some View {
    content.toolbar {
      #if os(iOS)
      // Its own glass, in the trailing group with the screen's items.
      if compact {
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) { AccountButton() }
      }
      #endif
    }
  }
}

extension View {
  func accountButton() -> some View { modifier(AccountToolbar()) }
}

/// «Añadir» (DESIGN.md, "Adding things"): payslips, a statement, a bank (when the server can) or an account.
struct AddMenu: View {
  @Environment(AppModel.self) private var model
  var body: some View {
    Menu {
      Button("Subir nóminas", systemImage: "doc.badge.plus") { model.uploads.showSheet = true }
        .keyboardShortcut("o", modifiers: .command)
      Button("Importar extracto", systemImage: "square.and.arrow.down") { model.adding = .statement(account: nil) }
      if model.canConnectBank {
        Button("Conectar un banco", systemImage: "building.columns") { model.adding = .bank }
      }
      Button("Añadir una cuenta", systemImage: "wallet.bifold") { model.adding = .account }
    } label: {
      Label("Añadir", systemImage: "plus")
    }
    .help("Añadir")
  }
}

/// A tab's own stack. On iPhone the sections under it are pushed onto it (`AppModel.pushed`), by a link or from
/// anywhere through `model.tab`.
struct TabStack<Content: View>: View {
  let tab: AppTab
  @ViewBuilder let content: Content
  @Environment(AppModel.self) private var model

  var body: some View {
    NavigationStack(path: Binding(get: { model.pushed[tab] ?? [] }, set: { model.pushed[tab] = $0 })) {
      content.navigationDestination(for: AppTab.self) { page in
        switch page {
        case .cuentas: CuentasView(embedded: true)
        case .inversiones: InversionesView(embedded: true)
        case .nominas: NominasView(embedded: true)
        case .desglose: DesgloseView(embedded: true)
        case .renta: RentaView(embedded: true)
        case .tableros: TablerosView(embedded: true)
        default: EmptyView()
        }
      }
    }
  }
}

/// Every data screen before the first payslip (NoData.vue).
struct NoDataView: View {
  @Environment(AppModel.self) private var model
  static let steps: [(String, LocalizedStringResource, LocalizedStringResource)] = [
    ("doc.badge.arrow.up", "Sube tus nóminas", "Los PDF que te da tu empresa, todos a la vez. O una copia JSON."),
    ("text.viewfinder", "La IA las lee", "Saca cada concepto e importe, sin tu IBAN ni tu DNI, y comprueba que cuadra."),
    ("chart.bar.xaxis", "Entiende tu dinero", "A dónde va tu bruto, cómo cambia cada año y cuánto te devolverá la renta."),
  ]

  var body: some View {
    ScrollView {
      VStack(spacing: 24) {
        ContentUnavailableView {
          Label("Entiende a dónde va cada euro de tu sueldo", systemImage: "doc.text.magnifyingglass")
        } description: {
          Text("Sube tus nóminas en PDF y FinBites te enseña tu sueldo, tus impuestos y tu renta, mes a mes y año a año.")
        } actions: {
          Button("Subir nóminas") { model.uploads.showSheet = true }.buttonStyle(.borderedProminent)
          Button("Ver una demo") { model.startDemo() }
        }
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 16) {
          ForEach(Array(Self.steps.enumerated()), id: \.offset) { i, s in
            GridRow(alignment: .top) {
              Image(systemName: s.0)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 40, height: 40)
                .background(.tint.opacity(0.1), in: .rect(cornerRadius: 10))
              VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(i + 1). \(String(localized: s.1))").font(.subheadline.weight(.semibold))
                Text(s.2).font(.subheadline).foregroundStyle(.secondary)
              }
            }
          }
        }
        .padding()
        .frame(maxWidth: 520)
      }
      .frame(maxWidth: .infinity)
    }
  }
}

/// Under the tab bar while PDFs are read: "Leyendo nóminas 2/5", tap to open the queue.
struct UploadAccessory: View {
  @Environment(AppModel.self) private var model
  var body: some View {
    Button { model.uploads.showSheet = true } label: {
      HStack {
        ProgressView().controlSize(.small)
        Text("Leyendo nóminas \(model.uploads.finished)/\(model.uploads.jobs.count)").font(.subheadline.weight(.medium))
      }
      .padding(.horizontal)
    }
    .buttonStyle(.plain)
  }
}

/// A short banner at the top: success, or an error in red. Gone after 3 s.
struct ToastBanner: View {
  @Environment(AppModel.self) private var model
  var body: some View {
    if let t = model.toast {
      Label(t.text, systemImage: t.isError ? "exclamationmark.circle" : "checkmark")
        .font(.subheadline.weight(.medium))
        .foregroundStyle(t.isError ? .white : .primary)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(t.isError ? AnyShapeStyle(.red) : AnyShapeStyle(.regularMaterial), in: .capsule)
        .shadow(radius: 8, y: 2)
        .padding(.top, 8)
        .transition(.move(edge: .top).combined(with: .opacity))
        .sensoryFeedback(t.isError ? .error : .success, trigger: t)
        .task(id: t) {
          try? await Task.sleep(for: .seconds(3))
          withAnimation { model.toast = nil }
        }
        .onTapGesture { withAnimation { model.toast = nil } }
    }
  }
}

/// "Demo" in the toolbar while the demo data is showing, with the way out.
struct DemoMenu: View {
  @Environment(AppModel.self) private var model
  var body: some View {
    Menu {
      Button("Salir de la demo", systemImage: "xmark") { model.stopDemo() }
    } label: {
      Label("Demo", systemImage: "flask").labelStyle(.titleAndIcon)
    }
    .tint(.orange)
    .help("Estás en la demo")
  }
}

/// What the app switcher shows: no amounts.
struct PrivacyCover: View {
  var body: some View {
    ZStack {
      Rectangle().fill(.ultraThinMaterial)
      Image(systemName: "eurosign.circle.fill").font(.system(size: 56)).foregroundStyle(.tint)
    }
    .ignoresSafeArea()
  }
}

/// A section title and its hint, like the web's card headers.
/// Both already in the person's language (String(localized:)).
struct SectionHeader: View {
  let title: String
  var hint: String?
  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(title).font(.headline)
      if let hint { Text(hint).font(.footnote).foregroundStyle(.secondary) }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

#if os(macOS)
/// The Mac's menus (DESIGN.md, "Mac menus"): the ones that exist so far.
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
      Button("Inicio") { model.tab = .inicio }.keyboardShortcut("1", modifiers: .command)
      Button("Movimientos") { model.tab = .movimientos }.keyboardShortcut("2", modifiers: .command)
      Button("Análisis") { model.tab = .analisis }.keyboardShortcut("3", modifiers: .command)
      Button("Sueldo") { model.tab = .sueldo }.keyboardShortcut("4", modifiers: .command)
      Button("Asistente") { model.tab = .asistente }.keyboardShortcut("5", modifiers: .command)
    }
  }
}
#endif
