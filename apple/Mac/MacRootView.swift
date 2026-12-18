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
  /// The sections opened so far, in the order they were.
  @State private var opened: [AppTab] = []

  var body: some View {
    @Bindable var model = model
    NavigationSplitView {
      MacSidebar()
        .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 300)
    } detail: {
      // Every section opened stays, hidden, so going back to one draws nothing new; only the first visit builds it.
      // A hidden one adds nothing to the toolbar (EnvironmentValues.section).
      let tabs = opened.contains(model.tab) ? opened : opened + [model.tab]
      SectionStack(active: tabs.firstIndex(of: model.tab) ?? 0) {
        ForEach(tabs, id: \.self) { t in
          let on = t == model.tab
          SectionScreen(tab: t)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .environment(\.section, t)
            // A group, so showing and hiding changes its opacity only: without it SwiftUI moves each AppKit view of
            // the section (a table's, a menu's, a field's) to its window again, a third of a switch. An AppKit split
            // (an inspector, a NavigationSplitView) inside lays out at the window's corner: the window has them.
            .compositingGroup()
            .opacity(on ? 1 : 0)
            .allowsHitTesting(on)
            .accessibilityHidden(!on)
        }
      }
      .background(HiddenFocusGuard(tab: model.tab))
      // The window's own buttons, the same on every section: AppKit then keeps its toolbar as it is instead of
      // building it again on each switch (half of a switch's time went there). The screens add only their own.
      .toolbar {
        if model.isDemo { ToolbarItem(placement: .navigation) { DemoMenu() } }
        // Single items, not a group: SwiftUI makes a group again on every change, its menu form included.
        if Self.yearTabs.contains(model.tab) { ToolbarItem(placement: .primaryAction) { YearMenu() } }
        ToolbarItem(placement: .primaryAction) {
          Toggle(isOn: $model.hideAmounts) {
            Label("Ocultar cifras", systemImage: model.hideAmounts ? "eye.slash" : "eye")
          }
          .help("Ocultar cifras")
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) { AddMenu() }
      }
      // An account, or on Nóminas the payslip picked: here and not in the section (SectionStack).
      .inspector(isPresented: Binding(get: { model.openAccount != nil || payslip != nil }, set: { if !$0 { model.openAccount = nil; if payslip != nil { model.openPayslip = nil } } })) {
        Group {
          if let id = model.openAccount { AccountDetail(id: id).id(id) }
          else if let p = payslip { PayslipDetail(p: p).environment(\.section, .nominas) }
        }
        .inspectorColumnWidth(min: 360, ideal: 460, max: 680)
      }
      .onChange(of: model.tab, initial: true) { _, t in
        if model.openAccount != nil { model.openAccount = nil }
        if !opened.contains(t) { opened.append(t) }
      }
    }
    .modifier(AppChrome())
    #if DEBUG
    // `-FBCycleTabs YES`: every section in turn (or those in `-FBCycleOnly movimientos,analisis`), twice (or
    // `-FBCycleRounds n` times), printing how long each switch keeps the main thread busy, its CPU time and how many
    // instructions it ran.
    .task {
      guard UserDefaults.standard.bool(forKey: "FBCycleTabs") else { return }
      try? await Task.sleep(for: .seconds(4))
      // `-FBCycleWarm YES`: every section opened first, so the ones cycled switch with all the others kept.
      if UserDefaults.standard.bool(forKey: "FBCycleWarm") {
        for s in MacSection.all { model.tab = s.tab; try? await Task.sleep(for: .milliseconds(400)) }
      }
      for round in 1...max(2, UserDefaults.standard.integer(forKey: "FBCycleRounds")) {
        let only = UserDefaults.standard.string(forKey: "FBCycleOnly")?.split(separator: ",").map(String.init) ?? []
        for s in MacSection.all where only.isEmpty || only.contains("\(s.tab)") {
          let cpu = mainThreadCPU(), work = instructions()
          let busy = await mainThreadBusy(for: .milliseconds(600)) { model.tab = s.tab }
          let line = "FBCycleTabs \(round) \(s.tab) \(busy) cpu \(mainThreadCPU() - cpu) minstr \((instructions() - work) / 1_000_000)"
          FileHandle.standardError.write(Data((line + "\n").utf8))
        }
      }
    }
    #endif
  }

  /// The payslip open on Nóminas, kept while another section shows.
  var payslip: Payslip? {
    guard model.tab == .nominas, let id = model.openPayslip else { return nil }
    return model.store.payslips.first { $0.id == id }
  }
}

/// A section's screen. Its own view, made from the tab alone, so that MacRootView's body, which runs on every switch,
/// doesn't make every section's screen again: SwiftUI compares the tab and leaves them be. A screen made again counts
/// as changed when it holds an `@AppStorage` (Movimientos, Asistente), and then all of it updates.
private struct SectionScreen: View {
  let tab: AppTab

  var body: some View {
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

/// Keeps the keyboard out of the sections kept hidden (SectionStack). SwiftUI draws them at opacity 0 but leaves their
/// AppKit views in the window, where Tab, ⇧Tab or a field taking focus would reach them and type where nothing shows.
/// When the window's first responder lands inside a hidden one, it moves on, the way the key went; when the section
/// that has it is hidden, it's let go.
private struct HiddenFocusGuard: NSViewRepresentable {
  let tab: AppTab

  func makeNSView(context: Context) -> Watcher { Watcher() }
  func updateNSView(_ view: Watcher, context: Context) { view.tab = tab }

  final class Watcher: NSView {
    private var watch: NSKeyValueObservation?
    private var moving = false

    var tab: AppTab? {
      didSet { if oldValue != nil, tab != oldValue { leftSection() } }
    }

    /// ⌘1…⌘5 and the menus switch without the sidebar taking the focus (a click gives it to the sidebar): typing would
    /// go on in a hidden field, the arrows would move a hidden list.
    private func leftSection() {
      guard let w = window else { return }
      if w.firstResponder is NSText { w.makeFirstResponder(nil); return }
      Task { @MainActor [weak self] in
        // Once the section is drawn hidden.
        try? await Task.sleep(for: .milliseconds(50))
        guard let w = self?.window, let v = w.firstResponder as? NSView, Self.hidden(v) else { return }
        w.makeFirstResponder(nil)
      }
    }

    override func viewDidMoveToWindow() {
      watch = window?.observe(\.firstResponder) { [weak self] w, _ in
        MainActor.assumeIsolated { self?.skipHidden(in: w) }
      }
    }

    private func skipHidden(in w: NSWindow) {
      guard !moving else { return }
      moving = true
      defer { moving = false }
      guard var v = w.firstResponder as? NSView, Self.hidden(v) else { return }
      // A field's editor stands in for it: the loop goes on from the field.
      if let t = v as? NSTextView, t.isFieldEditor, let f = t.delegate as? NSView { v = f }
      let back = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
      // Along the loop's own links, not AppKit's next valid view: from a hidden field that one only finds hidden ones.
      var seen = Set<ObjectIdentifier>()
      var next = back ? v.previousKeyView : v.nextKeyView
      while let x = next, seen.insert(ObjectIdentifier(x)).inserted {
        if !Self.hidden(x), x.canBecomeKeyView { w.makeFirstResponder(x); return }
        next = back ? x.previousKeyView : x.nextKeyView
      }
      w.makeFirstResponder(nil)
    }

    /// In a hidden section: SwiftUI draws one at opacity 0.
    static func hidden(_ view: NSView) -> Bool {
      var v: NSView? = view
      while let x = v {
        let opacity: Float = x.layer?.opacity ?? 1
        if x.isHidden || x.alphaValue == 0 || opacity == 0 { return true }
        v = x.superview
      }
      return false
    }
  }
}

/// The sections one over the other, like a ZStack, but sized by the one on screen only: a ZStack measures every
/// section on each switch (the window asks for its minimum size), which took longer than the switch itself. The hidden
/// ones are placed as they were, so their layout stays.
private struct SectionStack: Layout {
  /// The one on screen, by its place.
  let active: Int

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    subviews.indices.contains(active) ? subviews[active].sizeThatFits(proposal) : .zero
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    // From the corner: centring would measure each section first (a scrolling page measures all of its content).
    for s in subviews { s.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
  }
}

#if DEBUG
/// The time the main thread works in the `window` after `change`: every stretch from its run loop waking to it going
/// back to sleep, added up (layout that runs a pass later included).
@MainActor private func mainThreadBusy(for window: Duration, _ change: () -> Void) async -> Duration {
  final class Spans { var busy = Duration.zero, from: ContinuousClock.Instant? = .now }
  let spans = Spans()
  let woke = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue, true, .min) { _, _ in
    spans.from = .now
  }
  let sleeps = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, .max) { _, _ in
    if let f = spans.from { spans.busy += .now - f; spans.from = nil }
  }
  CFRunLoopAddObserver(CFRunLoopGetMain(), woke, .commonModes)
  CFRunLoopAddObserver(CFRunLoopGetMain(), sleeps, .commonModes)
  spans.from = .now
  change()
  try? await Task.sleep(for: window)
  CFRunLoopObserverInvalidate(woke)
  CFRunLoopObserverInvalidate(sleeps)
  return spans.busy
}

/// Instructions the app has run so far, every thread: unlike time, the same on a fast core or a slow one.
private func instructions() -> UInt64 {
  var info = rusage_info_v4()
  _ = withUnsafeMutablePointer(to: &info) {
    $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
  }
  return info.ri_instructions
}

/// The main thread's own CPU time so far: unlike `mainThreadBusy`, it leaves out the time other processes take it.
@MainActor private func mainThreadCPU() -> Duration {
  var info = thread_basic_info()
  var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
  _ = withUnsafeMutablePointer(to: &info) {
    $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
      thread_info(pthread_mach_thread_np(pthread_self()), thread_flavor_t(THREAD_BASIC_INFO), $0, &count)
    }
  }
  let t = [info.user_time, info.system_time]
  return t.reduce(.zero) { $0 + .seconds(Int64($1.seconds)) + .microseconds(Int64($1.microseconds)) }
}
#endif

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
