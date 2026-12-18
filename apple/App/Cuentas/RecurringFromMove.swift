import Charts
import FinanceCore
import FinanceData
import FinanceUI
import SwiftUI

/// Which recurring payment a payment out counts for, by what the user said (`rules` of GET /api/recurring, as
/// shared/utils/analysis.ts recurringOf): its payee's key, or the one it's another name of; "" when that one's amounts
/// or first day leave it out. `eur`: what it cost in euro cents, positive.
func recurringKey(_ rules: JSONValue?) -> (_ t: Txn, _ eur: Int) -> String {
  var alias: [String: String] = [:]
  for (k, r) in rules?.object ?? JSONObject() { for o in r["keys"]?.array ?? [] { if let o = o.string { alias[o] = k } } }
  return { t, eur in
    let own = merchantKey(t)
    let key = alias[own] ?? own
    let rule = rules?[key]
    if let from = rule?["from"]?.string, t.bookingDate < from { return "" }
    if let amounts = rule?["amounts"]?.array?.compactMap(\.number), !amounts.isEmpty,
       !amounts.contains(where: { Double(abs(eur - Int($0))) <= max(2, $0 * 0.03) }) { return "" }
    return key
  }
}

/// A payment out of any account or card the user counts (not the hidden ones), to make a recurring payment of: newest
/// first, found as Movimientos finds them.
struct MovePicker: View {
  let pick: (Txn) -> Void
  @Environment(AppModel.self) private var model
  @State private var query = ""

  var body: some View {
    let found = model.search(jsFold(query.trimmingCharacters(in: .whitespaces)))
    let names = Dictionary(model.store.accounts.map { ($0.id, $0.shownName) }) { a, _ in a }
    // ponytail: the newest 200 that match; a search finds older ones.
    let ts = Array(model.countedTransactions.lazy.filter { $0.amount < 0 && bucketOf($0, $0.category) != .transfer && found($0) }.prefix(200))
    List(ts) { t in
      Button { pick(t) } label: { TxnRow(t: t, account: names[t.account]).contentShape(.rect) }.buttonStyle(.plain)
    }
    .overlay { if ts.isEmpty { ContentUnavailableView.search(text: query) } }
    .searchable(text: $query, prompt: Text("Busca por concepto, comercio o nota"))
    .navigationTitle("Elegir un movimiento")
  }
}

/// Another name the bank gives the same merchant: the first words, of 5 letters or more, the same or one the start of
/// the other («disney plus» and «disneyplus», «amazon prime» and «amazon»). ponytail: a guess the user confirms with a
/// switch, never on its own.
func sameMerchant(_ a: String, _ b: String) -> Bool {
  guard let x = a.split(separator: " ").first, let y = b.split(separator: " ").first, min(x.count, y.count) >= 5 else { return a == b }
  return x.hasPrefix(y) || y.hasPrefix(x)
}

/// A merchant's payments of about one price (within 3 %, as the server counts them), oldest first.
private struct PriceGroup: Identifiable {
  let id: Int
  var ts: [(t: Txn, eur: Int)]
}

/// A payment out made a recurring payment (PUT /api/recurring): how often, whether its payee's earlier payments of the
/// same price count too, and which of its other prices are the same payment (its price over time). The payee's other
/// payments, like other purchases at a shop, are left out (`amounts`); its other names that are picked join it (`keys`).
struct RecurringFromMove: View {
  let t: Txn
  /// The user's say so far (`rules` of GET /api/recurring): the names already joined to it stay.
  let rules: JSONValue?
  /// Back to the list of movements, when it was picked from one.
  var back: (() -> Void)? = nil
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var every: String?
  @State private var past = true
  @State private var others: Set<Int> = []
  @State private var saving = false

  var body: some View {
    let own = merchantKey(t)
    // One already joined to another recurring payment is a payment of that one.
    let key = rules?.object?.first { $0.value["keys"]?.array?.contains(.string(own)) == true }?.key ?? own
    let joined = (rules?[key]?["keys"]?.array ?? []).compactMap(\.string)
    let rates: DayRates = model.rates.mapValues { [(day: "", rate: $0)] }
    let eur = { (t: Txn) in -(inEuros(t, rates) ?? t.eur ?? t.amount) }
    let groups = priceGroups(model.countedTransactions.filter { t in
      t.amount < 0 && bucketOf(t, t.category) != .transfer && { k in sameMerchant(k, own) || k == key || joined.contains(k) }(merchantKey(t))
    }.map { ($0, eur($0)) })
    let mine = groups.first { g in g.ts.contains { $0.t.id == t.id } } ?? PriceGroup(id: eur(t), ts: [(t, eur(t))])
    let rest = groups.filter { $0.id != mine.id }
    let before = mine.ts.filter { $0.t.bookingDate < t.bookingDate }
    let shown = every ?? guessEvery(mine.ts.map(\.t.bookingDate))
    let account = model.store.accounts.first { $0.id == t.account }?.shownName

    Form {
      Section {
        TxnRow(t: t, account: account)
        Picker("Cada cuánto", selection: Binding { shown } set: { every = $0 }) {
          ForEach(EVERY_LABELS, id: \.0) { Text($0.1).tag($0.0) }
        }
        if let back { Button("Elegir otro movimiento", systemImage: "arrow.uturn.backward", action: back).font(.subheadline) }
      }
      if let first = before.first {
        Section {
          Toggle(isOn: $past) {
            VStack(alignment: .leading, spacing: 2) {
              Text("Contar los pagos anteriores iguales")
              Text("\(before.count) desde el \(shortDay(first.t.bookingDate))").font(.footnote).foregroundStyle(.secondary)
            }
          }
        } header: {
          Text("Pagos anteriores")
        } footer: {
          Text("Los pagos del mismo importe a este comercio que ya están en tus movimientos cuentan como suyos: en el calendario, el historial y los totales.")
        }
      }
      if !rest.isEmpty {
        Section {
          ForEach(rest) { g in
            Toggle(isOn: Binding { others.contains(g.id) } set: { if $0 { others.insert(g.id) } else { others.remove(g.id) } }) {
              VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                  MoneyText(minor: g.id)
                  // Under another name: which.
                  let names = Set(g.ts.filter { merchantKey($0.t) != own }.map { model.payeeName($0.t) }).sorted()
                  if !names.isEmpty { Text(verbatim: "· " + names.joined(separator: ", ")).foregroundStyle(.secondary).lineLimit(1) }
                }
                Text("\(g.ts.count) pagos · \(shortDay(g.ts.first?.t.bookingDate ?? "")) – \(shortDay(g.ts.last?.t.bookingDate ?? ""))")
                  .font(.footnote).foregroundStyle(.secondary)
              }
            }
          }
        } header: {
          Text("Otros importes del mismo comercio")
        } footer: {
          Text("Si es el mismo pago con otro precio, actívalo y verás cómo ha cambiado. Los que no, como otras compras, no cuentan.")
        }
      }
    }
    .formStyle(.grouped)
    .navigationTitle("Nuevo pago periódico")
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .toolbar {
      ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
      ToolbarItem(placement: .confirmationAction) {
        Button("Guardar") {
          let picked = [mine] + rest.filter { others.contains($0.id) }
          // Its names: its own, those joined before, and those of the prices picked.
          let names = Set([key] + joined + picked.flatMap(\.ts).map { merchantKey($0.t) })
          // Every payment under those names counts (a price rise later too), unless some aren't it.
          let all = picked.reduce(0) { $0 + $1.ts.count } == groups.flatMap(\.ts).filter { names.contains(merchantKey($0.t)) }.count
          // ponytail: the 20 commonest prices (the server keeps 20); a card charge in another currency moves a little.
          let counts = Dictionary(picked.flatMap(\.ts).map { ($0.eur, 1) }, uniquingKeysWith: +)
          let amounts = all ? [] : counts.sorted { $0.value > $1.value }.prefix(20).map { JSONValue.number(Double($0.key)) }
          saving = true
          Task {
            await model.markRecurring(key, .string(shown), [("amounts", .array(amounts)), ("from", past ? .null : .string(t.bookingDate)),
                                                            ("keys", .array(names.subtracting([key]).sorted().map(JSONValue.string)))])
            dismiss()
          }
        }
        .disabled(saving || key.isEmpty)
      }
    }
  }

  private func priceGroups(_ ps: [(t: Txn, eur: Int)]) -> [PriceGroup] {
    var out: [PriceGroup] = []
    for p in ps.sorted(by: { $0.eur < $1.eur }) {
      if let last = out.indices.last, Double(p.eur - out[last].id) <= max(2, Double(out[last].id) * 0.03) { out[last].ts.append(p) } else { out.append(PriceGroup(id: p.eur, ts: [p])) }
    }
    return out.map { g in var g = g; g.ts.sort { $0.t.bookingDate < $1.t.bookingDate }; return g }
  }

  /// How often, from the days between its payments (the middle gap); monthly with fewer than two.
  private func guessEvery(_ days: [String]) -> String {
    let d = days.compactMap { parseISODate($0 + "T12:00:00.000Z") }.sorted()
    guard d.count > 1 else { return "month" }
    let gaps = zip(d, d.dropFirst()).map { $1.timeIntervalSince($0) / 86400 }.sorted()
    let gap = gaps[gaps.count / 2]
    return gap < 11 ? "week" : gap < 50 ? "month" : gap < 130 ? "quarter" : "year"
  }
}

/// What a recurring payment has cost each time (its `charges` in GET /api/recurring), shown when its price changed.
struct RecurringPriceChart: View {
  let charges: [(date: String, amount: Int)]

  var body: some View {
    let pts = charges.compactMap { c in parseISODate(c.date + "T12:00:00.000Z").map { (day: $0, date: c.date, amount: c.amount) } }
    VStack(alignment: .leading, spacing: 8) {
      SectionHeader(title: String(localized: "Su precio"),
                    hint: String(localized: "De \(fmtMoney(pts.first?.amount ?? 0)) a \(fmtMoney(pts.last?.amount ?? 0))"))
      Chart(Array(pts.enumerated()), id: \.offset) { _, p in
        LineMark(x: .value("Día", p.day), y: .value("Importe", Double(p.amount) / 100)).interpolationMethod(.stepEnd)
        PointMark(x: .value("Día", p.day), y: .value("Importe", Double(p.amount) / 100)).symbolSize(24)
      }
      .chartYScale(domain: .automatic(includesZero: false))
      .chartValues(at: pts.map(\.day)) { d in
        pts.first { $0.day == d }.map { ChartValues(shortDay($0.date), value: fmtMoney($0.amount)) }
      }
      .frame(height: 140)
      .privateAmount()
    }
  }
}
