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
  @State private var account = ""
  @State private var dir = ""
  @State private var editing: Txn?
  @State private var selecting = false
  @State private var selection = Set<String>()
  @State private var newCategory: [String]?
  @State private var openPayee: String?
  @State private var profileOf: ProfileEditor?

  var body: some View {
    if embedded { content } else { NavigationStack { content } }
  }

  var shown: [Txn] {
    let q = jsFold(query.trimmingCharacters(in: .whitespaces))
    let all = model.countedTransactions
    if account.isEmpty && dir.isEmpty && model.txnCategory == "*" && q.isEmpty { return all }
    return all.filter { t in
      (account.isEmpty || t.account == account)
        && (dir.isEmpty || (dir == "in" ? t.amount > 0 : t.amount < 0))
        && (model.txnCategory == "*" || (t.category ?? "") == model.txnCategory)
        && model.matches(t, folded: q)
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
                    TxnRow(t: t, account: names[t.account]).padding().frame(width: 340)
                  }
              }
            }
          }
        }
        #if os(iOS)
        .environment(\.editMode, .constant(selecting ? .active : .inactive))
        #endif
        .searchable(text: $query, prompt: Text("Busca por concepto, comercio o nota"))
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
            Divider()
            Button("Seleccionar", systemImage: "checkmark.circle") { selecting = true }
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
    .sheet(item: $profileOf) { $0 }
    .newCategoryAlert(for: $newCategory)
    .onChange(of: model.store.transactions) { if selecting { selection = selection.intersection(Set(model.store.transactions.map(\.id))) } }
  }
}

/// What came in and went out of the movements shown, per currency, without the money that only moved between the
/// user's own accounts (filed Transferencias, or a transfer): that's «Entre tus cuentas», apart.
private struct Totals: View {
  let list: [Txn]
  var body: some View {
    let moving = list.filter { bucketOf($0, $0.category) == .transfer }
    let ids = Set(moving.map(\.id))
    let sums = inOut(list.filter { !ids.contains($0.id) }.map { ($0.amount, $0.currency) })
    let moved = inOut(moving.map { ($0.amount, $0.currency) })
    VStack(alignment: .leading, spacing: 12) {
      Text("\(list.count) movimientos").font(.subheadline).foregroundStyle(.secondary)
      ForEach(sums, id: \.currency) { s in
        VStack(alignment: .leading, spacing: 10) {
          MoneyText(minor: s.in + s.out, currency: s.currency, signed: true).font(.largeTitle.bold()).moneyTone(s.in + s.out)
            .accessibilityLabel(Text("Neto"))
          HStack(spacing: 10) {
            Figure(title: "Entradas", icon: "arrow.down.left", minor: s.in, currency: s.currency, tint: .green)
            Figure(title: "Salidas", icon: "arrow.up.right", minor: -s.out, currency: s.currency, tint: .primary)
          }
        }
      }
      ForEach(moved.filter { $0.out != 0 }, id: \.currency) { m in
        Label {
          HStack(spacing: 4) {
            Text("Entre tus cuentas:")
            MoneyText(minor: -m.out, currency: m.currency)
            Text("· no cuenta como gasto")
          }
        } icon: { Image(systemName: "arrow.left.arrow.right") }
        .font(.footnote).foregroundStyle(.secondary)
      }
    }
    .padding(.vertical, 4)
  }
}

private struct Figure: View {
  let title: LocalizedStringKey
  let icon: String
  let minor: Int
  let currency: String
  let tint: Color
  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: icon).font(.caption.weight(.bold)).foregroundStyle(tint == .primary ? Color.secondary : tint)
        .frame(width: 24, height: 24).background((tint == .primary ? Color.secondary : tint).opacity(0.12), in: .circle)
      VStack(alignment: .leading, spacing: 0) {
        Text(title).font(.caption).foregroundStyle(.secondary)
        MoneyText(minor: minor, currency: currency).font(.subheadline.weight(.semibold)).foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.7)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(10)
    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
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
            Text(verbatim: "· \(moving ? String(localized: "Entre tus cuentas") : model.categoryName(t.category))")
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

/// One movement: what the bank says, then what the user can change.
struct TxnEditor: View {
  let txn: Txn
  let account: String?
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var cat = ""
  @State private var note = ""
  @State private var profile: ProfileEditor?
  @State private var tags = ""
  @State private var kind = TxnKind.payment
  @State private var error: String?
  @State private var saving = false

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
        Section {
          Picker("Categoría", selection: $cat) {
            Text("Sin categoría").tag("")
            ForEach(model.allCategories) { Label(model.categoryName($0.id), systemImage: LucideSymbols.symbol($0.icon)).tag($0.id) }
          }
          Picker("Tipo de movimiento", selection: $kind) {
            ForEach(TxnKind.allCases, id: \.self) { Text(loc($0.label)).tag($0) }
          }
          TextField("Nota", text: $note, axis: .vertical)
          LabeledContent("Etiquetas") { TextField("Etiquetas", text: $tags, prompt: Text("viaje, regalo")).multilineTextAlignment(.trailing) }
        } footer: {
          if txn.categorySource == "user" { Text("La categoría la elegiste tú: no la cambia nadie más.") }
        }
        if let error { Section { Text(error).foregroundStyle(.red) } }
      }
      .formStyle(.grouped)
      .navigationTitle("Movimiento")
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) { Button("Guardar") { save() }.disabled(saving) }
      }
      .onAppear {
        cat = txn.category ?? ""; note = txn.note; tags = txn.tags.joined(separator: ", "); kind = txn.kind
      }
      .sheet(item: $profile) { $0 }
    }
    .frame(minWidth: 380, minHeight: 480)
  }

  func save() {
    var body = JSONObject()
    if cat != (txn.category ?? "") { body["category"] = .string(cat) }
    if note != txn.note { body["note"] = .string(note) }
    let list = tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    if list != txn.tags { body["tags"] = .array(list.map(JSONValue.string)) }
    if kind != txn.kind { body["kind"] = .string(kind.rawValue) }
    guard !body.keys.isEmpty else { return dismiss() }
    saving = true
    Task {
      do {
        _ = try await model.store.edit(transactions: [txn.id], .object(body))
        dismiss()
      } catch {
        self.error = error.localizedDescription
      }
      saving = false
    }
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
