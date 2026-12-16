import FinanceCore
import FinanceUI
import SwiftUI

/// The navigation (DESIGN.md, "Navigation"): a tab bar on iPhone, a sidebar on iPad and Mac.
struct RootView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.scenePhase) private var phase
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
    TabView(selection: $model.tab) {
      TabSection("Tu dinero") {
        Tab("Resumen", systemImage: "chart.pie", value: AppTab.resumen) { ResumenView() }
        Tab("Nóminas", systemImage: "doc.text", value: AppTab.nominas) { NominasView() }
        // iPhone reaches it from Resumen: the tab bar keeps the web's five.
        if !compact {
          Tab("Desglose", systemImage: "list.bullet.rectangle", value: AppTab.desglose) { DesgloseView() }
        }
      }
      TabSection("Impuestos") {
        Tab("Renta", systemImage: "building.columns", value: AppTab.renta) { RentaView() }
      }
      TabSection("Con IA") {
        Tab("Asistente", systemImage: "sparkles", value: AppTab.asistente) {
          ComingSoon(title: "Asistente", symbol: "sparkles", text: "Pregunta sobre tus nóminas, acciones o divisas.")
        }
        Tab("Tableros", systemImage: "square.grid.2x2", value: AppTab.tableros) {
          ComingSoon(title: "Tableros", symbol: "square.grid.2x2", text: "Un tablero a tu medida, hecho por la IA con tus nóminas.")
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
    .environment(\.isCompact, compact)
    .sheet(isPresented: $model.showSettings) { NavigationStack { AjustesView() } }
    #endif
    .overlay(alignment: .top) { ToastBanner() }
    // Amounts never show in the app switcher.
    .overlay { if phase != .active { PrivacyCover() } }
    .task(id: model.settings.ticker) { await model.loadQuote() }
    .onChange(of: phase) { _, p in if p == .active { Task { await model.store.refresh() } } }
  }
}

extension EnvironmentValues {
  /// iPhone-sized: lists instead of tables, pushed detail instead of an inspector.
  @Entry var isCompact = false
}

/// A screen with payslip data: its title and context, the year, the privacy switch and adding payslips.
struct DataScreen: ViewModifier {
  let title: String
  let subtitle: String
  @Environment(AppModel.self) private var model
  @Environment(\.isCompact) private var compact
  @State private var importing = false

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
        ToolbarItem(placement: .primaryAction) {
          Button { importing = true } label: { Label("Subir nóminas", systemImage: "plus") }
            .help("Subir nóminas")
        }
        #if os(iOS)
        if compact {
          ToolbarItem(placement: .topBarLeading) { AccountButton() }
        }
        #endif
        if model.isDemo {
          ToolbarItem(placement: .navigation) { DemoMenu() }
        }
      }
      .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
        if case .success(let url) = result { Task { await model.importJSON(url) } }
      }
  }
}

extension View {
  func dataScreen(_ title: String, subtitle: String = "") -> some View { modifier(DataScreen(title: title, subtitle: subtitle)) }
}

/// "2026 ⌄": the year shared by Resumen, Nóminas, Desglose and Renta.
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

/// iPhone: Ajustes as a sheet, like the App Store's account button. A dot in demo mode.
struct AccountButton: View {
  @Environment(AppModel.self) private var model
  var body: some View {
    Button { model.showSettings = true } label: {
      Label("Ajustes", systemImage: "person.crop.circle")
        .overlay(alignment: .topTrailing) {
          if model.isDemo { Circle().fill(.orange).frame(width: 8, height: 8).offset(x: 2, y: -2) }
        }
    }
  }
}

/// Every data screen before the first payslip (NoData.vue).
struct NoDataView: View {
  @Environment(AppModel.self) private var model
  @State private var importing = false
  static let steps = [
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
          Text("Sube tus nóminas en PDF y financeBites te enseña tu sueldo, tus impuestos y tu renta, mes a mes y año a año.")
        } actions: {
          Button("Subir nóminas") { importing = true }.buttonStyle(.borderedProminent)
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
                Text("\(i + 1). \(s.1)").font(.subheadline.weight(.semibold))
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
    .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
      if case .success(let url) = result { Task { await model.importJSON(url) } }
    }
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

/// A tab whose milestone hasn't landed yet.
struct ComingSoon: View {
  let title: String, symbol: String, text: String
  var body: some View {
    NavigationStack {
      ContentUnavailableView(title, systemImage: symbol, description: Text(text))
        .navigationTitle(title)
    }
  }
}

/// A section title and its hint, like the web's card headers.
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
  var body: some Commands {
    CommandGroup(after: .sidebar) {
      Button(model.hideAmounts ? "Mostrar cifras" : "Ocultar cifras") { model.hideAmounts.toggle() }
        .keyboardShortcut("h", modifiers: [.command, .shift])
      Button("Ejercicio anterior") { model.step(year: -1) }.keyboardShortcut("[", modifiers: .command)
      Button("Ejercicio siguiente") { model.step(year: 1) }.keyboardShortcut("]", modifiers: .command)
      Divider()
      Button("Resumen") { model.tab = .resumen }.keyboardShortcut("1", modifiers: .command)
      Button("Nóminas") { model.tab = .nominas }.keyboardShortcut("2", modifiers: .command)
      Button("Renta") { model.tab = .renta }.keyboardShortcut("3", modifiers: .command)
      Button("Asistente") { model.tab = .asistente }.keyboardShortcut("4", modifiers: .command)
      Button("Tableros") { model.tab = .tableros }.keyboardShortcut("5", modifiers: .command)
    }
  }
}
#endif
