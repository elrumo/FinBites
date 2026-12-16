import FinanceCore
import FinanceData
import FinanceUI
import SwiftUI

/// Movimientos (movimientos.vue): every movement of the accounts not hidden, by month, with search and filters.
/// Tapping one edits its category, note, tags and kind; a category chosen here is the user's, and nothing (a bank's
/// sync, a rule, the AI) changes it again.
struct MovimientosView: View {
  var embedded = false
  @Environment(AppModel.self) private var model
  @State private var query = ""
  @State private var account = ""
  @State private var dir = ""
  @State private var categoryFilter = "*"
  @State private var editing: Txn?
  @State private var importing = false

  var body: some View {
    if embedded { content } else { NavigationStack { content } }
  }

  var shown: [Txn] {
    let accounts = model.store.accounts
    let hidden = Set(accounts.filter(\.hidden).map(\.id))
    let q = jsFold(query.trimmingCharacters(in: .whitespaces))
    return model.store.transactions.filter { t in
      !hidden.contains(t.account)
        && (account.isEmpty || t.account == account)
        && (dir.isEmpty || (dir == "in" ? t.amount > 0 : t.amount < 0))
        && (categoryFilter == "*" || (t.category ?? "") == categoryFilter)
        && (q.isEmpty || [t.description, t.counterparty, t.note].contains { jsFold($0).contains(q) })
    }
  }

  var content: some View {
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
          Button("Importar extracto") { importing = true }.buttonStyle(.borderedProminent)
        }
      } else {
        List {
          Section { Totals(list: list) }
          if list.isEmpty {
            ContentUnavailableView.search(text: query)
          }
          ForEach(months, id: \.key) { month, ts in
            Section(monthTitle(month)) {
              ForEach(ts) { t in
                Button { editing = t } label: { TxnRow(t: t, account: names[t.account]) }
                  .buttonStyle(.plain)
              }
            }
          }
        }
        .searchable(text: $query, prompt: Text("Busca por concepto, comercio o nota"))
      }
    }
    .navigationTitle("Movimientos")
    .navigationSubtitle(String(localized: "Todo lo que entra y sale"))
    .toolbar {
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
          Picker("Categoría", selection: $categoryFilter) {
            Text("Todas las categorías").tag("*")
            Text("Sin categoría").tag("")
            ForEach(TXN_CATEGORIES) { Text(loc($0.label)).tag($0.id) }
          }
        } label: {
          Label("Filtrar", systemImage: account.isEmpty && dir.isEmpty && categoryFilter == "*" ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
        Button { importing = true } label: { Label("Importar extracto", systemImage: "square.and.arrow.down") }
      }
    }
    .refreshable { await model.store.refresh() }
    .sheet(item: $editing) { t in TxnEditor(txn: t, account: names[t.account]) }
    .sheet(isPresented: $importing) { ImportSheet(account: nil) }
  }
}

/// What came in and went out, per currency, of the movements shown.
private struct Totals: View {
  let list: [Txn]
  var body: some View {
    let sums = inOut(list.map { ($0.amount, $0.currency) })
    VStack(alignment: .leading, spacing: 6) {
      Text("\(list.count) movimientos").font(.subheadline).foregroundStyle(.secondary)
      ForEach(sums, id: \.currency) { s in
        HStack(alignment: .top) {
          Figure(title: "Entra", minor: s.in, currency: s.currency, signed: true).foregroundStyle(.green)
          Spacer()
          Figure(title: "Sale", minor: -s.out, currency: s.currency)
          Spacer()
          Figure(title: "Neto", minor: s.in + s.out, currency: s.currency, signed: true)
        }
      }
    }
  }
}

private struct Figure: View {
  let title: LocalizedStringKey
  let minor: Int
  let currency: String
  var signed = false
  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(title).font(.caption).foregroundStyle(.secondary)
      MoneyText(minor: minor, currency: currency, signed: signed).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
    }
  }
}

struct TxnRow: View {
  let t: Txn
  let account: String?

  var body: some View {
    let cat = category(t.category)
    FlexStack {
      HStack(spacing: 12) {
        IconBadge(lucide: cat?.icon ?? "circle-dashed", tint: cat == nil ? .secondary : .accentColor)
        VStack(alignment: .leading, spacing: 2) {
          // Bank text: shown as it is, never as markup.
          Text(verbatim: t.counterparty.isEmpty ? t.description : t.counterparty).font(.body.weight(.medium)).lineLimit(1)
          HStack(spacing: 4) {
            Text(shortDay(t.bookingDate))
            if let account { Text(verbatim: "· \(account)") }
            if t.status == "pending" { Text("· pendiente") }
            if !t.note.isEmpty { Image(systemName: "note.text").accessibilityLabel("Con nota") }
          }
          .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
        }
      }
      Spacer(minLength: 8)
      VStack(alignment: .trailing, spacing: 2) {
        MoneyText(minor: t.amount, currency: t.currency, signed: true).font(.body.weight(.semibold)).moneyTone(t.amount)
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
          if !txn.counterparty.isEmpty { LabeledContent("Comercio o persona") { Text(verbatim: txn.counterparty) } }
          if txn.status == "pending" { LabeledContent("Estado", value: String(localized: "Pendiente")) }
        }
        Section {
          Picker("Categoría", selection: $cat) {
            Text("Sin categoría").tag("")
            ForEach(TXN_CATEGORIES) { Label(loc($0.label), systemImage: LucideSymbols.symbol($0.icon)).tag($0.id) }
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
