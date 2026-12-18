import FinanceCore
import FinanceUI
import SwiftUI
import UniformTypeIdentifiers

/// The navigation on iPhone and iPad (DESIGN.md, "Navigation"): a tab bar on iPhone, a sidebar on iPad. The Mac has
/// its own (MacRootView).
struct RootView: View {
  @Environment(AppModel.self) private var model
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
    .tabViewBottomAccessory(isEnabled: model.uploads.busy) { UploadAccessory() }
    #endif
    .onChange(of: compact, initial: true) { _, c in model.compact = c }
    .modifier(AppChrome())
  }
}

/// Onboarding over everything: full screen on iPhone, a sheet on iPad and Mac.
struct Onboarding: ViewModifier {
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
  /// The section a screen belongs to, on the Mac, which keeps every section it has opened, hidden (MacRootView): a hidden
  /// one adds nothing to the window's toolbar and loads nothing until it shows again. It never changes for a screen:
  /// a value that did would make SwiftUI resolve every text of both screens again on each switch.
  @Entry var section: AppTab?
}

extension AppModel {
  /// Whether the screen of `section` shows: always, outside the Mac's sections.
  func shows(_ section: AppTab?) -> Bool { section.map { $0 == tab } ?? true }
}

extension View {
  /// `.toolbar` for a section's screen: on the Mac its items hide while the section is hidden.
  func sectionToolbar<C: ToolbarContent>(@ToolbarContentBuilder _ content: () -> C) -> some View {
    modifier(SectionToolbar(items: content()))
  }

  /// `.task(id:)` that also runs each time the section shows again (on iPhone and iPad, each time it appears).
  func sectionTask<ID: Equatable>(id: ID, _ action: @escaping @MainActor () async -> Void) -> some View {
    modifier(SectionTask(id: id, action: action))
  }

  func sectionTask(_ action: @escaping @MainActor () async -> Void) -> some View { sectionTask(id: true, action) }

  /// `.navigationTitle` and `.navigationSubtitle` for a section's screen and the pages it opens: on the Mac only while
  /// the section shows, or the window would take a hidden section's title.
  func sectionTitle(_ title: LocalizedStringKey, subtitle: String = "") -> some View {
    modifier(SectionTitle(title: Text(title), subtitle: subtitle))
  }

  func sectionTitle(verbatim title: String, subtitle: String = "") -> some View {
    modifier(SectionTitle(title: Text(verbatim: title), subtitle: subtitle))
  }
}

private struct SectionTitle: ViewModifier {
  let title: Text
  let subtitle: String
  @Environment(\.section) private var section
  @Environment(AppModel.self) private var model
  func body(content: Content) -> some View {
    #if os(macOS)
    // On an empty view beside the screen, so the screen itself isn't made again when the title comes and goes.
    content.background { if model.shows(section) { Color.clear.navigationTitle(title).navigationSubtitle(subtitle) } }
    #else
    content.navigationTitle(title).navigationSubtitle(subtitle)
    #endif
  }
}

private struct SectionToolbar<Items: ToolbarContent>: ViewModifier {
  let items: Items
  @Environment(\.section) private var section
  @Environment(AppModel.self) private var model
  func body(content: Content) -> some View {
    #if os(macOS)
    content.toolbar { items.hidden(!model.shows(section)) }
    #else
    content.toolbar { items }
    #endif
  }
}

private struct SectionTask<ID: Equatable>: ViewModifier {
  let id: ID
  let action: @MainActor () async -> Void
  @Environment(\.section) private var section
  @Environment(AppModel.self) private var model
  func body(content: Content) -> some View {
    let active = model.shows(section)
    content.task(id: active ? id : nil) { if active { await action() } }
  }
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
      .sectionTitle(verbatim: title, subtitle: subtitle)
      #if os(iOS)
      // The Mac's window has these once for every section (MacRootView).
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
      #endif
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
/// anywhere through `model.tab`. A movement or an account the assistant linked to (ChatLink) opens on it too.
struct TabStack<Content: View>: View {
  let tab: AppTab
  @ViewBuilder let content: Content
  @Environment(AppModel.self) private var model
  @State private var linked: ChatLink?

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
      .navigationDestination(item: $linked) { link in
        switch link {
        case .movement(let id): TxnDetailView(id: id)
        case .account(let id): MovimientosView(embedded: true, account: id)
        }
      }
    }
    .environment(\.openURL, OpenURLAction { url in
      guard let link = ChatLink(url) else { return .systemAction }
      linked = link
      return .handled
    })
  }
}

/// A link to one of the user's things as the assistant writes it, with the web's paths (ask.ts ACCOUNTS_RULE):
/// `/movimiento/<id>`, or `/movimientos?account=<id>` for an account's movements.
enum ChatLink: Hashable {
  case movement(String), account(String)

  init?(_ url: URL) {
    guard url.host() == nil else { return nil }
    let parts = url.path().split(separator: "/").map(String.init)
    let account = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "account" }?.value ?? ""
    if parts.count == 2, parts[0] == "movimiento" { self = .movement(parts[1]) }
    else if parts == ["movimientos"], !account.isEmpty { self = .account(account) }
    else { return nil }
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
