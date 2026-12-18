import FinanceCore
import SwiftUI

/// One row of the Mac's sidebar, and of its Ir menu.
struct MacSection {
  let tab: AppTab
  let title: LocalizedStringResource
  let icon: String
  /// ⌘1…⌘5: the five of iPhone's tab bar.
  var key: KeyEquivalent? = nil

  static var groups: [(title: LocalizedStringResource, sections: [MacSection])] { [
    ("Tu dinero", [
      MacSection(tab: .inicio, title: "Inicio", icon: "house", key: "1"),
      MacSection(tab: .cuentas, title: "Cuentas", icon: "wallet.bifold"),
      MacSection(tab: .movimientos, title: "Movimientos", icon: "arrow.left.arrow.right", key: "2"),
      MacSection(tab: .analisis, title: "Análisis", icon: "chart.bar", key: "3"),
      MacSection(tab: .inversiones, title: "Inversiones", icon: "chart.xyaxis.line"),
    ]),
    ("Sueldo e impuestos", [
      MacSection(tab: .sueldo, title: "Sueldo", icon: "banknote", key: "4"),
      MacSection(tab: .nominas, title: "Nóminas", icon: "doc.text"),
      MacSection(tab: .desglose, title: "Desglose", icon: "list.bullet.rectangle"),
      MacSection(tab: .renta, title: "Renta", icon: "building.columns"),
    ]),
    ("Con IA", [
      MacSection(tab: .asistente, title: "Asistente", icon: "sparkles", key: "5"),
      MacSection(tab: .tableros, title: "Tableros", icon: "square.grid.2x2"),
    ]),
  ] }
  static var search: MacSection { MacSection(tab: .buscar, title: "Buscar", icon: "magnifyingglass") }
  static var all: [MacSection] { groups.flatMap(\.sections) + [search] }
}

/// The Mac's window (DESIGN.md, "Navigation"): a source-list sidebar with every section and the screen beside it, in a
/// NavigationSplitView. The screens are the ones iPhone and iPad show, in their wide form (tables and inspectors).
struct MacRootView: View {
  @Environment(AppModel.self) private var model

  /// The sections that show one year of payslips: the year menu is theirs.
  static let yearTabs: Set<AppTab> = [.sueldo, .nominas, .desglose, .renta]

  var body: some View {
    @Bindable var model = model
    NavigationSplitView {
      MacSidebar()
        .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 300)
    } detail: {
      screen(model.tab)
        // The window's own buttons, the same on every section: AppKit then keeps its toolbar as it is instead of
        // building it again on each switch (half of a switch's time went there). The screens add only their own.
        .toolbar {
          if model.isDemo { ToolbarItem(placement: .navigation) { DemoMenu() } }
          // Single items, not a group: SwiftUI makes a group again on every change, its menu form included.
          if Self.yearTabs.contains(model.tab) { ToolbarItem(id: "year", placement: .primaryAction) { YearMenu() } }
          ToolbarItem(id: "hide", placement: .primaryAction) {
            Toggle(isOn: $model.hideAmounts) {
              Label("Ocultar cifras", systemImage: model.hideAmounts ? "eye.slash" : "eye")
            }
            .help("Ocultar cifras")
          }
          ToolbarSpacer(.fixed, placement: .primaryAction)
          ToolbarItem(id: "add", placement: .primaryAction) { AddMenu() }
        }
        .inspector(isPresented: Binding(get: { model.openAccount != nil }, set: { if !$0 { model.openAccount = nil } })) {
          Group { if let id = model.openAccount { AccountDetail(id: id).id(id) } }
            .inspectorColumnWidth(min: 360, ideal: 460, max: 680)
        }
        .onChange(of: model.tab) { model.openAccount = nil }
    }
    .modifier(AppChrome())
    #if DEBUG
    // `-FBCycleTabs YES`: every section in turn, twice, printing how long each switch keeps the main thread busy.
    .task {
      guard UserDefaults.standard.bool(forKey: "FBCycleTabs") else { return }
      try? await Task.sleep(for: .seconds(4))
      for round in 1...2 {
        for s in MacSection.all {
          let start = ContinuousClock.now
          model.tab = s.tab
          try? await Task.sleep(for: .milliseconds(1))
          FileHandle.standardError.write(Data("FBCycleTabs \(round) \(s.tab) \(ContinuousClock.now - start)\n".utf8))
          try? await Task.sleep(for: .milliseconds(600))
        }
      }
    }
    #endif
  }

  @ViewBuilder func screen(_ tab: AppTab) -> some View {
    switch tab {
    case .inicio: InicioView()
    case .cuentas: CuentasView()
    case .movimientos: MovimientosView()
    case .analisis: AnalisisView()
    case .inversiones: InversionesView()
    case .sueldo: SueldoView()
    case .nominas: NominasView()
    case .desglose: DesgloseView()
    case .renta: RentaView()
    case .asistente: AsistenteView()
    case .tableros: TablerosView()
    case .buscar: BuscarView()
    }
  }
}

private struct MacSidebar: View {
  @Environment(AppModel.self) private var model
  /// The row picked, apart from `model.tab`: the highlight moves at once, and the section follows a frame later, so
  /// a click never waits for the screen it opens.
  @State private var selection: AppTab?

  var body: some View {
    List(selection: $selection) {
      row(MacSection.search)
      ForEach(MacSection.groups.indices, id: \.self) { i in
        Section {
          ForEach(MacSection.groups[i].sections, id: \.tab, content: row)
        } header: {
          Text(MacSection.groups[i].title)
        }
      }
    }
    .listStyle(.sidebar)
    .safeAreaInset(edge: .bottom, spacing: 0) { Footer() }
    .onChange(of: model.tab, initial: true) { _, t in if selection != t { selection = t } }
    .onChange(of: selection) { _, t in
      guard let t, t != model.tab else { return }
      Task {
        // ponytail: a few ms, so the run loop draws the highlight before the new screen; only the latest pick counts.
        try? await Task.sleep(for: .milliseconds(8))
        if selection == t { model.tab = t }
      }
    }
  }

  func row(_ s: MacSection) -> some View {
    Label { Text(s.title) } icon: { Image(systemName: s.icon) }.tag(s.tab)
  }
}

/// The foot of the sidebar: the upload queue while it reads, otherwise where the data lives and how its sync goes,
/// with Ajustes.
private struct Footer: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Divider()
      HStack(spacing: 8) {
        if model.uploads.busy {
          UploadAccessory()
        } else {
          Image(systemName: model.isDemo ? "flask" : model.storage == .server ? "server.rack" : "icloud")
            .foregroundStyle(model.isDemo ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
          Text(status).font(.callout).foregroundStyle(.secondary).lineLimit(1)
        }
        Spacer(minLength: 0)
        SettingsLink { Label("Ajustes", systemImage: "gearshape").labelStyle(.iconOnly) }
          .buttonStyle(.borderless)
          .help("Ajustes")
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
    }
  }

  var status: String {
    if model.isDemo { return String(localized: "Estás en la demo") }
    switch model.store.status {
    case .syncing: return String(localized: "Sincronizando…")
    case .offline: return String(localized: "Sin conexión")
    case .signedOut: return model.storage == .server ? String(localized: "Sesión caducada") : String(localized: "Sin iCloud")
    case .localOnly: return String(localized: "Solo en este dispositivo")
    case .error(let e): return e
    case .idle:
      if model.storage == .server { return model.account.map { $0.base.host() ?? $0.base.absoluteString } ?? String(localized: "Sincronizado") }
      return "iCloud"
    }
  }
}

/// Ajustes as a Mac Settings window: a pane per part, chosen in its toolbar.
struct MacSettings: View {
  var body: some View {
    TabView {
      Tab("General", systemImage: "gearshape") { AjustesView(pane: .general) }
      Tab("Datos", systemImage: "externaldrive") { AjustesView(pane: .data) }
      Tab("Inteligencia", systemImage: "sparkles") { AjustesView(pane: .intelligence) }
      Tab("Privacidad", systemImage: "hand.raised") { AjustesView(pane: .privacy) }
    }
    .frame(width: 560, height: 520)
  }
}
