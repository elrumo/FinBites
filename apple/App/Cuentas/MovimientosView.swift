import FinanceCore
import FinanceData
import FinanceUI
import SwiftUI

/// Movimientos (movimientos.vue): every movement of the accounts not hidden, by month, with search and filters: the
/// accounts as pills, a period (everything, a year, a month, a week or a day) with a calendar to move it, and the
/// direction and category in the menu. Tapping one opens its page (Payee.swift); holding it gives its category (or a
/// new one), its editor and its payee; «Seleccionar» files many at once. A category chosen here is the user's: nothing
/// (a sync, a rule, the AI) changes it.
struct MovimientosView: View {
  var embedded = false
  @Environment(AppModel.self) private var model
  @State private var query = ""
  /// The accounts picked in the pills; none picked is all of them, new ones too. The assistant's link (ChatLink)
  /// opens it on one.
  @State private var picked: Set<String>
  @State private var dir = ""
  /// The period shown: everything, or the year, month, week or day around `anchor`.
  @State private var period = TxnPeriod.all
  @State private var anchor = Date.now
  @State private var calendar = false
  /// The list's side margin, where the filter bar starts.
  @State private var edge: CGFloat = 16
  @State private var editing: Txn?
  @State private var selecting = false
  @State private var selection = Set<String>()
  @State private var newCategory: [String]?
  @State private var openPayee: String?
  @State private var profileOf: ProfileEditor?
  #if os(macOS)
  /// The width of the Mac's list, beside the movement it shows.
  @AppStorage("movimientosListWidth") private var listWidth = 420.0
  #endif

  init(embedded: Bool = false, account: String = "") {
    self.embedded = embedded
    _picked = State(initialValue: account.isEmpty ? [] : [account])
  }

  var body: some View {
    if embedded { content } else { NavigationStack { content } }
  }

  /// What's shown: the movements that pass the filters, in the period.
  var shown: [Txn] {
    let list = filtered
    guard let days = period.days(around: anchor) else { return list }
    return list.filter { let d = String($0.bookingDate.prefix(10)); return d >= days.from && d <= days.to }
  }

  /// Every filter but the period (the calendar adds these up, day by day).
  var filtered: [Txn] {
    let q = jsFold(query.trimmingCharacters(in: .whitespaces))
    let all = model.countedTransactions
    if picked.isEmpty && dir.isEmpty && model.txnCategory == "*" && q.isEmpty { return all }
    let found = model.search(q)
    return all.filter { t in
      (picked.isEmpty || picked.contains(t.account))
        && (dir.isEmpty || (dir == "in" ? t.amount > 0 : t.amount < 0))
        // A category is the main one or a secondary one; none ("") is no main one.
        && (model.txnCategory == "*" || (model.txnCategory.isEmpty ? (t.category ?? "").isEmpty
          : t.category == model.txnCategory || t.subcategories?.contains(model.txnCategory) == true))
        && found(t)
    }
  }

  var content: some View {
    @Bindable var model = model
    let list = shown
    let names = Dictionary(model.store.accounts.map { ($0.id, $0.shownName) }) { a, _ in a }
    let months = Dictionary(grouping: list) { String($0.bookingDate.prefix(7)) }.sorted { $0.key > $1.key }
    return Group {
      if model.store.transactions.isEmpty {
        ContentUnavailableView {
          Label("Aún no hay movimientos", systemImage: "arrow.left.arrow.right")
        } description: {
          Text("Importa el extracto de tu banco (CSV o Norma 43) o, con un servidor, conecta tu banco desde Cuentas.")
        } actions: {
          Button("Importar extracto") { model.adding = .statement(account: nil) }.buttonStyle(.borderedProminent)
        }
      } else {
        #if os(macOS)
        split(list, months: months, names: names)
        #else
        List(selection: $selection) {
          if model.store.accounts.count(where: { !$0.hidden }) > 1 || period != .all {
            Section {
              filterBar(edge: edge)
                // ponytail: UIKit's list margin by width (16 pt, 20 from 414 pt); read it from the list if one differs.
                .onGeometryChange(for: Bool.self) { $0.size.width >= 414 } action: { edge = $0 ? 20 : 16 }
            }
            // Edge to edge, so the pills scroll to the screen's edges and not just the row's.
            .listSectionMargins(.horizontal, 0)
            .listSectionSeparator(.hidden)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
          }
          if list.isEmpty { empty } else { Section { Totals(list: list) } }
          ForEach(months, id: \.key) { month, ts in
            Section(monthTitle(month)) {
              ForEach(ts) { t in
                NavigationLink { TxnDetailView(id: t.id) } label: { TxnRow(t: t, account: names[t.account]) }
                  .tag(t.id)
                  .contextMenu {
                    CategoryMenu(ids: [t.id], current: t.category) { newCategory = [t.id] }
                    Button("Nota, etiquetas y tipo…", systemImage: "pencil") { editing = t }
                    Button("Todo con \(model.payeeName(t))", systemImage: "storefront") { openPayee = payeeKey(t) }
                    Button("Comercio o persona…", systemImage: "person.crop.square") { profileOf = ProfileEditor(key: payeeKey(t)) }
                    Divider()
                    Button("Seleccionar varios", systemImage: "checkmark.circle") { selection = [t.id]; selecting = true }
                  } preview: {
                    // The preview is hosted apart: it doesn't inherit the model.
                    TxnRow(t: t, account: names[t.account]).padding().frame(width: 340).environment(model)
                  }
              }
            }
          }
        }
        .environment(\.editMode, .constant(selecting ? .active : .inactive))
        .searchable(text: $query, prompt: Text("Busca por concepto, comercio o nota"))
        // A swipe across the list: to the period before (→) or after (←). Not from the left edge: that's «back».
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { v in
          let dx = v.translation.width
          guard period != .all, v.startLocation.x > 30, abs(dx) > 80, abs(dx) > 2 * abs(v.translation.height) else { return }
          step(dx < 0 ? 1 : -1)
        })
        .sensoryFeedback(.selection, trigger: anchor)
        #endif
      }
    }
    .sectionTitle("Movimientos", subtitle: selecting ? String(localized: "\(selection.count) seleccionados") : String(localized: "Todo lo que entra y sale"))
    #if os(iOS)
    .toolbar {
      if selecting {
        ToolbarItem(placement: .confirmationAction) {
          Button("Listo") { selecting = false; selection = [] }
        }
        ToolbarItem(placement: selectionBar) {
          Menu {
            CategoryMenu(ids: Array(selection)) { newCategory = Array(selection) }
          } label: {
            Label("Categoría para \(selection.count)", systemImage: "tag")
          }
          .disabled(selection.isEmpty)
        }
        ToolbarItem(placement: selectionBar) {
          Button {
            selection = selection.count == list.count ? [] : Set(list.map(\.id))
          } label: {
            if selection.count == list.count { Text("Ninguno") } else { Text("Todos") }
          }
        }
      } else {
        #if os(iOS)
        // Apart from the account button, which comes first.
        ToolbarSpacer(.fixed, placement: .primaryAction)
        #endif
        ToolbarItem(placement: .primaryAction) { periodMenu }
        ToolbarItem(placement: .primaryAction) { calendarButton }
        ToolbarItem(placement: .primaryAction) { filterMenu }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) { AddMenu() }  // the Mac's window has it (MacRootView)
      }
    }
    #endif
    .accountButton()
    .refreshable { await model.store.refresh() }
    .sectionTask {
      if model.due("categories") { await model.loadCategories() }
      if model.due("profiles") { await model.loadProfiles() }
    }
    .sheet(item: $editing) { t in TxnEditor(txn: t, account: names[t.account]) }
    .navigationDestination(item: $openPayee) { PayeeView(key: $0) }
    .sheet(item: $profileOf) { $0 }
    .sheet(isPresented: $calendar) {
      TxnCalendar(list: filtered, period: $period, anchor: $anchor).presentationDetents([.height(580), .large])
    }
    .newCategorySheet(for: $newCategory)
    .onChange(of: model.store.transactions) { if selecting { selection = selection.intersection(Set(model.store.transactions.map(\.id))) } }
  }

  // The list's controls: in the toolbar on iPhone and iPad, over the list on the Mac (its window keeps the same toolbar
  // on every section).
  var periodMenu: some View {
    Menu {
      Picker("Periodo", selection: $period.animation(.snappy)) {
        ForEach(TxnPeriod.allCases) { Text($0.label).tag($0) }
      }
    } label: {
      Label("Periodo", systemImage: "calendar.day.timeline.left")
    }
    .help("Periodo")
  }

  var calendarButton: some View {
    Button("Calendario", systemImage: "calendar") { calendar = true }.help("Calendario")
  }

  var filterMenu: some View {
    @Bindable var model = model
    return Menu {
      Picker("Dirección", selection: $dir) {
        Label("Entradas y salidas", systemImage: "arrow.left.arrow.right").tag("")
        Label("Lo que entra", systemImage: "arrow.down.left").tag("in")
        Label("Lo que sale", systemImage: "arrow.up.right").tag("out")
      }
      Picker("Categoría", selection: $model.txnCategory) {
        Label("Todas las categorías", systemImage: "square.grid.2x2").tag("*")
        Label("Sin categoría", systemImage: "circle.dashed").tag("")
        ForEach(model.allCategories) { Label(model.categoryName($0.id), systemImage: LucideSymbols.symbol($0.icon)).tag($0.id) }
      }
      #if os(iOS)
      Divider()
      Button("Seleccionar", systemImage: "checkmark.circle") { selecting = true }
      #endif
    } label: {
      Label("Filtrar", systemImage: dir.isEmpty && model.txnCategory == "*" ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
    }
    .help("Filtrar")
  }

  /// Nothing to show: a search that finds nothing, or a period, accounts or filters without movements.
  @ViewBuilder var empty: some View {
    if query.isEmpty {
      ContentUnavailableView("Ningún movimiento", systemImage: "calendar",
                             description: Text("Prueba con otro periodo, otras cuentas u otros filtros."))
    } else {
      ContentUnavailableView.search(text: query)
    }
  }

  /// The accounts as liquid glass pills, all on to start with: a tap takes one out or puts it back, holding one shows
  /// only it. Then, for a year, month, week or day (the toolbar's «Periodo»), that period, with arrows to the one before
  /// or after and the calendar. The pills scroll edge to edge but start at `edge`, the list's margin.
  func filterBar(edge: CGFloat) -> some View {
    let accounts = model.store.accounts.filter { !$0.hidden }
    let ids = accounts.map(\.id)
    return VStack(alignment: .leading, spacing: 10) {
      if accounts.count > 1 {
        ScrollView(.horizontal, showsIndicators: false) {
          GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
              ForEach(accounts) { a in
                let on = picked.isEmpty || picked.contains(a.id)
                Button { withAnimation(.snappy) { toggle(a.id, of: ids) } } label: {
                  HStack(spacing: 5) {
                    Image(systemName: LucideSymbols.symbol(a.type.icon)).imageScale(.small)
                    Text(a.shownName)
                  }
                  .font(.subheadline.weight(.medium)).lineLimit(1)
                  .foregroundStyle(on ? Color.white : Color.primary)
                  .padding(.horizontal, 12).padding(.vertical, 7)
                  .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .glassEffect(on ? .regular.tint(.accentColor).interactive() : .regular.interactive(), in: .capsule)
                .accessibilityAddTraits(on ? .isSelected : [])
                .contextMenu {
                  Button("Solo esta cuenta", systemImage: "scope") { picked = [a.id] }
                  Button("Todas las cuentas", systemImage: "checkmark.circle") { picked = [] }
                }
              }
            }
          }
        }
        .contentMargins(.horizontal, edge, for: .scrollContent)
        .scrollClipDisabled()
      }
      if period != .all {
        HStack(spacing: 8) {
          Button { step(-1) } label: { Image(systemName: "chevron.left").frame(width: 20, height: 20) }
            .buttonStyle(.glass).buttonBorderShape(.circle).accessibilityLabel("Periodo anterior")
          Button { calendar = true } label: {
            Text(period.title(around: anchor)).font(.subheadline.weight(.semibold)).lineLimit(1).frame(maxWidth: .infinity)
          }
          .buttonStyle(.glass)
          Button { step(1) } label: { Image(systemName: "chevron.right").frame(width: 20, height: 20) }
            .buttonStyle(.glass).buttonBorderShape(.circle).accessibilityLabel("Periodo siguiente")
            .disabled(atLatest)
        }
        .padding(.horizontal, edge)
        .transition(.opacity)
      }
    }
  }

  /// The period shown takes in today: there's none after it.
  var atLatest: Bool { period.interval(around: anchor).map { $0.end > .now } ?? true }

  /// A pill tapped: from all on, all but it; the last one off, all again; all on again, none picked (so all).
  func toggle(_ id: String, of all: [String]) {
    var p = picked.isEmpty ? Set(all) : picked
    if p.contains(id) { p.remove(id) } else { p.insert(id) }
    picked = p.isEmpty || p == Set(all) ? [] : p
  }

  /// The period before (-1) or after (1).
  func step(_ n: Int) {
    guard let unit = period.unit, n < 0 || !atLatest else { return }
    withAnimation(.snappy) { anchor = Calendar.current.date(byAdding: unit, value: n, to: anchor) ?? anchor }
  }
}

/// Movimientos' period: everything, or the year, month, week or day around a date (as the user's calendar has them:
/// a week starts on their first weekday).
enum TxnPeriod: String, CaseIterable, Identifiable {
  case all, year, month, week, day
  var id: Self { self }

  var label: LocalizedStringKey {
    switch self {
    case .all: "Todo"
    case .year: "Año"
    case .month: "Mes"
    case .week: "Semana"
    case .day: "Día"
    }
  }

  var unit: Calendar.Component? {
    switch self {
    case .all: nil
    case .year: .year
    case .month: .month
    case .week: .weekOfYear
    case .day: .day
    }
  }

  func interval(around date: Date) -> DateInterval? { unit.flatMap { Calendar.current.dateInterval(of: $0, for: date) } }

  /// Its first and last days (YYYY-MM-DD); nil for everything.
  func days(around date: Date) -> (from: String, to: String)? {
    interval(around: date).map { (localDay($0.start), localDay($0.end.addingTimeInterval(-1))) }
  }

  /// «2026», «Diciembre de 2026», «15–21 dic 2026», «Jueves, 18 de diciembre de 2026».
  func title(around date: Date) -> String {
    guard let i = interval(around: date) else { return String(localized: "Todo") }
    let s = switch self {
    case .year: i.start.formatted(.dateTime.year())
    case .month: i.start.formatted(.dateTime.month(.wide).year())
    case .week: (i.start..<i.end.addingTimeInterval(-1)).formatted(.interval.day().month(.abbreviated).year())
    default: i.start.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
    }
    return s.prefix(1).uppercased() + s.dropFirst()
  }
}

/// Movimientos' calendar: a month, each day with what was spent on it (in the accounts and with the filters picked),
/// shaded the more it was; the period shown is outlined. A day moves the list to its period (from «Todo», to the day).
private struct TxnCalendar: View {
  let list: [Txn]
  @Binding var period: TxnPeriod
  @Binding var anchor: Date
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var month: String

  init(list: [Txn], period: Binding<TxnPeriod>, anchor: Binding<Date>) {
    self.list = list
    _period = period
    _anchor = anchor
    _month = State(initialValue: String(localDay(anchor.wrappedValue).prefix(7)))
  }

  /// What was spent each day of the month, in euros (as Totals): not what moved between accounts, was saved or invested.
  var spent: [String: Int] {
    let rates: DayRates = model.rates.mapValues { [(day: "", rate: $0)] }
    var out: [String: Int] = [:]
    for t in list where t.bookingDate.hasPrefix(month) && bucketOf(t, t.category) == .spending {
      if let eur = inEuros(t, rates) { out[String(t.bookingDate.prefix(10)), default: 0] -= eur }
    }
    return out
  }

  var body: some View {
    let spent = spent
    let top = max(1, spent.values.max() ?? 1)
    let total = spent.values.filter { $0 > 0 }.reduce(0, +)
    let today = localDay(.now)
    let shown = period.days(around: anchor)
    let years = Set(list.compactMap { Int($0.bookingDate.prefix(4)) } + [Int(today.prefix(4)) ?? 0]).sorted(by: >)
    let cal = Calendar.current
    let first = parseISODate("\(month)-01T12:00:00.000Z") ?? .now
    let days = cal.range(of: .day, in: .month, for: first)?.count ?? 30
    let lead = (cal.component(.weekday, from: first) - cal.firstWeekday + 7) % 7
    let symbols = cal.veryShortStandaloneWeekdaySymbols
    let weekdays = Array(symbols[(cal.firstWeekday - 1)...] + symbols[..<(cal.firstWeekday - 1)])
    let title = monthTitle(month)

    NavigationStack {
      VStack(spacing: 16) {
        HStack {
          Button { month = shiftMonth(month, -1) } label: { Image(systemName: "chevron.left").frame(width: 20, height: 20) }
            .buttonStyle(.glass).buttonBorderShape(.circle).accessibilityLabel("Mes anterior")
          Spacer()
          VStack(spacing: 2) {
            Menu {
              ForEach(years, id: \.self) { y in Button(String(y)) { month = "\(y)-\(month.suffix(2))" } }
            } label: {
              HStack(spacing: 4) {
                Text(verbatim: title.prefix(1).uppercased() + title.dropFirst()).font(.headline)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
              }
              .foregroundStyle(.primary)
            }
            .accessibilityHint(Text("Elige el año"))
            Text("Gastado: \(fmtMoney(total))").font(.caption).foregroundStyle(.secondary).privateAmount()
          }
          Spacer()
          Button { month = shiftMonth(month, 1) } label: { Image(systemName: "chevron.right").frame(width: 20, height: 20) }
            .buttonStyle(.glass).buttonBorderShape(.circle).accessibilityLabel("Mes siguiente")
            .disabled(month >= String(today.prefix(7)))
        }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
          // Negative ids, apart from the days' 1…31: a LazyVGrid keeps one cell per id, and the repeats hid days 1 to 6.
          ForEach(-7 ..< 0, id: \.self) { i in
            Text(weekdays[i + 7]).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
          }
          ForEach(-7 - lead ..< -7, id: \.self) { _ in Color.clear.frame(height: 50) }
          ForEach(1...days, id: \.self) { n in
            let d = "\(month)-\(n < 10 ? "0" : "")\(n)"
            let s = spent[d] ?? 0
            let inShown = shown.map { d >= $0.from && d <= $0.to } ?? false
            Button { go(d) } label: {
              VStack(spacing: 2) {
                Text(verbatim: "\(n)").font(.callout.weight(d == today ? .bold : .medium))
                  .foregroundStyle(d == today ? Color.accentColor : d > today ? Color.secondary : Color.primary)
                Text(verbatim: s > 0 ? "\(esNumber(max(1, (Double(s) / 100).rounded()), min: 0, max: 0))\u{00A0}€" : " ")
                  .font(.caption2.weight(.medium)).monospacedDigit().foregroundStyle(.secondary)
                  .lineLimit(1).minimumScaleFactor(0.6).privateAmount()
              }
              .frame(maxWidth: .infinity, minHeight: 50)
              // ponytail: shaded by the square root of its share of the month's top day, so one rent day doesn't wash
              // the rest out.
              .background(Color.accentColor.opacity(s > 0 ? 0.08 + 0.34 * (Double(s) / Double(top)).squareRoot() : 0), in: .rect(cornerRadius: 10))
              .overlay { if inShown { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 2) } }
              .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(s > 0 ? "\(shortDay(d)): \(fmtMoney(s))" : shortDay(d))
            .accessibilityAddTraits(inShown ? .isSelected : [])
          }
        }
        Spacer(minLength: 0)
      }
      .padding()
      .navigationTitle("Calendario")
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Hoy") { go(today) } }
        ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } }
      }
    }
    .frame(minWidth: 380, minHeight: 500)
  }

  /// The list to a day's period, or to the day itself from «Todo».
  func go(_ day: String) {
    withAnimation(.snappy) {
      anchor = parseISODate(day + "T12:00:00.000Z") ?? anchor
      if period == .all { period = .day }
    }
    dismiss()
  }
}

#if os(macOS)
extension MovimientosView {
  /// The Mac's list, as in Mail: the movements by month in a card on the left and the one selected in a card on the
  /// right; with many selected (⌘ and ⇧, ⌘A for all), what they add up to and their category; with none, what the list
  /// adds up to. The divider between the cards drags, and a double click puts it back.
  func split(_ list: [Txn], months: [(key: String, value: [Txn])], names: [String: String]) -> some View {
    HStack(spacing: 0) {
      VStack(spacing: 0) {
        HStack(spacing: 4) {
          SearchField(text: $query, prompt: String(localized: "Busca por concepto, comercio o nota"))
          Group { periodMenu; calendarButton; filterMenu }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(width: 28)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        if model.store.accounts.count(where: { !$0.hidden }) > 1 || period != .all {
          filterBar(edge: 14).padding(.bottom, 12)
        }
        Divider()
        ScrollViewReader { proxy in
          List(selection: $selection) {
            ForEach(months, id: \.key) { month, ts in
              Section(monthTitle(month)) {
                ForEach(ts) { t in TxnRow(t: t, account: names[t.account]).padding(.vertical, 2).tag(t.id).id(t.id) }
              }
            }
          }
          .scrollContentBackground(.hidden)
          .contextMenu(forSelectionType: String.self) { ids in
            if ids.count == 1, let t = list.first(where: { ids.contains($0.id) }) {
              CategoryMenu(ids: [t.id], current: t.category) { newCategory = [t.id] }
              Button("Nota, etiquetas y tipo…", systemImage: "pencil") { editing = t }
              Button("Todo con \(model.payeeName(t))", systemImage: "storefront") { openPayee = payeeKey(t) }
              Button("Comercio o persona…", systemImage: "person.crop.square") { profileOf = ProfileEditor(key: payeeKey(t)) }
            } else if !ids.isEmpty {
              CategoryMenu(ids: Array(ids)) { newCategory = Array(ids) }
            }
          }
          .overlay { if list.isEmpty { empty } }
          // A movement opened from elsewhere (Inicio): selected, and scrolled to.
          .onChange(of: model.focusTxn, initial: true) { _, id in
            guard let id else { return }
            selection = [id]
            model.focusTxn = nil
            Task { proxy.scrollTo(id, anchor: .center) }
          }
        }
      }
      .frame(width: listWidth)
      .cardPanel()
      ResizeHandle(value: $listWidth, range: 320...720, reset: 420).padding(.horizontal, 3)
      detail(list).frame(maxWidth: .infinity, maxHeight: .infinity).cardPanel()
    }
    .padding(16)
    .canvasBackground()
  }

  @ViewBuilder func detail(_ list: [Txn]) -> some View {
    if selection.count == 1, let id = selection.first {
      TxnDetailView(id: id, pane: true).id(id)
    } else {
      let picked = list.filter { selection.contains($0.id) }
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          if picked.count > 1 {
            HStack(alignment: .firstTextBaseline) {
              Text("\(picked.count) seleccionados").font(.title2.bold())
              Spacer(minLength: 12)
              Menu {
                CategoryMenu(ids: picked.map(\.id)) { newCategory = picked.map(\.id) }
              } label: {
                Label("Categoría para \(picked.count)", systemImage: "tag")
              }
              .fixedSize()
            }
            Totals(list: picked, stacked: true)
          } else if !list.isEmpty {
            Totals(list: list, stacked: true)
            Label("Elige un movimiento para verlo aquí; con ⌘ o ⇧, varios a la vez.", systemImage: "cursorarrow.click")
              .font(.footnote).foregroundStyle(.secondary)
          }
        }
        .padding(24)
        .frame(maxWidth: 620, alignment: .leading)
        .frame(maxWidth: .infinity)
      }
    }
  }
}
#endif

/// What the movements shown add up to, in euros, by what each one is (bucketOf, as Análisis): what came in, what was
/// spent, what went to savings or investments and what only moved between the user's accounts. The headline is
/// income minus spending: money saved, invested (a stock bought) or moved to another account is still the user's.
private struct Totals: View {
  let list: [Txn]
  /// One above the other even where there's room: the Mac's movement pane.
  var stacked = false
  @Environment(AppModel.self) private var model
  #if os(iOS)
  @Environment(\.horizontalSizeClass) private var sizeClass
  var wide: Bool { sizeClass == .regular && !stacked }
  #else
  var wide: Bool { !stacked }
  #endif

  var body: some View {
    // ponytail: today's rate for every day (the sync carries no `eur`; the web converts each at its own day's rate).
    // On the device there are no rates: other currencies are added up apart.
    let rates: DayRates = model.rates.mapValues { [(day: "", rate: $0)] }
    let by = Dictionary(grouping: list) { bucketOf($0, $0.category) }
    let sums = [Bucket.income, .spending, .saving, .transfer].map { inOutEuros(by[$0] ?? [], rates) }
    let (income, spent, saved) = (sums[0].in + sums[0].out, -(sums[1].in + sums[1].out), -(sums[2].in + sums[2].out))
    let moved = sums[3], net = income - spent
    let converted = Set(sums.flatMap(\.converted)).sorted(), missing = Set(sums.flatMap(\.missing)).sorted()
    let apart = inOut(list.filter { missing.contains($0.currency) && [.income, .spending].contains(bucketOf($0, $0.category)) }.map { ($0.amount, $0.currency) })

    VStack(alignment: .leading, spacing: 12) {
      // Side by side where there's room (the Mac, an iPad), else one above the other.
      let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 32)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 18))
      layout {
        headline(net, income: income, spent: spent, approx: !converted.isEmpty).frame(maxWidth: .infinity, alignment: .leading)
        breakdown(income: income, spent: spent, saved: saved, moved: moved).frame(maxWidth: wide ? 420 : .infinity)
      }
      if !converted.isEmpty || !apart.isEmpty {
        VStack(alignment: .leading, spacing: 6) {
          ForEach(apart, id: \.currency) { s in
            HStack {
              Text("Aparte, en \(s.currency)")
              Spacer(minLength: 8)
              MoneyText(minor: s.in + s.out, currency: s.currency, signed: true).monospacedDigit()
            }
          }
          if !converted.isEmpty {
            Text("Lo que está en \(converted.joined(separator: ", ")), en euros al cambio de hoy.")
          }
        }
        .font(.caption).foregroundStyle(.secondary)
      }
    }
    .padding(.vertical, 6)
  }

  func headline(_ net: Int, income: Int, spent: Int, approx: Bool) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      VStack(alignment: .leading, spacing: 2) {
        Text("Ingresos menos gastos").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
        HStack(alignment: .firstTextBaseline, spacing: 4) {
          if approx { Text(verbatim: "≈").font(.title2.weight(.semibold)).foregroundStyle(.secondary).accessibilityHidden(true) }
          MoneyText(minor: net, signed: true).font(.system(.largeTitle, design: .rounded).bold()).moneyTone(net)
            .lineLimit(1).minimumScaleFactor(0.6)
        }
        Text(span).font(.footnote).foregroundStyle(.secondary)
      }
      if income > 0 {
        GeometryReader { g in
          HStack(spacing: 2) {
            Rectangle().fill(Color.accentColor).frame(width: g.size.width * min(1, Double(max(spent, 0)) / Double(income)))
            Rectangle().fill(Color.green.opacity(0.35))
          }
        }
        .frame(height: 8).clipShape(.capsule).privateAmount().accessibilityHidden(true)
        Text("Has gastado el \(esNumber((Double(max(spent, 0)) / Double(income) * 100).rounded(), min: 0, max: 0)) % de lo que ha entrado.")
          .font(.caption).foregroundStyle(.secondary).privateAmount()
      }
    }
  }

  func breakdown(income: Int, spent: Int, saved: Int, moved: (in: Int, out: Int, converted: [String], missing: [String])) -> some View {
    // Between two of the user's accounts in the app, what leaves one reaches the other; what's left over came from
    // (or went to) an account that isn't here: hidden, or not in the app.
    let outside = moved.in + moved.out
    // Only what there is: a list filtered to what goes out has no «Ingresos».
    let rows = [
      income != 0 ? FlowRow(title: "Ingresos", icon: "arrow.down.left", tint: .green, minor: income) : nil,
      spent != 0 ? FlowRow(title: "Gastos", icon: "arrow.up.right", tint: .accentColor, minor: spent) : nil,
      saved != 0 ? FlowRow(title: "Ahorro e inversión", note: Text("Sigue siendo tuyo: no es un gasto"), icon: "banknote", tint: .blue, minor: saved) : nil,
      moved.in != 0 || moved.out != 0
        ? FlowRow(title: "Entre tus cuentas", note: outside > 0 ? Text("\(fmtMoney(outside)) vienen de cuentas que no ves aquí")
                    : outside < 0 ? Text("\(fmtMoney(-outside)) fueron a cuentas que no ves aquí") : Text("Solo cambia de cuenta"),
                  icon: "arrow.left.arrow.right", tint: .secondary, minor: max(moved.in, -moved.out)) : nil
    ].compactMap { $0 }
    return VStack(spacing: 0) {
      ForEach(rows.indices, id: \.self) { i in
        if i > 0 { Divider().padding(.leading, 40) }
        rows[i]
      }
    }
  }

  /// "2.331 movimientos · mar 2023 – dic 2026" (the list is newest first).
  var span: String {
    let month = { (d: String) in parseISODate(String(d.prefix(7)) + "-15T12:00:00.000Z")?.formatted(.dateTime.month(.abbreviated).year()) ?? d }
    let count = String(localized: "\(list.count) movimientos")
    guard let last = list.first?.bookingDate, let first = list.last?.bookingDate else { return count }
    let from = month(first), to = month(last)
    return from == to ? "\(count) · \(to)" : "\(count) · \(from) – \(to)"
  }
}

/// One line of Totals' breakdown: an icon in its colour, what it is (and why it doesn't count, for money that's still
/// the user's), and its amount.
private struct FlowRow: View {
  let title: LocalizedStringKey
  var note: Text?
  let icon: String
  let tint: Color
  let minor: Int
  var body: some View {
    FlexStack {
      HStack(spacing: 12) {
        Image(systemName: icon).font(.footnote.weight(.bold)).foregroundStyle(tint)
          .frame(width: 28, height: 28).background(tint.opacity(0.14), in: .circle).accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 1) {
          Text(title).font(.subheadline.weight(.medium))
          if let note { note.font(.caption).foregroundStyle(.secondary).privateAmount() }
        }
        .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      // Its whole width, always: the label wraps instead. (Left to shrink, a List row that changes size can leave it
      // at half size.)
      MoneyText(minor: minor).font(.subheadline.weight(.semibold)).monospacedDigit().fixedSize()
        .foregroundStyle(tint == .green ? AnyShapeStyle(.green) : tint == .secondary ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
    }
    .padding(.vertical, 8)
    .accessibilityElement(children: .combine)
  }
}

struct TxnRow: View {
  let t: Txn
  let account: String?
  @Environment(AppModel.self) private var model

  var body: some View {
    let cat = model.category(t.category)
    let moving = bucketOf(t, t.category) == .transfer
    FlexStack {
      HStack(spacing: 12) {
        PayeeAvatar(key: payeeKey(t), icon: moving ? "arrow-left-right" : cat?.icon ?? "circle-dashed", tint: moving ? .secondary : cat?.tint ?? .secondary)
        VStack(alignment: .leading, spacing: 2) {
          // Bank text (or its profile's name): shown as it is, never as markup.
          Text(verbatim: model.payeeName(t)).font(.body.weight(.medium)).lineLimit(1)
          HStack(spacing: 4) {
            Text(shortDay(t.bookingDate))
            Text(verbatim: "· \(moving ? String(localized: "Entre tus cuentas") : model.categoryLine(t))")
            if let account { Text(verbatim: "· \(account)") }
            if t.status == "pending" { Text("· pendiente") }
            if !t.note.isEmpty { Image(systemName: "note.text").accessibilityLabel("Con nota") }
          }
          .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
        }
      }
      Spacer(minLength: 8)
      VStack(alignment: .trailing, spacing: 2) {
        MoneyText(minor: t.amount, currency: t.currency, signed: true).font(.body.weight(.semibold))
          .foregroundStyle(moving ? AnyShapeStyle(.secondary) : t.amount > 0 ? AnyShapeStyle(.green) : AnyShapeStyle(.primary))
        if let o = t.original { MoneyText(minor: o.amount, currency: o.currency).font(.caption).foregroundStyle(.secondary) }
      }
    }
    .contentShape(.rect)
  }
}

/// One movement: what the bank says, then what the user can change (saved as it changes: TxnClassifier).
struct TxnEditor: View {
  let txn: Txn
  let account: String?
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var profile: ProfileEditor?

  var body: some View {
    NavigationStack {
      Form {
        Section {
          VStack(alignment: .leading, spacing: 6) {
            MoneyText(minor: txn.amount, currency: txn.currency, signed: true).font(.title.bold()).moneyTone(txn.amount)
            if let o = txn.original {
              Text("Pagado en \(o.currency): \(fmtMoney(o.amount, o.currency))").font(.subheadline).foregroundStyle(.secondary).privateAmount()
            }
          }
          LabeledContent("Fecha", value: shortDay(txn.bookingDate) + atTime(txn))
          if let v = txn.valueDate, v != txn.bookingDate { LabeledContent("Fecha valor", value: shortDay(v)) }
          if let account { LabeledContent("Cuenta", value: account) }
          LabeledContent("Concepto") { Text(verbatim: txn.description).multilineTextAlignment(.trailing) }
          Button { profile = ProfileEditor(key: payeeKey(txn)) } label: {
            LabeledContent("Comercio o persona") {
              HStack(spacing: 8) {
                VStack(alignment: .trailing, spacing: 1) {
                  Text(verbatim: model.payeeName(txn)).foregroundStyle(.primary)
                  if model.payeeName(txn) != payeeOf(txn) { Text(verbatim: payeeOf(txn)).font(.caption).foregroundStyle(.secondary) }
                }
                PayeeAvatar(key: payeeKey(txn), icon: "storefront", size: 28)
              }
            }
          }
          .buttonStyle(.plain)
          if txn.status == "pending" { LabeledContent("Estado", value: String(localized: "Pendiente")) }
        }
        TxnClassifier(txn: txn, inForm: true)
      }
      .formStyle(.grouped)
      .navigationTitle("Movimiento")
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } }
      }
      .sheet(item: $profile) { $0 }
    }
    .frame(minWidth: 380, minHeight: 480)
  }
}

#Preview("Movimientos") {
  MovimientosView().environment(AppModel.preview())
}

#if os(iOS)
/// Where the bar of a selection goes. (The Mac selects in its list, as Mail does.)
@MainActor private var selectionBar: ToolbarItemPlacement { .bottomBar }
#endif
