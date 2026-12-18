import FinanceCore
import FinanceServer
import FinanceUI
import SwiftUI

typealias Widget = FinanceCore.Widget

/// Tableros (tableros.vue): boards of widgets the AI writes from a request, each one remade on today's data.
struct TablerosView: View {
  enum Kind: String, CaseIterable { case dashboard = "Tablero", widget = "Widget", chart = "Gráfico" }
  /// A new board's name and the suggestions are written in the person's language, as on the web.
  static let newTitle = String(localized: "Nuevo tablero")
  static let suggestions = [
    String(localized: "Mi sueldo año a año: bruto, neto, IRPF y cómo ha crecido"),
    String(localized: "Mis impuestos: retenciones, tipo efectivo y la renta de cada año"),
    String(localized: "Mis acciones ESPP y RSU y cómo van en bolsa"),
    String(localized: "Un simulador del neto que cobraría con otra subida de sueldo"),
  ]

  @Environment(AppModel.self) private var model
  @Environment(\.isCompact) private var compact
  @State private var selected: String?
  @State private var kind = Kind.dashboard
  @State private var input = ""
  /// The answer streaming in, its kind and the widget being remade.
  @State private var making: (kind: Kind, redo: Widget?, into: String?)?
  @State private var text = ""
  @State private var task: Task<Void, Never>?
  @State private var error: String?
  @State private var confirmDelete = false
  @State private var renaming = false
  @State private var newTitle = ""
  @State private var removed: (widget: Widget, index: Int, board: String)?

  /// The chosen board, else the newest (a board made offline changes id once the server has it).
  var board: Dashboard? { model.store.dashboards.first { $0.id == selected } ?? model.store.dashboards.first }

  /// iPhone: pushed from the Asistente.
  var embedded = false

  var body: some View {
    if embedded { screen } else { NavigationStack { screen } }
  }

  var screen: some View {
      Group {
        if model.store.payslips.isEmpty { NoDataView() } else { content }
      }
      .sectionTitle(verbatim: board?.title ?? String(localized: "Tableros"))
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      #if os(macOS)
      // Over the board: the Mac's window keeps the same toolbar on every section.
      .safeAreaInset(edge: .top, spacing: 0) {
        HStack(spacing: 4) {
          boardsMenu
          Spacer()
          newButton
          moreMenu
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .menuStyle(.borderlessButton)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
      }
      #else
      .toolbar { toolbar }
      #endif
      .onChange(of: model.newBoardRequest) { Task { await create(Dashboard(id: "", title: Self.newTitle, widgets: [])) } }
      .confirmationDialog("¿Eliminar el tablero?", isPresented: $confirmDelete, titleVisibility: .visible) {
        Button("Eliminar", role: .destructive) { deleteBoard() }
      } message: { Text("«\(board?.title ?? "")» y sus widgets. No se puede deshacer.") }
      .alert("Renombrar tablero", isPresented: $renaming) {
        TextField("Nombre del tablero", text: $newTitle)
        Button("Cancelar", role: .cancel) {}
        Button("Guardar") { if var b = board, !newTitle.trimmed.isEmpty { b.title = newTitle.trimmed; Task { await save(b) } } }
      }
  }

  @ToolbarContentBuilder var toolbar: some ToolbarContent {
    if !model.store.dashboards.isEmpty { ToolbarItem { boardsMenu } }
    ToolbarItem { newButton }
    if board != nil { ToolbarItem { moreMenu } }
  }

  @ViewBuilder var boardsMenu: some View {
    if !model.store.dashboards.isEmpty {
      Menu {
        Picker("Tablero", selection: Binding(get: { board?.id }, set: { selected = $0 })) {
          ForEach(model.store.dashboards) { Text($0.title).tag(Optional($0.id)) }
        }
      } label: { Label("Tableros", systemImage: "square.grid.2x2") }
      .help("Elegir tablero")
    }
  }

  var newButton: some View {
    Button("Nuevo", systemImage: "square.and.pencil") { Task { await create(Dashboard(id: "", title: Self.newTitle, widgets: [])) } }
      .help("Nuevo tablero")
  }

  @ViewBuilder var moreMenu: some View {
    if board != nil {
      Menu {
        Button("Renombrar", systemImage: "pencil") { newTitle = board?.title ?? ""; renaming = true }
        Button("Eliminar tablero", systemImage: "trash", role: .destructive) { confirmDelete = true }
      } label: { Label("Más acciones del tablero", systemImage: "ellipsis.circle") }
      .help("Más acciones del tablero")
    }
  }

  var content: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        let widgets = shown
        if widgets.isEmpty {
          empty
        } else {
          LazyVGrid(columns: compact ? [GridItem(.flexible())] : [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], alignment: .leading, spacing: 16) {
            ForEach(widgets, id: \.id) { w in
              card(w)
                .gridCellColumns(!compact && w.wide == true ? 2 : 1)
            }
          }
        }
        if let removed {
          HStack {
            Text("«\(removed.widget.title)» eliminado")
            Spacer()
            Button("Deshacer") { undoRemove() }
          }
          .padding(12).background(.thinMaterial, in: .rect(cornerRadius: 12))
        }
        if let error { Label(error, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.red) }
      }
      .padding()
      .pageColumn("tableros")
    }
    .background(Color.canvas)
    .safeAreaInset(edge: .bottom) { promptBar }
  }

  /// The board's widgets, with the answer streaming in where it will land.
  var shown: [Widget] {
    var ws = board?.widgets ?? []
    guard let making else { return ws }
    let live = toWidgets(text, "").enumerated().map { i, w in Widget(id: "live\(i)", title: w.title, prompt: "", body: w.body, wide: w.wide) }
    if let r = making.redo, let i = ws.firstIndex(where: { $0.id == r.id }), let w = live.first {
      ws[i].body = w.body
      return ws
    }
    if making.kind == .dashboard, making.into == nil { return live }
    return ws + live
  }

  var empty: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(making != nil ? "Montando el tablero…" : "Un tablero a tu medida").font(.title2.bold())
      Text("Describe lo que quieres ver y la IA lo monta con tus nóminas y datos de bolsa: cifras, tablas, gráficos o componentes a medida. O añade widgets de uno en uno.")
        .foregroundStyle(.secondary)
      if making == nil {
        ForEach(Self.suggestions, id: \.self) { s in
          Button { make(.dashboard, s) } label: {
            Text(s).frame(maxWidth: .infinity, alignment: .leading).padding(12).background(Color.card, in: .rect(cornerRadius: 12))
          }
          .buttonStyle(.plain)
        }
      } else {
        ProgressView()
      }
    }
    .padding(.top, 24)
  }

  func card(_ w: Widget) -> some View {
    let live = w.id.hasPrefix("live") || making?.redo?.id == w.id
    return VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text(w.title).font(.headline)
        Spacer()
        if live { ProgressView().controlSize(.small).accessibilityLabel("Rehaciendo") }
        if !w.id.hasPrefix("live") {
          Menu {
            Button("Rehacer con los datos de hoy", systemImage: "arrow.clockwise") { make(.widget, w.prompt, redo: w) }.disabled(making != nil)
            Button(w.wide == true ? "Estrecho" : "Ancho", systemImage: w.wide == true ? "rectangle.split.2x1" : "rectangle") { update(w.id) { $0.wide = !($0.wide ?? false) } }
            Button("Eliminar", systemImage: "trash", role: .destructive) { remove(w) }
          } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.button).buttonStyle(.borderless).accessibilityLabel("Acciones de \(w.title)")
        }
      }
      MarkdownView(w.body, streaming: live).privateAmount()
    }
    .cardStyle()
    .draggable(w.id)
    .dropDestination(for: String.self) { ids, _ in
      guard var b = board, let id = ids.first, let from = b.widgets.firstIndex(where: { $0.id == id }), let to = b.widgets.firstIndex(where: { $0.id == w.id }), from != to else { return false }
      b.widgets.move(fromOffsets: [from], toOffset: to > from ? to + 1 : to)
      Task { await save(b) }
      return true
    }
  }

  var promptBar: some View {
    VStack(spacing: 6) {
      Picker("Qué crear", selection: $kind) { ForEach(Kind.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)).tag($0) } }
        .pickerStyle(.segmented).frame(maxWidth: 320)
      HStack(alignment: .bottom, spacing: 8) {
        TextField(placeholder, text: $input, axis: .vertical)
          .lineLimit(1...4).textFieldStyle(.plain).padding(.vertical, 8).onSubmit { make(kind, input) }
        if making != nil {
          Button { task?.cancel() } label: { Image(systemName: "stop.circle.fill").font(.title) }
            .buttonStyle(.plain).accessibilityLabel("Detener")
        } else {
          Button { make(kind, input) } label: { Image(systemName: "arrow.up.circle.fill").font(.title) }
            .buttonStyle(.plain).disabled(input.trimmed.isEmpty).accessibilityLabel("Crear")
        }
      }
      .padding(.horizontal, 14).padding(.vertical, 4)
      .glassEffect(.regular.interactive(), in: .capsule)
    }
    .padding(.horizontal).padding(.bottom, 8)
  }

  var placeholder: LocalizedStringKey {
    switch kind {
    case .dashboard: "Describe el tablero: «mi sueldo e impuestos año a año»…"
    case .widget: "Añade un widget: «un simulador de subida de sueldo»…"
    case .chart: "Añade un gráfico: «el líquido de cada mes»…"
    }
  }

  // MARK: Making

  func make(_ k: Kind, _ q: String, redo: Widget? = nil) {
    let q = q.trimmed
    guard !q.isEmpty, making == nil else { return }
    let content = redo?.prompt ?? (k == .chart ? "Solo un gráfico (un bloque chart, o un componente vue si no basta): \(q)" : q)
    let d = board
    making = (k, redo, k == .dashboard && !(d?.widgets.isEmpty ?? true) ? nil : d?.id)
    if redo == nil { input = "" }
    text = ""
    error = nil
    task = Task {
      defer { making = nil; text = "" }
      do {
        for try await e in model.ask([ChatTurn(role: "user", content: content)], mode: k == .dashboard ? "dashboard" : "widget") {
          if case .token(let t) = e { text += t }
        }
      } catch is CancellationError { return } catch {
        self.error = (error as? APIError)?.message ?? (error as? LocalizedError)?.errorDescription ?? "\(error)"
        return
      }
      if Task.isCancelled { return }
      let made = toWidgets(text, content)
      guard !made.isEmpty else { error = String(localized: "La IA no devolvió ningún widget. Prueba a pedirlo de otra forma."); return }
      if let redo, var b = model.store.dashboards.first(where: { $0.id == d?.id }), let i = b.widgets.firstIndex(where: { $0.id == redo.id }) {
        b.widgets[i].title = made[0].title
        b.widgets[i].body = made[0].body
        await save(b)
      } else if k == .dashboard {
        let widgets = made.map { var w = $0; w.prompt = "Del tablero «\(q)», el widget «\(w.title)»"; return w }
        let title = q.count > 60 ? String(q.prefix(59)) + "…" : q
        if let id = making?.into, var b = model.store.dashboards.first(where: { $0.id == id }) {
          b.widgets = widgets
          if b.title == Self.newTitle { b.title = title }
          await save(b)
        } else {
          await create(Dashboard(id: "", title: title, widgets: widgets))
        }
        kind = .widget
      } else if var b = model.store.dashboards.first(where: { $0.id == making?.into }) {
        b.widgets += made
        await save(b)
      } else {
        await create(Dashboard(id: "", title: String(localized: "Mi tablero"), widgets: made))
      }
    }
  }

  func create(_ d: Dashboard) async {
    do { selected = try await model.store.save(dashboard: d).id } catch { self.error = (error as? APIError)?.message ?? error.localizedDescription }
  }

  func save(_ d: Dashboard) async {
    do { _ = try await model.store.save(dashboard: d) } catch { self.error = (error as? APIError)?.message ?? String(localized: "No se pudo guardar el tablero") }
  }

  func update(_ id: String, _ change: (inout Widget) -> Void) {
    guard var b = board, let i = b.widgets.firstIndex(where: { $0.id == id }) else { return }
    change(&b.widgets[i])
    Task { await save(b) }
  }

  func remove(_ w: Widget) {
    guard var b = board, let i = b.widgets.firstIndex(where: { $0.id == w.id }) else { return }
    b.widgets.remove(at: i)
    removed = (w, i, b.id)
    Task { await save(b) }
  }

  func undoRemove() {
    guard let r = removed, var b = model.store.dashboards.first(where: { $0.id == r.board }) else { return }
    b.widgets.insert(r.widget, at: min(r.index, b.widgets.count))
    removed = nil
    Task { await save(b) }
  }

  func deleteBoard() {
    guard let b = board else { return }
    Task {
      await model.run { try await model.store.delete(dashboard: b.id) }
      selected = model.store.dashboards.first?.id
    }
  }
}
