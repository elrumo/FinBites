import FinanceCore
import FinanceData
import FinanceUI
import SwiftUI

/// Movimientos (movimientos.vue): every movement of the accounts not hidden, by month, with search and filters.
/// Tapping one opens its page (Payee.swift); holding it gives its category (or a new one), its editor and its payee;
/// «Seleccionar» files many at once. A category chosen here is the user's: nothing (a sync, a rule, the AI) changes it.
struct MovimientosView: View {
  var embedded = false
  @Environment(AppModel.self) private var model
  @State private var query = ""
  /// The account shown ("" for all): opened on one from the assistant's link (ChatLink).
  @State var account = ""
  @State private var dir = ""
  @State private var editing: Txn?
  @State private var selecting = false
  @State private var selection = Set<String>()
  @State private var newCategory: [String]?
  @State private var openPayee: String?
  @State private var profileOf: ProfileEditor?
  #if os(macOS)
  @State private var sort = [KeyPathComparator(\Txn.bookingDate, order: .reverse)]
  @State private var opened: String?
  #endif

  var body: some View {
    if embedded { content } else { NavigationStack { content } }
  }

  var shown: [Txn] {
    let q = jsFold(query.trimmingCharacters(in: .whitespaces))
    let all = model.countedTransactions
    if account.isEmpty && dir.isEmpty && model.txnCategory == "*" && q.isEmpty { return all }
    let found = model.search(q)
    return all.filter { t in
      (account.isEmpty || t.account == account)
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
        table(list, names: names)
        #else
        List(selection: $selection) {
          Section { Totals(list: list) }
          if list.isEmpty {
            ContentUnavailableView.search(text: query)
          }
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
        #endif
      }
    }
    .navigationTitle("Movimientos")
    .navigationSubtitle(selecting ? String(localized: "\(selection.count) seleccionados") : String(localized: "Todo lo que entra y sale"))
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
        ToolbarItemGroup(placement: .primaryAction) {
          Menu {
            Picker("Cuenta", selection: $account) {
              Text("Todas las cuentas").tag("")
              ForEach(model.store.accounts.filter { !$0.hidden }) { Text($0.shownName).tag($0.id) }
            }
            Picker("Dirección", selection: $dir) {
              Text("Entradas y salidas").tag("")
              Text("Lo que entra").tag("in")
              Text("Lo que sale").tag("out")
            }
            Picker("Categoría", selection: $model.txnCategory) {
              Text("Todas las categorías").tag("*")
              Text("Sin categoría").tag("")
              ForEach(model.allCategories) { Text(model.categoryName($0.id)).tag($0.id) }
            }
            #if os(iOS)
            Divider()
            Button("Seleccionar", systemImage: "checkmark.circle") { selecting = true }
            #endif
          } label: {
            Label("Filtrar", systemImage: account.isEmpty && dir.isEmpty && model.txnCategory == "*" ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
          }
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) { AddMenu() }
      }
    }
    .accountButton()
    .refreshable { await model.store.refresh() }
    .task { await model.loadCategories(); await model.loadProfiles() }
    .sheet(item: $editing) { t in TxnEditor(txn: t, account: names[t.account]) }
    .navigationDestination(item: $openPayee) { PayeeView(key: $0) }
    #if os(macOS)
    .navigationDestination(item: $opened) { TxnDetailView(id: $0) }
    #endif
    .sheet(item: $profileOf) { $0 }
    .newCategoryAlert(for: $newCategory)
    .onChange(of: model.store.transactions) { if selecting { selection = selection.intersection(Set(model.store.transactions.map(\.id))) } }
  }
}

#if os(macOS)
extension MovimientosView {
  /// The Mac's list: a table with sortable columns, many rows selected with ⌘ and ⇧ (⌘A for all), a context menu for
  /// one row or the whole selection, and a double-click (or ↩) to open one.
  func table(_ list: [Txn], names: [String: String]) -> some View {
    let rows = sort == [KeyPathComparator(\Txn.bookingDate, order: .reverse)] ? list : list.sorted(using: sort)
    return VStack(spacing: 0) {
      Totals(list: list).padding(.horizontal, 20).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
      Divider()
      Table(rows, selection: $selection, sortOrder: $sort) {
        TableColumn("Fecha", value: \.bookingDate) { t in Text(shortDay(t.bookingDate)).monospacedDigit().foregroundStyle(.secondary) }
          .width(min: 96, ideal: 104, max: 140)
        TableColumn("Comercio o persona") { t in
          let moving = bucketOf(t, t.category) == .transfer
          let cat = model.category(t.category)
          HStack(spacing: 8) {
            PayeeAvatar(key: payeeKey(t), icon: moving ? "arrow-left-right" : cat?.icon ?? "circle-dashed", tint: moving || cat == nil ? .secondary : .accentColor, size: 20)
            Text(verbatim: model.payeeName(t)).lineLimit(1)
            if t.status == "pending" { Text("Pendiente").font(.caption).foregroundStyle(.secondary) }
            if !t.note.isEmpty { Image(systemName: "note.text").foregroundStyle(.secondary).help(t.note) }
          }
        }
        .width(min: 180, ideal: 280)
        TableColumn("Categoría") { t in
          Text(verbatim: bucketOf(t, t.category) == .transfer ? String(localized: "Entre tus cuentas") : model.categoryLine(t))
            .foregroundStyle(t.category == nil ? .secondary : .primary).lineLimit(1)
        }
        .width(min: 110, ideal: 160)
        TableColumn("Cuenta") { t in Text(verbatim: names[t.account] ?? "").foregroundStyle(.secondary).lineLimit(1) }
          .width(min: 90, ideal: 140)
        TableColumn("Importe", value: \.amount) { t in
          MoneyText(minor: t.amount, currency: t.currency, signed: true).monospacedDigit()
            .foregroundStyle(bucketOf(t, t.category) == .transfer ? AnyShapeStyle(.secondary) : t.amount > 0 ? AnyShapeStyle(.green) : AnyShapeStyle(.primary))
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .width(min: 90, ideal: 120, max: 180)
      }
      .contextMenu(forSelectionType: String.self) { ids in
        if ids.count == 1, let t = list.first(where: { ids.contains($0.id) }) {
          Button("Abrir", systemImage: "arrow.up.forward.square") { opened = t.id }
          CategoryMenu(ids: [t.id], current: t.category) { newCategory = [t.id] }
          Button("Nota, etiquetas y tipo…", systemImage: "pencil") { editing = t }
          Button("Todo con \(model.payeeName(t))", systemImage: "storefront") { openPayee = payeeKey(t) }
          Button("Comercio o persona…", systemImage: "person.crop.square") { profileOf = ProfileEditor(key: payeeKey(t)) }
        } else if !ids.isEmpty {
          CategoryMenu(ids: Array(ids)) { newCategory = Array(ids) }
        }
      } primaryAction: { ids in
        if ids.count == 1 { opened = ids.first }
      }
      .searchable(text: $query, prompt: Text("Busca por concepto, comercio o nota"))
      .overlay { if list.isEmpty { ContentUnavailableView.search(text: query) } }
    }
  }
}
#endif

/// What the movements shown add up to, in euros, by what each one is (bucketOf, as Análisis): what came in, what was
/// spent, what went to savings or investments and what only moved between the user's accounts. The headline is
/// income minus spending: money saved, invested (a stock bought) or moved to another account is still the user's.
private struct Totals: View {
  let list: [Txn]
  @Environment(AppModel.self) private var model
  #if os(iOS)
  @Environment(\.horizontalSizeClass) private var sizeClass
  var wide: Bool { sizeClass == .regular }
  #else
  let wide = true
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
        PayeeAvatar(key: payeeKey(t), icon: moving ? "arrow-left-right" : cat?.icon ?? "circle-dashed", tint: moving ? .secondary : cat == nil ? .secondary : .accentColor)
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
          LabeledContent("Fecha", value: shortDay(txn.bookingDate))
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

/// Where the bar of a selection goes: at the bottom on iOS, with the window's other buttons on the Mac.
@MainActor private var selectionBar: ToolbarItemPlacement {
  #if os(iOS)
  .bottomBar
  #else
  .secondaryAction
  #endif
}
