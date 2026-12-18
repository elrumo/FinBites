import Charts
import FinanceCore
import FinanceData
import FinanceUI
import SwiftUI

// A movement's page and a payee's page (movimiento/[id].vue, comercio/[key].vue), the user's own categories, and
// what one of Análisis's figures is made of. With a server they come from its routes (the whole history, the other
// side of a transfer); on the device from the movements here (Payees.swift, at parity with analysis.ts).

extension AppModel {
  /// Every category: the app's, then the user's.
  var allCategories: [TxnCategory] { TXN_CATEGORIES + userCategories }
  func category(_ id: String?) -> TxnCategory? { allCategories.first { $0.id == id } }
  /// A category's name: the app's in the person's language, the user's as they wrote it.
  func categoryName(_ id: String?) -> String {
    guard let c = category(id) else { return id.flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "Sin categoría") }
    return TXN_CATEGORIES.contains(c) ? loc(c.label) : c.label
  }

  func loadCategories() async {
    if let s = store as? ServerStore {
      if let j = try? await s.web("GET", "/api/categories") { userCategories = cleanCategories(j) }
    } else {
      userCategories = cleanCategories(settings.categories.flatMap { try? JSONValue.parse($0) })
    }
  }

  /// «Nueva categoría…»: kept with the others (on the server, or in iCloud), then its id.
  func addCategory(_ label: String) async -> String? {
    let list = userCategories.map { JSONValue.object(JSONObject([("label", .string($0.label)), ("icon", .string($0.icon))])) }
      + [.object(JSONObject([("label", .string(label))]))]
    do {
      if let s = store as? ServerStore {
        userCategories = cleanCategories(try await s.web("PUT", "/api/categories", json: .array(list)))
      } else {
        userCategories = cleanCategories(.array(list))
        settings.categories = JSONValue.array(userCategories.map { .object(JSONObject([("id", .string($0.id)), ("label", .string($0.label)), ("icon", .string($0.icon))])) }).stringify()
      }
      return userCategories.first { $0.id == categoryId(label) }?.id
    } catch {
      toast = Toast(text: error.localizedDescription, isError: true)
      return nil
    }
  }

  /// A movement's secondary categories, but its main one.
  func secondary(_ t: Txn) -> [String] { (t.subcategories ?? []).filter { $0 != t.category } }
  /// Categories' names in a line: «Tech, Software».
  func categoryNames(_ ids: [String]) -> String { ids.map(categoryName).joined(separator: ", ") }
  /// A movement's categories in a line: «Suscripciones › Tech, Software».
  func categoryLine(_ t: Txn) -> String {
    let s = secondary(t)
    return s.isEmpty ? categoryName(t.category) : "\(categoryName(t.category)) › \(categoryNames(s))"
  }

  /// analysis.ts payeeKeys over `ts`, for each of `keys`: every key of the same company (companyKeys) and of every payee
  /// with its contact or website (profileKeys).
  func payeeKeys(_ keys: some Sequence<String>, in ts: [Txn]) -> [String: [String]] {
    let all = Set(ts.map(payeeKey))
    return Dictionary(keys.map { k in (k, Array(Set(profileKeys(k).flatMap { companyKeys(all, $0) }))) }) { a, _ in a }
  }

  /// Files movements under a category ('' for none), as the user's choice.
  func file(_ ids: [String], as category: String) async {
    let n = ids.count
    await edit(ids, JSONObject([("category", .string(category))]), offer: category.isEmpty ? nil : (category, []),
               done: n == 1 ? String(localized: "Movimiento en \(categoryName(category))") : String(localized: "\(n) movimientos en \(categoryName(category))"))
  }

  /// Adds a secondary category to movements, or takes it from them.
  func file(_ ids: [String], secondary id: String, on: Bool) async {
    let n = ids.count, name = categoryName(id)
    await edit(ids, JSONObject([(on ? "addSubcategories" : "removeSubcategories", .array([.string(id)]))]), offer: on ? (nil, [id]) : nil,
               done: on ? String(localized: "\(n) movimientos también en \(name)") : String(localized: "\(n) movimientos ya no están en \(name)"))
  }

  /// Changes movements as the user's (`PUT /api/transactions`: category, subcategories, addSubcategories,
  /// removeSubcategories, note, tags, kind) → whether it saved. With an `offer` (a main category, secondary ones added),
  /// the same payees' other movements, from every account, not filed that way yet are offered (SimilarBanner): the
  /// server's `suggestions`, or similarTxns here. On a server, a category with none to offer becomes the rule for that
  /// payee's movements to come.
  @discardableResult
  func edit(_ ids: [String], _ edit: JSONObject, offer: (category: String?, add: [String])? = nil, done: String? = nil) async -> Bool {
    guard !ids.isEmpty else { return false }
    var body = edit
    if offer != nil { body["suggest"] = true }
    do {
      let j = try await store.edit(transactions: ids, .object(body))
      if let done { toast = Toast(text: done) }
      guard let offer, offer.category != nil || !offer.add.isEmpty else { return true }
      let list: [Txn] = store is ServerStore ? (try? decodeJSON(j["suggestions"])) ?? [] : similarHere(ids, category: offer.category, add: offer.add)
      similar = self.offer(list, category: offer.category, add: offer.add, from: ids)
      return true
    } catch {
      toast = Toast(text: error.localizedDescription, isError: true)
      return false
    }
  }

  /// What an offer files them under: «Transporte, Trabajo».
  func what(_ o: SimilarOffer) -> String { categoryNames((o.category.map { [$0] } ?? []) + o.add) }

  /// similarTxns over the movements here, but for those in hidden accounts. A server's cache has them all.
  func similarHere(_ ids: [String], category: String?, add: [String]) -> [Txn] {
    let ts = store.transactions, picked = Set(ids)
    let hidden = Set(store.accounts.filter(\.hidden).map(\.id))
    let keys = payeeKeys(ts.filter { picked.contains($0.id) }.map(payeeKey), in: ts)
    return similarTxns(ts, ids, category: category, subcategories: add, keysOf: { keys[$0] ?? [$0] }).filter { !hidden.contains($0.account) }
  }

  /// `list` as an offer, with the movements first filed (`from`); nil when it's empty.
  func offer(_ list: [Txn], category: String?, add: [String], from: [String]) -> SimilarOffer? {
    let picked = Set(from)
    return list.isEmpty ? nil : SimilarOffer(txns: Array(list.prefix(200)), category: category, add: add, from: from,
                                             origins: store.transactions.filter { picked.contains($0.id) })
  }

  /// Files the offer's `picked` movements the same way. All of them with `future`: also the rule for their payees'
  /// movements to come (`similar`, with the ones first filed; a server's).
  @discardableResult
  func applySimilar(_ o: SimilarOffer, picked: Set<String>, future: Bool) async -> Bool {
    let ids = o.txns.map(\.id).filter(picked.contains)
    let rule = ids.count == o.txns.count && future && o.category != nil && store is ServerStore
    var body = o.edit
    if rule { body["similar"] = true }
    let ok = await edit(rule ? ids + o.from : ids, body, done: String(localized: "\(ids.count) movimientos en \(what(o))"))
    if ok { similarOpen = false; similar = nil }
    return ok
  }

  /// A movement's page: it, the other side when it's money moving between the user's accounts, and its payee's history.
  func txnPage(_ id: String) async throws -> (txn: Txn, pair: Txn?, payee: PayeePage?) {
    if let s = store as? ServerStore {
      let j = try await s.web("GET", "/api/transactions/\(id)")
      let txn: Txn = try decodeJSON(j["txn"])
      let pair: Txn? = j["pair"].flatMap { $0.isNull ? nil : try? decodeJSON($0) }
      return (txn, pair, try? PayeePage(history: decodeJSON(j["payee"]), txns: decodeJSON(j["txns"])))
    }
    guard let t = store.transactions.first(where: { $0.id == id }) else { throw FinanceError(String(localized: "Movimiento no encontrado")) }
    return (t, nil, localPayee(payeeKey(t)))
  }

  func payeePage(_ key: String) async throws -> PayeePage? {
    if let s = store as? ServerStore {
      let j = try await s.web("GET", "/api/payees/\(key.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? key)")
      return PayeePage(history: try decodeJSON(j["payee"]), txns: try decodeJSON(j["txns"]))
    }
    return localPayee(key)
  }

  private func localPayee(_ key: String) -> PayeePage? {
    let keys = Set(payeeKeys([key], in: countedTransactions)[key] ?? [key])
    let list = countedTransactions.filter { keys.contains(payeeKey($0)) }
    guard let h = payeeHistory(list, today: String(isoString(.now).prefix(10))) else { return nil }
    let byId = Dictionary(list.map { ($0.id, $0) }) { a, _ in a }
    return PayeePage(history: h, txns: h.ids.prefix(200).compactMap { byId[$0] })
  }
}

struct PayeePage: Sendable {
  var history: PayeeHistory
  var txns: [Txn]
}

func decodeJSON<T: Decodable>(_ v: JSONValue?) throws -> T {
  try JSONDecoder().decode(T.self, from: Data((v ?? .null).stringify().utf8))
}

/// The category submenus of a movement's (or a selection's) context menu: every category, and «Nueva categoría…»; and
/// the secondary ones, ticked when every movement has it, added to all or taken from all.
struct CategoryMenu: View {
  let ids: [String]
  var current: String?
  let onNew: () -> Void
  @Environment(AppModel.self) private var model

  var body: some View {
    Menu {
      Button("Nueva categoría…", systemImage: "plus", action: onNew)
      Divider()
      ForEach(model.allCategories) { c in
        Button { Task { await model.file(ids, as: c.id) } } label: {
          Label(model.categoryName(c.id), systemImage: current == c.id ? "checkmark" : LucideSymbols.symbol(c.icon))
        }
      }
      Divider()
      Button("Sin categoría", systemImage: "circle.dashed") { Task { await model.file(ids, as: "") } }
    } label: {
      Label("Categoría", systemImage: "tag")
    }
    Menu {
      let picked = Set(ids)
      let ts = model.store.transactions.filter { picked.contains($0.id) }
      ForEach(model.allCategories) { c in
        let on = !ts.isEmpty && ts.allSatisfy { $0.subcategories?.contains(c.id) == true }
        Button { Task { await model.file(ids, secondary: c.id, on: !on) } } label: {
          Label(model.categoryName(c.id), systemImage: on ? "checkmark" : LucideSymbols.symbol(c.icon))
        }
      }
    } label: {
      Label("Categorías secundarias", systemImage: "tag.circle")
    }
  }
}

// MARK: - Similar movements

/// After filing movements: their payees' other movements, in any account, not filed that way yet (SimilarSuggest.vue).
struct SimilarOffer: Identifiable, Equatable {
  let id = UUID()
  var txns: [Txn]
  /// What they'd get: a main category, secondary ones added.
  var category: String?
  var add: [String]
  /// The movements first filed.
  var from: [String]
  /// Those movements themselves, for their amounts (SimilarMatch).
  var origins: [Txn] = []
  var edit: JSONObject {
    JSONObject([("category", category.map(JSONValue.string)), ("addSubcategories", add.isEmpty ? nil : .array(add.map(JSONValue.string)))])
  }

  /// Its movements as close to the ones first filed as `match` asks: an amount within `margin` (in the currency's units)
  /// of one of theirs, in the same currency.
  func matching(_ match: SimilarMatch, margin: Double) -> [Txn] {
    guard match != .payee else { return txns }
    return txns.filter { t in
      let most = match == .amount ? 0 : SimilarMatch.minor(margin, t.currency)
      return origins.contains { $0.currency == t.currency && abs($0.amount - t.amount) <= most }
    }
  }
}

/// How close an offer's movements must be to the ones first filed: the same payee, also the same amount, or an amount
/// up to a margin above or below theirs. The last choice is kept for the next offer.
enum SimilarMatch: String {
  case payee, amount, range
  static func minor(_ margin: Double, _ currency: String) -> Int { Int((margin * pow(10, Double(exponent(currency)))).rounded()) }
}

/// The button that sets the SimilarMatch, and the margin of «Importe parecido»: a few, or one typed («Otro margen…»).
struct SimilarMatchMenu: View {
  let offer: SimilarOffer
  @AppStorage("similar.match") private var match = SimilarMatch.payee
  @AppStorage("similar.margin") private var margin = 5.0
  @State private var asking = false
  @State private var typed = ""

  var body: some View {
    let currency = offer.origins.first?.currency ?? offer.txns.first?.currency ?? "EUR"
    let money = { (m: Double) in fmtMoney(SimilarMatch.minor(m, currency), currency) }
    Menu {
      Picker("Coincidir", selection: $match) {
        Label("Mismo comercio", systemImage: "storefront").tag(SimilarMatch.payee)
        Label("Mismo importe", systemImage: "equal").tag(SimilarMatch.amount)
        Label("Importe parecido", systemImage: "plusminus").tag(SimilarMatch.range)
      }
      .pickerStyle(.inline)
      if match == .range {
        Picker(selection: $margin) {
          ForEach(Set([1, 2, 5, 10, 20, 50, 100, margin]).sorted(), id: \.self) { Text(verbatim: "± \(money($0))").tag($0) }
        } label: {
          Label("Margen", systemImage: "arrow.up.and.down")
        }
        .pickerStyle(.menu)
        Button("Otro margen…", systemImage: "number") { typed = ""; asking = true }
      }
    } label: {
      HStack(spacing: 3) {
        switch match {
        case .payee: Text("Mismo comercio")
        case .amount: Text("Mismo importe")
        case .range: Text("Importe ± \(money(margin))")
        }
        Image(systemName: "chevron.up.chevron.down").imageScale(.small)
      }
    }
    .menuIndicator(.hidden)
    .fixedSize()
    .alert("Otro margen", isPresented: $asking) {
      TextField(money(margin), text: $typed)
        #if os(iOS)
        .keyboardType(.decimalPad)
        #endif
      Button("Cancelar", role: .cancel) {}
      Button("OK") {
        let m = typedAmount(typed, currency)
        if m.isFinite, m >= 0 { margin = fromMinor(Int(m), currency); match = .range }
      }
    } message: {
      Text("Cuánto puede subir o bajar el importe respecto al del movimiento que has cambiado.")
    }
  }
}

/// The offer, for 15 s under the toast: «Ver» lists them to pick from, «Aplicar a todos» files them all (and, with the
/// same payee as the only match, on a server, makes it the rule for those payees' movements to come). Once touched it
/// stays; swiped up, it goes.
struct SimilarBanner: View {
  @Environment(AppModel.self) private var model
  @AppStorage("similar.match") private var match = SimilarMatch.payee
  @AppStorage("similar.margin") private var margin = 5.0
  @State private var busy = false
  @State private var touched = false
  @State private var drag = 0.0

  var body: some View {
    if let o = model.similar, let first = o.txns.first, !model.similarOpen {
      let list = o.matching(match, margin: margin)
      VStack(alignment: .leading, spacing: 14) {
        HStack(alignment: .top, spacing: 12) {
          IconBadge(lucide: model.category(o.category ?? o.add.first)?.icon ?? "sparkles")
          VStack(alignment: .leading, spacing: 3) {
            Text("\(list.count) movimientos parecidos").font(.headline).contentTransition(.numericText())
            Text("De \(model.payeeName(first)): ¿también en \(model.what(o))?").font(.subheadline).foregroundStyle(.secondary)
            SimilarMatchMenu(offer: o).font(.subheadline.weight(.medium)).padding(.top, 3)
          }
          Spacer(minLength: 0)
          Button("Cerrar", systemImage: "xmark.circle.fill") { withAnimation { model.similar = nil } }
            .labelStyle(.iconOnly).buttonStyle(.plain).font(.title2)
            .symbolRenderingMode(.hierarchical).foregroundStyle(.secondary)
        }
        HStack(spacing: 10) {
          Button { model.similarOpen = true } label: { Text("Ver").frame(maxWidth: .infinity) }
            .buttonStyle(.bordered)
          Button {
            Task { busy = true; await model.applySimilar(o, picked: Set(list.map(\.id)), future: match == .payee); busy = false }
          } label: { Text("Aplicar a todos").frame(maxWidth: .infinity) }
            .buttonStyle(.borderedProminent).disabled(busy)
        }
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .disabled(list.isEmpty)
      }
      .padding(16)
      .frame(maxWidth: 440, alignment: .leading)
      .glassEffect(.regular, in: .rect(cornerRadius: 28))
      .padding(.horizontal)
      .offset(y: min(drag, 0))
      .simultaneousGesture(DragGesture(minimumDistance: 0)
        .onChanged { touched = true; drag = $0.translation.height }
        .onEnded { v in
          if v.translation.height < -40 { withAnimation { model.similar = nil } } else { withAnimation(.spring) { drag = 0 } }
        })
      .animation(.snappy, value: list.count)
      .transition(.move(edge: .top).combined(with: .opacity))
      .task(id: o.id) {
        touched = false; drag = 0
        try? await Task.sleep(for: .seconds(15))
        if model.similar?.id == o.id, !model.similarOpen, !touched { withAnimation { model.similar = nil } }
      }
    }
  }
}

/// The offer's movements that match (SimilarMatch), to pick which to file the same way.
struct SimilarSheet: View {
  let offer: SimilarOffer
  @Environment(AppModel.self) private var model
  @AppStorage("similar.match") private var match = SimilarMatch.payee
  @AppStorage("similar.margin") private var margin = 5.0
  @State private var picked: Set<String>
  @State private var future = true
  @State private var busy = false
  @Environment(\.dismiss) private var dismiss

  init(offer: SimilarOffer) {
    self.offer = offer
    _picked = State(initialValue: Set(offer.txns.map(\.id)))
  }

  var body: some View {
    let names = Dictionary(model.store.accounts.map { ($0.id, $0.shownName) }) { a, _ in a }
    let list = offer.matching(match, margin: margin)
    let chosen = picked.intersection(list.map(\.id))
    NavigationStack {
      List {
        Section {
          LabeledContent("Coincidir") { SimilarMatchMenu(offer: offer) }
        }
        Section {
          ForEach(list) { t in
            let on = picked.contains(t.id)
            Button { if on { picked.remove(t.id) } else { picked.insert(t.id) } } label: {
              HStack(spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3)
                  .foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                  Text(verbatim: model.payeeName(t)).font(.body.weight(.medium)).lineLimit(1)
                  Text(verbatim: [shortDay(t.bookingDate), names[t.account] ?? "", model.categoryLine(t)].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                MoneyText(minor: t.amount, currency: t.currency, signed: true).font(.body.weight(.semibold))
                  .foregroundStyle(t.amount > 0 ? AnyShapeStyle(.green) : AnyShapeStyle(.primary))
              }
              .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(on ? .isSelected : [])
          }
        } footer: {
          Text("Del mismo comercio o persona, en cualquier cuenta. Marca los que quieras pasar a \(model.what(offer)).")
        }
        if match == .payee, chosen.count == list.count, offer.category != nil, model.store is ServerStore {
          Section { Toggle("También con los que lleguen a partir de ahora.", isOn: $future) }
        }
      }
      .navigationTitle("Movimientos parecidos")
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { model.similarOpen = false; model.similar = nil; dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Aplicar a \(chosen.count)") {
            Task {
              busy = true
              if await model.applySimilar(offer, picked: chosen, future: future && match == .payee) { dismiss() }
              busy = false
            }
          }
          .disabled(chosen.isEmpty || busy)
        }
      }
    }
    .macSheet(width: 520, height: 640)
  }
}

// MARK: - Secondary categories

/// Picking secondary categories: any but the main one, and «Nueva categoría…» (kept with the others, and ticked).
struct SecondaryPicker: View {
  @Binding var selection: [String]
  let main: String
  @Environment(AppModel.self) private var model
  @State private var naming = false
  @State private var name = ""

  var body: some View {
    List {
      Section {
        ForEach(model.allCategories.filter { $0.id != main }) { c in
          let on = selection.contains(c.id)
          Button { if on { selection.removeAll { $0 == c.id } } else { selection.append(c.id) } } label: {
            HStack {
              Label(model.categoryName(c.id), systemImage: LucideSymbols.symbol(c.icon))
              Spacer()
              if on { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .contentShape(.rect)
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(on ? .isSelected : [])
        }
      } footer: {
        Text("Además de la principal")
      }
      Section { Button("Nueva categoría…", systemImage: "plus") { naming = true } }
    }
    .navigationTitle("Categorías secundarias")
    .alert("Nueva categoría", isPresented: $naming) {
      TextField("Nombre", text: $name)
      Button("Cancelar", role: .cancel) { name = "" }
      Button("Crear") {
        let label = name.trimmingCharacters(in: .whitespaces)
        name = ""
        guard !label.isEmpty else { return }
        Task { if let id = await model.addCategory(label), !selection.contains(id) { selection.append(id) } }
      }
    } message: {
      Text("Se guarda con las demás y la puedes usar en cualquier movimiento.")
    }
  }
}

/// «Nueva categoría»: asks its name, keeps it and files `ids` under it.
struct NewCategoryAlert: ViewModifier {
  @Binding var ids: [String]?
  @Environment(AppModel.self) private var model
  @State private var name = ""

  func body(content: Content) -> some View {
    content.alert("Nueva categoría", isPresented: Binding(get: { ids != nil }, set: { if !$0 { ids = nil } })) {
      TextField("Nombre", text: $name)
      Button("Cancelar", role: .cancel) { name = "" }
      Button("Crear") {
        let label = name.trimmingCharacters(in: .whitespaces), files = ids ?? []
        name = ""
        guard !label.isEmpty else { return }
        Task { if let id = await model.addCategory(label) { await model.file(files, as: id) } }
      }
    } message: {
      Text("Se guarda con las demás y la puedes usar en cualquier movimiento.")
    }
  }
}

extension View {
  func newCategoryAlert(for ids: Binding<[String]?>) -> some View { modifier(NewCategoryAlert(ids: ids)) }
}

// MARK: - A payee's history

private func every(_ e: Every?) -> String {
  switch e {
  case .week: String(localized: "Cada semana")
  case .month: String(localized: "Cada mes")
  case .quarter: String(localized: "Cada trimestre")
  case .year: String(localized: "Cada año")
  case nil: String(localized: "Sin un ritmo fijo")
  }
}

/// Totals, how often and the next one, and the chart month by month (or week by week).
struct PayeeHistoryCards: View {
  let h: PayeeHistory
  @State private var byWeek = false
  @AppStorage("chart.payee") private var kind = ChartKind.bar
  /// A tile's narrowest: one a row at accessibility sizes.
  @ScaledMetric(relativeTo: .title2) private var tile = 150

  var body: some View {
    let out = h.dir == "out"
    VStack(spacing: 12) {
      // Four tiles of one size: a title, the figure and a line on what it covers, each on one line.
      LazyVGrid(columns: [GridItem(.adaptive(minimum: tile), spacing: 12)], spacing: 12) {
        let total = out ? h.out : h.in
        tile(out ? "Total pagado" : "Total recibido", "sum", Text("Todo el historial")) { MoneyText(minor: total, currency: h.currency) }
        tile("Este año", "calendar",
             Text("\(Text(Double(h.thisYear) / Double(max(total, 1)), format: .percent.precision(.fractionLength(0)))) del total")) {
          MoneyText(minor: h.thisYear, currency: h.currency)
        }
        tile("De media", "divide", Text("Por movimiento")) { MoneyText(minor: h.average, currency: h.currency) }
        tile("Movimientos", "number", Text("\(shortDay(h.first)) – \(shortDay(h.last))")) { Text("\(h.count)") }
      }
      if (out ? h.in : h.out) > 0 {
        Label {
          Text(out ? "También te ha devuelto o pagado \(fmtMoney(h.in, h.currency))" : "También le has pagado \(fmtMoney(h.out, h.currency))").privateAmount()
        } icon: { Image(systemName: out ? "arrow.down.left" : "arrow.up.right") }
          .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
      }
      rhythm
      chart
    }
  }

  /// A tile: its title with a tinted icon, the figure, and what it covers.
  func tile(_ title: LocalizedStringKey, _ icon: String, _ caption: Text, @ViewBuilder value: () -> some View) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Label { Text(title) } icon: { Image(systemName: icon).foregroundStyle(.tint) }
        .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
      value().font(.title2.bold()).minimumScaleFactor(0.6).padding(.top, 2)
      caption.font(.caption).foregroundStyle(.secondary).minimumScaleFactor(0.8)
    }
    .lineLimit(1)
    .frame(maxWidth: .infinity, alignment: .leading)
    .cardStyle()
  }

  /// How often, and when the next one comes and how much, beside it; what it adds up to in a year under a rule.
  var rhythm: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 12) {
        IconBadge(lucide: h.every == nil ? "shuffle" : "repeat", tint: h.active == true ? .accentColor : .secondary)
        FlexStack(spacing: 8) {
          VStack(alignment: .leading, spacing: 2) {
            Text(every(h.every)).font(.headline)
            Group {
              if let n = h.next {
                Text("Próximo, hacia el \(shortDay(n.date))")
              } else if h.every != nil {
                Text("Ya no parece que siga: el último fue el \(shortDay(h.last)).")
              } else {
                Text("Importes o fechas sin un patrón: no se puede prever el siguiente.")
              }
            }
            .font(.subheadline).foregroundStyle(.secondary)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          if let n = h.next { MoneyText(minor: n.amount, currency: h.currency).font(.title3.weight(.semibold)) }
        }
      }
      if h.next != nil, let y = h.yearly {
        Divider().padding(.leading, 46)
        HStack {
          Text("Al año, unos").foregroundStyle(.secondary)
          Spacer()
          MoneyText(minor: y, currency: h.currency).fontWeight(.medium)
        }
        .font(.subheadline)
        .padding(.leading, 46)
      }
    }
    .cardStyle()
  }

  var chart: some View {
    let bins = byWeek ? (h.weeks ?? []) : h.months
    let out = h.dir == "out"
    let unit: Calendar.Component = byWeek ? .weekOfYear : .month
    // One label per bar, or per few bars: at most six, each under its bar, so none repeats.
    let step = max(1, Int((Double(bins.count) / 6).rounded(.up)))
    let dayOf = { (b: PayeeHistory.Bin) in parseISODate((b.month.map { "\($0)-15" } ?? b.week ?? "") + "T12:00:00.000Z") ?? .now }
    return VStack(alignment: .leading, spacing: 8) {
      HStack {
        SectionHeader(title: byWeek ? String(localized: "Semana a semana") : String(localized: "Mes a mes"))
        Spacer()
        if h.weeks != nil {
          Picker("Agrupar", selection: $byWeek) {
            Text("Meses").tag(false)
            Text("Semanas").tag(true)
          }
          .pickerStyle(.segmented).fixedSize()
        }
        ChartKindMenu($kind)
      }
      Chart(bins) { b in
        KindMark(kind, x: .value("Fecha", dayOf(b), unit: unit), y: .value("Importe", fromMinor(out ? b.out : b.in, h.currency)))
          .foregroundStyle(out ? Color.accentColor : .green)
          .cornerRadius(3)
      }
      .chartXAxis {
        AxisMarks(values: .stride(by: unit, count: step)) { v in
          AxisGridLine()
          AxisValueLabel(centered: true) {
            if let d = v.as(Date.self) {
              // «nov», and the year on the first one and on January: «oct 2026 · nov · dic · ene 2027».
              let year = v.index == 0 || Calendar.current.component(.month, from: d) == 1
              Text(byWeek ? d.formatted(.dateTime.day().month(.abbreviated)) : year ? d.formatted(.dateTime.month(.abbreviated).year()) : d.formatted(.dateTime.month(.abbreviated)))
            }
          }
        }
      }
      .chartValues(at: bins.map(dayOf)) { d in
        bins.first { dayOf($0) == d }.map { b in
          ChartValues(byWeek ? String(localized: "Semana del \(d.formatted(.dateTime.day().month(.abbreviated)))") : d.formatted(.dateTime.month(.wide).year()).capitalized,
                      value: fmtMoney(out ? b.out : b.in, h.currency))
        }
      }
      .frame(height: 180)
      .privateAmount()
    }
    .cardStyle()
  }
}

// MARK: - A movement's page

struct TxnDetailView: View {
  let id: String
  /// In Movimientos' detail card on the Mac: no title or toolbar of its own (the window's stay Movimientos'), its
  /// «Preguntar a la IA» in its corner instead.
  var pane = false
  @Environment(AppModel.self) private var model
  @State private var page: (txn: Txn, pair: Txn?, payee: PayeePage?)?
  @State private var error: String?
  @State private var profile: ProfileEditor?
  /// GET /api/recurring, with a server: the recurring payment its payee is (TxnRecurringCard).
  @State private var recurring: JSONValue?
  @Environment(\.dynamicTypeSize) private var typeSize
  @ScaledMetric(relativeTo: .subheadline) private var labelWidth = 118
  @ScaledMetric(relativeTo: .title3) private var avatar = 60

  var body: some View {
    let shown = Group {
      if let page {
        content(page.txn, page.pair, page.payee)
      } else if let error {
        ContentUnavailableView("No se pudo cargar", systemImage: "exclamationmark.triangle", description: Text(error))
      } else {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .task(id: model.store.transactions.first { $0.id == id }) { await load() }
    .task(id: model.recurringChanges) {
      if let s = model.store as? ServerStore { recurring = try? await s.web("GET", "/api/recurring") }
    }
    if pane {
      shown.overlay(alignment: .topTrailing) {
        if let t = page?.txn {
          AskAboutButton(about: model.question(about: t)).labelStyle(.iconOnly).buttonStyle(.borderless).padding(14)
        }
      }
    } else {
      shown
        .navigationTitle("Movimiento")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
          if let t = page?.txn { ToolbarItem(placement: .primaryAction) { AskAboutButton(about: model.question(about: t)) } }
        }
    }
  }

  func load() async {
    do { page = try await model.txnPage(id); error = nil } catch { self.error = error.localizedDescription }
  }

  // Three parts, top to bottom: the movement itself (who, how much, when, what the bank says), how it's filed, and
  // everything with its payee.
  func content(_ t: Txn, _ pair: Txn?, _ payee: PayeePage?) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 28) {
        movement(t, pair)
        // How it's filed, and changing it: saved as it changes.
        VStack(alignment: .leading, spacing: 12) {
          TxnClassifier(txn: t).id(t.id)
          if pair == nil, bucketOf(t, t.category) == .transfer {
            Label("Entre tus cuentas: no cuenta como gasto ni como ingreso.", systemImage: "arrow.left.arrow.right")
              .font(.footnote).foregroundStyle(.secondary)
          }
        }
        .cardStyle()
        if let recurring, TxnRecurringCard.shows(t) { TxnRecurringCard(t: t, r: recurring) }
        if let payee, payee.history.count > 1 { history(t, payee) }
      }
      .padding()
      .frame(maxWidth: 800)
      .frame(maxWidth: .infinity)
    }
    .canvasBackground()
    .sheet(item: $profile) { $0 }
    .refreshable { await load() }
  }

  /// Who, how much and when, then what the bank says, in full, and the other side of a move between the user's accounts.
  func movement(_ t: Txn, _ pair: Txn?) -> some View {
    let cat = model.category(t.category)
    let moving = bucketOf(t, t.category) == .transfer
    let name = model.payeeName(t), bank = payeeOf(t)
    let account = model.store.accounts.first { $0.id == t.account }?.shownName
    return VStack(spacing: 0) {
      VStack(spacing: 6) {
        Button { profile = ProfileEditor(key: payeeKey(t)) } label: {
          VStack(spacing: 6) {
            PayeeAvatar(key: payeeKey(t), icon: moving ? "arrow-left-right" : cat?.icon ?? "circle-dashed",
                        tint: moving || cat == nil ? .secondary : .accentColor, size: min(avatar, 96))
              .padding(.bottom, 4)
            HStack(spacing: 4) {
              Text(verbatim: name).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
              Image(systemName: "pencil.circle.fill").foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            if name != bank { Text(verbatim: bank).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center) }
          }
          .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Cambia su nombre, su logo o su contacto"))
        MoneyText(minor: t.amount, currency: t.currency, signed: true).font(.largeTitle.bold()).moneyTone(t.amount).padding(.top, 6)
        if let o = t.original { Text("Pagado en \(o.currency): \(fmtMoney(o.amount, o.currency))").font(.subheadline).foregroundStyle(.secondary).privateAmount() }
        if t.status == "pending" {
          Label("Pendiente", systemImage: "clock").font(.caption.weight(.semibold)).foregroundStyle(.orange)
            .padding(.horizontal, 10).padding(.vertical, 4).background(.orange.opacity(0.12), in: .capsule).padding(.top, 4)
        }
      }
      .frame(maxWidth: .infinity)
      .padding(.bottom, 16)
      Divider()
      // What the bank says, never cut.
      VStack(alignment: .leading, spacing: 10) {
        detail("Fecha", longDay(t.bookingDate))
        if let v = t.valueDate, v != t.bookingDate { detail("Fecha valor", longDay(v)) }
        if let account { detail("Cuenta", account) }
        detail("Concepto", t.description)
        if !t.counterparty.isEmpty, t.counterparty != t.description { detail("Comercio o persona", t.counterparty) }
      }
      .padding(.top, 16)
      if let pair { pairLink(pair).padding(.top, 16) }
    }
    .cardStyle()
  }

  /// One of the bank's facts: its name, and its text in full beside it (under it at accessibility sizes).
  func detail(_ label: LocalizedStringKey, _ value: String) -> some View {
    FlexStack(alignment: .firstTextBaseline, spacing: 12) {
      Text(label).foregroundStyle(.secondary).frame(width: typeSize.isAccessibilitySize ? nil : labelWidth, alignment: .leading)
      Text(verbatim: value).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
    }
    .font(.subheadline)
  }

  /// The other side of money moving between the user's accounts (movimiento/[id].vue's link).
  func pairLink(_ pair: Txn) -> some View {
    let account = model.store.accounts.first { $0.id == pair.account }?.shownName ?? payeeOf(pair)
    return NavigationLink { TxnDetailView(id: pair.id) } label: {
      HStack(spacing: 12) {
        IconBadge(lucide: "arrow-left-right", tint: .secondary)
        FlexStack(spacing: 8) {
          VStack(alignment: .leading, spacing: 2) {
            Text(pair.amount > 0 ? "Llegó a \(account)" : "Salió de \(account)").font(.subheadline.weight(.semibold))
            Text("Dinero entre tus cuentas: no es gasto ni ingreso.").font(.caption).foregroundStyle(.secondary)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          MoneyText(minor: pair.amount, currency: pair.currency, signed: true).font(.subheadline.weight(.semibold)).moneyTone(pair.amount)
        }
        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
      }
      .padding(12)
      .background(Color.canvas, in: .rect(cornerRadius: 12))
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
  }

  /// Everything with its payee: what it adds up to, how often, month by month, and its other movements.
  func history(_ t: Txn, _ payee: PayeePage) -> some View {
    let h = payee.history
    let others = Array(payee.txns.filter { $0.id != t.id }.prefix(8))
    return VStack(alignment: .leading, spacing: 12) {
      FlexStack(alignment: .firstTextBaseline, spacing: 12) {
        SectionHeader(title: String(localized: "Con \(model.payeeName(key: h.key, h.payee))"),
                      hint: String(localized: "Todo lo que has pagado y recibido, y lo que viene."))
        NavigationLink { PayeeView(key: h.key) } label: {
          HStack(spacing: 2) { Text("Ver todo"); Image(systemName: "chevron.right").font(.caption.weight(.semibold)) }
        }
        .font(.subheadline)
      }
      PayeeHistoryCards(h: h)
      if !others.isEmpty {
        VStack(alignment: .leading, spacing: 0) {
          Text("Otros movimientos").font(.headline).padding(.bottom, 4)
          ForEach(others) { o in
            Divider()
            NavigationLink { TxnDetailView(id: o.id) } label: { TxnRow(t: o, account: nil).padding(.vertical, 8) }.buttonStyle(.plain)
          }
          if h.count > others.count + 1 {
            Divider()
            NavigationLink { PayeeView(key: h.key) } label: { Text("Ver los \(h.count) movimientos").font(.subheadline) }.padding(.top, 12)
          }
        }
        .cardStyle()
      }
    }
  }
}

/// "martes, 16 dic 2026" from YYYY-MM-DD.
private func longDay(_ day: String) -> String {
  guard let d = parseISODate(day + "T12:00:00.000Z") else { return day }
  return d.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).year())
}

/// What the user may change on a movement (movimiento/[id].vue): its category and secondary ones, kind, note and tags.
/// Saved on its own a moment after the last change (typing too), one save at a time, and at once when it goes away;
/// then its payee's other movements not filed this way are offered (AppModel.edit). In a Form it's a section; else a
/// card's content.
struct TxnClassifier: View {
  let txn: Txn
  var inForm = false
  @Environment(AppModel.self) private var model
  /// The movement as last saved.
  @State private var base: Txn?
  @State private var draft = Draft()
  @State private var timer: Task<Void, Never>?
  @State private var saving = false
  @State private var saved = false
  @State private var naming = false
  @State private var name = ""
  /// The categories it most likely goes in, for one tap.
  @State private var likely: [String] = []
  /// Its payee's other movements to file the same way («Aplicar a movimientos parecidos…»).
  @State private var similar: SimilarOffer?
  @Environment(\.dynamicTypeSize) private var typeSize

  struct Draft: Equatable {
    var category = "", subcategories: [String] = [], note = "", tags = "", kind = TxnKind.payment
  }

  /// What changed since the last save, as PUT /api/transactions takes it.
  var patch: JSONObject {
    guard let x = base else { return JSONObject() }
    let subs = draft.subcategories.filter { $0 != draft.category }
    let tags = draft.tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    return JSONObject([
      ("category", draft.category != (x.category ?? "") ? .string(draft.category) : nil),
      ("subcategories", subs != model.secondary(x) ? .array(subs.map(JSONValue.string)) : nil),
      ("note", draft.note != x.note ? .string(draft.note) : nil),
      ("tags", tags != x.tags ? .array(tags.map(JSONValue.string)) : nil),
      ("kind", draft.kind != x.kind ? .string(draft.kind.rawValue) : nil),
    ])
  }

  var body: some View {
    Group {
      if inForm {
        Section {
          LabeledContent("Categoría") { Picker("Categoría", selection: pick) { categories }.labelsHidden() }
          if !likely.isEmpty { shortcuts }
          rows
        } header: {
          HStack { Text("Clasificar"); Spacer(); status }
        } footer: {
          Text(source)
        }
      } else {
        VStack(alignment: .leading, spacing: 14) {
          HStack { Text("Clasificar").font(.headline); Spacer(); status }
          categoryMenu
          if !likely.isEmpty { shortcuts }
          Divider()
          rows
        }
      }
    }
    .onAppear {
      guard base == nil else { return }
      base = txn
      likely = likelyCategories(txn)
      draft = Draft(category: txn.category ?? "", subcategories: model.secondary(txn), note: txn.note, tags: txn.tags.joined(separator: ", "), kind: txn.kind)
    }
    .onChange(of: draft) {
      timer?.cancel()
      timer = Task { try? await Task.sleep(for: .milliseconds(700)); if !Task.isCancelled { flush() } }
    }
    .onDisappear { timer?.cancel(); flush() }
    .sheet(item: $similar) { SimilarSheet(offer: $0) }
    .alert("Nueva categoría", isPresented: $naming) {
      TextField("Nombre", text: $name)
      Button("Cancelar", role: .cancel) { name = "" }
      Button("Crear") {
        let label = name.trimmingCharacters(in: .whitespaces)
        name = ""
        guard !label.isEmpty else { return }
        Task { if let id = await model.addCategory(label) { draft.category = id } }
      }
    } message: {
      Text("Se guarda con las demás y la puedes usar en cualquier movimiento.")
    }
  }

  /// The category, or «Nueva categoría…» ('+'), which asks its name first.
  var pick: Binding<String> {
    Binding(get: { draft.category }, set: { if $0 == "+" { naming = true } else { draft.category = $0 } })
  }

  @ViewBuilder var categories: some View {
    Text("Sin categoría").tag("")
    ForEach(model.allCategories) { Label(model.categoryName($0.id), systemImage: LucideSymbols.symbol($0.icon)).tag($0.id) }
    Divider()
    Label("Nueva categoría…", systemImage: "plus").tag("+")
  }

  /// The category, large, with how it got it; a tap lists them all.
  var categoryMenu: some View {
    let c = model.category(draft.category)
    return Menu {
      Picker("Categoría", selection: pick) { categories }.pickerStyle(.inline).labelsHidden()
    } label: {
      HStack(spacing: 12) {
        // At accessibility sizes the name has the row: the shortcuts below show its icon.
        if !typeSize.isAccessibilitySize { IconBadge(lucide: c?.icon ?? "circle-dashed", tint: c == nil ? .secondary : .accentColor) }
        VStack(alignment: .leading, spacing: 2) {
          Text(model.categoryName(draft.category)).font(.body.weight(.semibold)).foregroundStyle(.primary)
          Text(how).font(.caption).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.tint).accessibilityHidden(true)
      }
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text("Categoría"))
    .accessibilityValue(Text(model.categoryName(draft.category)))
    .accessibilityHint(Text(source))
  }

  /// The likely categories as buttons: one tap files it.
  var shortcuts: some View {
    FlowLayout(spacing: 8) {
      ForEach(likely.prefix(typeSize.isAccessibilitySize ? 3 : 4), id: \.self) { id in
        let label = Label(model.categoryName(id), systemImage: LucideSymbols.symbol(model.category(id)?.icon ?? "")).font(.subheadline)
        if draft.category == id {
          Button { } label: { label }.buttonStyle(.borderedProminent).accessibilityAddTraits(.isSelected)
        } else {
          Button { draft.category = id } label: { label }.buttonStyle(.bordered)
        }
      }
    }
    .buttonBorderShape(.capsule)
  }

  /// The categories its payee's other movements are in, then the ones most used for money going the same way.
  func likelyCategories(_ t: Txn) -> [String] {
    let key = payeeKey(t), spending = t.amount < 0
    var mine: [String: Int] = [:], all: [String: Int] = [:]
    for x in model.store.transactions where x.id != t.id && (x.amount < 0) == spending {
      guard let c = x.category, model.category(c) != nil else { continue }
      all[c, default: 0] += 1
      if payeeKey(x) == key { mine[c, default: 0] += 1 }
    }
    let ranked = { (n: [String: Int]) in n.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key) }
    var out: [String] = []
    for c in ranked(mine) + ranked(all) where !out.contains(c) { out.append(c) }
    return Array(out.prefix(4))
  }

  /// A row: its name, and what it holds beside it (under it at accessibility sizes). In a Form, the Form's own.
  @ViewBuilder func field<V: View>(_ title: LocalizedStringKey, @ViewBuilder value: () -> V) -> some View {
    if inForm {
      LabeledContent(title) { value() }
    } else {
      FlexStack(spacing: 12) {
        Text(title).layoutPriority(1)
        value().frame(maxWidth: .infinity, alignment: typeSize.isAccessibilitySize ? .leading : .trailing)
      }
    }
  }

  @ViewBuilder var rows: some View {
    let trailing: TextAlignment = inForm || !typeSize.isAccessibilitySize ? .trailing : .leading
    NavigationLink { SecondaryPicker(selection: $draft.subcategories, main: draft.category) } label: {
      field("Categorías secundarias") {
        HStack(spacing: 6) {
          let subs = draft.subcategories.filter { $0 != draft.category }
          Text(subs.isEmpty ? String(localized: "Ninguna") : model.categoryNames(subs)).foregroundStyle(.secondary).multilineTextAlignment(trailing)
          if !inForm { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary) }
        }
      }
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    divider
    field("Tipo de movimiento") {
      let kinds = Picker("Tipo de movimiento", selection: $draft.kind) {
        ForEach(TxnKind.allCases, id: \.self) { Text(loc($0.label)).tag($0) }
      }
      .labelsHidden()
      if inForm {
        kinds
      } else {
        // Its own label, which wraps and grows at accessibility sizes (the system one is cut).
        Menu { kinds.pickerStyle(.inline) } label: {
          HStack(spacing: 4) {
            Text(loc(draft.kind.label)).multilineTextAlignment(trailing)
            Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).accessibilityHidden(true)
          }
        }
        .accessibilityLabel(Text("Tipo de movimiento"))
        .accessibilityValue(Text(loc(draft.kind.label)))
      }
    }
    divider
    field("Nota") { TextField("Nota", text: $draft.note, prompt: Text("Ninguna"), axis: .vertical).multilineTextAlignment(trailing) }
    divider
    field("Etiquetas") { TextField("Etiquetas", text: $draft.tags, prompt: Text("vacaciones, regalo")).multilineTextAlignment(trailing) }
    divider
    Button("Aplicar a movimientos parecidos…", systemImage: "sparkles.rectangle.stack", action: offerSimilar)
      .buttonStyle(.borderless)
      .disabled(draft.category.isEmpty && draft.subcategories.isEmpty)
  }

  /// Its payee's other movements not filed as it is now (its category and secondary ones), to pick from; saved first.
  func offerSimilar() {
    timer?.cancel()
    flush()
    let category = draft.category.isEmpty ? nil : draft.category
    let add = draft.subcategories.filter { $0 != draft.category }
    similar = model.offer(model.similarHere([txn.id], category: category, add: add), category: category, add: add, from: [txn.id])
    if similar == nil { model.toast = Toast(text: String(localized: "No hay movimientos parecidos por clasificar así")) }
  }

  @ViewBuilder var divider: some View { if !inForm { Divider() } }

  @ViewBuilder var status: some View {
    if saving {
      HStack(spacing: 4) { ProgressView().controlSize(.mini); Text("Guardando…") }.font(.caption).foregroundStyle(.secondary)
    } else if saved {
      Label("Guardado", systemImage: "checkmark").font(.caption).foregroundStyle(.secondary)
    }
  }

  var source: String {
    let t = base ?? txn
    switch t.categorySource {
    case "user": return String(localized: "La elegiste tú: nada la cambia")
    case "rule": return String(localized: "Por una regla (un movimiento parecido que clasificaste, o una transferencia entre tus cuentas)")
    case "ai": return String(localized: "La eligió la IA")
    case "provider": return String(localized: "La dio tu banco")
    default: return (t.category ?? "").isEmpty ? String(localized: "Aún sin clasificar") : String(localized: "Por el nombre del comercio")
    }
  }

  /// How it got its category, in a few words (movimiento/[id].vue); `source` says it in full.
  var how: String {
    let t = base ?? txn
    switch t.categorySource {
    case "user": return String(localized: "Lo elegiste tú")
    case "rule": return String(localized: "Por una regla")
    case "ai": return String(localized: "Por la IA")
    case "provider": return String(localized: "Por tu banco")
    default: return (t.category ?? "").isEmpty ? String(localized: "Aún sin clasificar") : String(localized: "Por el nombre del comercio")
    }
  }

  /// Saves what changed, unless a save is under way (that one saves the rest when it's done). What it needs is read
  /// now: it also runs as the view goes away.
  func flush() {
    let p = patch
    guard let x = base, p.count > 0, !saving else { return }
    saving = true
    saved = false
    Task {
      let added = (p["subcategories"]?.array?.compactMap(\.string) ?? []).filter { !model.secondary(x).contains($0) }
      let category = p["category"]?.string.flatMap { $0.isEmpty ? nil : $0 }
      let ok = await model.edit([x.id], p, offer: category != nil || !added.isEmpty ? (category, p["subcategories"]?.array?.compactMap(\.string) ?? []) : nil)
      saving = false
      guard ok else { return }
      base = applied(x, p)
      saved = true
      flush()
    }
  }

  /// `t` as `p` leaves it (money.ts applyTxnEdit), to compare the next changes with.
  func applied(_ t: Txn, _ p: JSONObject) -> Txn {
    var t = t
    if let c = p["category"]?.string { t.category = c.isEmpty ? nil : c; t.categorySource = "user" }
    if let s = p["subcategories"]?.array { t.subcategories = s.compactMap(\.string) }
    if let n = p["note"]?.string { t.note = n }
    if let tags = p["tags"]?.array { t.tags = tags.compactMap(\.string) }
    if let k = p["kind"]?.string.flatMap(TxnKind.init) { t.kind = k }
    return t
  }
}

// MARK: - A payee's page

struct PayeeView: View {
  let key: String
  @Environment(AppModel.self) private var model
  @State private var page: PayeePage?
  @State private var error: String?
  @State private var loaded = false
  @State private var editing: ProfileEditor?
  /// The server's recurring payments (`GET /api/recurring`), to say whether this one is one and change it.
  @State private var recurring: JSONValue?

  var body: some View {
    Group {
      if let page {
        ScrollView {
          VStack(spacing: 16) {
            VStack(spacing: 6) {
              PayeeAvatar(key: key, icon: model.category(page.history.category)?.icon ?? "store", size: 64).padding(.bottom, 4)
              Text(verbatim: model.payeeName(key: key, page.history.payee)).font(.title2.bold()).multilineTextAlignment(.center)
              if let p = model.profile(key), p.person, let c = p.contact {
                Label(c, systemImage: "person.crop.circle").font(.subheadline).foregroundStyle(.secondary)
              } else if let d = model.profile(key)?.domain {
                Text(verbatim: d).font(.subheadline).foregroundStyle(.secondary)
              }
              Text(model.categoryName(page.history.category)).font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            if let r = recurring, page.txns.contains(where: { merchantKey($0) == key }) { repeats(r) }
            PayeeHistoryCards(h: page.history)
            VStack(alignment: .leading, spacing: 4) {
              SectionHeader(title: String(localized: "Todos los movimientos"))
              ForEach(page.txns) { t in
                NavigationLink { TxnDetailView(id: t.id) } label: { TxnRow(t: t, account: model.store.accounts.first { $0.id == t.account }?.shownName) }
                  .buttonStyle(.plain)
                Divider()
              }
            }
            .cardStyle()
          }
          .padding()
          .frame(maxWidth: 800)
          .frame(maxWidth: .infinity)
        }
        .background(Color.canvas)
        .refreshable { await load() }
      } else if let error {
        ContentUnavailableView("No se pudo cargar", systemImage: "exclamationmark.triangle", description: Text(error))
      } else if loaded {
        ContentUnavailableView("Sin movimientos", systemImage: "store", description: Text("No hay movimientos con este comercio o persona."))
      } else {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .navigationTitle(page.map { model.payeeName(key: key, $0.history.payee) } ?? "")
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .toolbar {
      if let h = page?.history { ToolbarItem(placement: .primaryAction) { AskAboutButton(about: model.question(about: h, key: key)) } }
      ToolbarItem(placement: .primaryAction) {
        Button("Editar", systemImage: "pencil") { editing = ProfileEditor(key: key) }
      }
    }
    .sheet(item: $editing) { $0 }
    // A new contact or website can bring other payees in.
    .task(id: model.profile(key)) { await load() }
    .task(id: model.recurringChanges) {
      if let s = model.store as? ServerStore { recurring = try? await s.web("GET", "/api/recurring") }
    }
  }

  func load() async {
    do { page = try await model.payeePage(key); error = nil } catch { self.error = error.localizedDescription }
    loaded = true
  }

  /// Whether its payments repeat, and how often: changed here, or taken out (`AppModel.markRecurring`); what counts as it
  /// (only some prices, from a day, other names joined to it), and its price over time when it changed.
  func repeats(_ r: JSONValue) -> some View {
    let items = r["items"]?.array ?? []
    let item = items.first { $0["key"]?.string == key }
    let every = item?["every"]?.string
    let rule = r["rules"]?[key]
    let amounts = (rule?["amounts"]?.array ?? []).compactMap(\.number).map { Int($0) }
    let from = rule?["from"]?.string
    let joined = (rule?["keys"]?.array ?? []).compactMap(\.string)
    let others = items.filter { ($0["key"]?.string).map { $0 != key && !$0.hasPrefix("sub:") } ?? false }
    let charges = (item?["charges"]?.array ?? []).map { (date: $0["date"]?.string ?? "", amount: Int($0["amount"]?.number ?? 0)) }
    let change = { (more: [(String, JSONValue?)]) in Task { await model.markRecurring(key, .string(every ?? "month"), more) } }
    let keys = { (ks: [String]) in [("keys", JSONValue.array(ks.map(JSONValue.string)))] as [(String, JSONValue?)] }
    let notes = [amounts.isEmpty ? nil : String(localized: "Solo los pagos de \(amounts.map { fmtMoney($0) }.formatted(.list(type: .or)))"),
                 from.map { String(localized: "Desde el \(shortDay($0))") },
                 joined.isEmpty ? nil : String(localized: "También \(joined.map(name).formatted(.list(type: .and)))")].compactMap(\.self)
    return VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 12) {
        IconBadge(lucide: "repeat", tint: every == nil ? .secondary : .accentColor)
        VStack(alignment: .leading, spacing: 2) {
          Text("Pago periódico").font(.headline)
          if let every {
            Text("\(everyLabel(every)) · próximo \(shortDay(item?["next"]?.string ?? ""))").font(.subheadline).foregroundStyle(.secondary)
          } else {
            Text("No es un pago periódico").font(.subheadline).foregroundStyle(.secondary)
          }
        }
        Spacer(minLength: 8)
        Menu {
          recurringItems(every: every, said: r["rules"]?[key]) { e in Task { await model.markRecurring(key, e) } }
          if every != nil {
            ReminderToggle(key: key, r: r)
            Divider()
            // Another recurring payment that is this one under another name: its payments count as this one's.
            if !others.isEmpty {
              Menu("Es el mismo que…", systemImage: "arrow.triangle.merge") {
                ForEach(others.indices, id: \.self) { n in
                  let k = others[n]["key"]?.string ?? ""
                  Button(model.payeeName(key: k, others[n]["payee"]?.string ?? k)) { change(keys(joined + [k])) }
                }
              }
            }
            ForEach(joined, id: \.self) { k in
              Button("Separar \(name(k))", systemImage: "arrow.triangle.branch") { change(keys(joined.filter { $0 != k })) }
            }
            if !amounts.isEmpty { Button("Contar todos sus pagos", systemImage: "equal.circle") { change([("amounts", .array([]))]) } }
            if from != nil { Button("Contar también los de antes", systemImage: "clock.arrow.circlepath") { change([("from", .null)]) } }
          }
        } label: {
          Text("Cambiar")
        }
        .menuStyle(.button).buttonStyle(.bordered).controlSize(.small).fixedSize()
      }
      if !notes.isEmpty { Text(verbatim: notes.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary) }
      if Set(charges.map(\.amount)).count > 1 { RecurringPriceChart(charges: charges) }
    }
    .cardStyle()
  }

  /// A payee's name from its key: one of its movements' (as shown), or the key.
  func name(_ k: String) -> String { model.store.transactions.first { merchantKey($0) == k }.map(model.payeeName) ?? k }
}

// MARK: - What a figure is made of

/// One of Análisis's figures (a card, a category): its movements in the period (`GET /api/analysis/items`).
struct AnalysisItemsSheet: View, @MainActor Identifiable {
  let period: String
  let bucket: String?
  var category: String?
  let title: String
  var id: String { "\(bucket ?? "")|\(category ?? "")" }
  @Environment(\.dismiss) private var dismiss
  @Environment(AppModel.self) private var model

  var path: String {
    var q = "/api/analysis/items?period=\(period)"
    if let bucket { q += "&bucket=\(bucket)" }
    if let category { q += "&category=\(category.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? category)" }
    return q
  }

  var body: some View {
    NavigationStack {
      LiveJSON(path: path) { j, reload in
        let items: [Txn] = (try? decodeJSON(j["items"])) ?? []
        List {
          Section {
            VStack(alignment: .leading, spacing: 4) {
              MoneyText(minor: Int(j["total"]?.number ?? 0)).font(.largeTitle.bold())
              Text("\(Int(j["count"]?.number ?? 0)) movimientos").foregroundStyle(.secondary)
            }
          }
          if items.isEmpty { ContentUnavailableView("Nada en este periodo", systemImage: "tray") }
          ForEach(Dictionary(grouping: items) { String($0.bookingDate.prefix(7)) }.sorted { $0.key > $1.key }, id: \.key) { month, ts in
            Section(monthTitle(month)) {
              ForEach(ts) { t in
                NavigationLink { TxnDetailView(id: t.id) } label: { TxnRow(t: t, account: model.store.accounts.first { $0.id == t.account }?.shownName) }
              }
            }
          }
        }
        .refreshable { await reload() }
      }
      .navigationTitle(title)
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } } }
    }
    .macSheet(width: 520, height: 640)
  }
}
