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

  /// Files movements under a category ('' for none), as the user's choice.
  func file(_ ids: [String], as category: String) async {
    guard !ids.isEmpty else { return }
    do {
      let n = try await store.edit(transactions: ids, .object(JSONObject([("category", .string(category))])))
      toast = Toast(text: n == 1 ? String(localized: "Movimiento en \(categoryName(category))") : String(localized: "\(n) movimientos en \(categoryName(category))"))
    } catch {
      toast = Toast(text: error.localizedDescription, isError: true)
    }
  }

  /// The movements counted (not in hidden accounts).
  var countedTransactions: [Txn] {
    let hidden = Set(store.accounts.filter(\.hidden).map(\.id))
    return store.transactions.filter { !hidden.contains($0.account) }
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
    let keys = profileKeys(key)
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

/// The category submenu of a movement's (or a selection's) context menu: every category, and «Nueva categoría…».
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

  var body: some View {
    let out = h.dir == "out"
    VStack(spacing: 12) {
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
        stat(out ? "Total pagado" : "Total recibido", out ? h.out : h.in, "sum")
        stat("Este año", h.thisYear, "calendar")
        stat("De media", h.average, "divide")
        VStack(alignment: .leading, spacing: 6) {
          Label("Movimientos", systemImage: "number").font(.subheadline).foregroundStyle(.secondary)
          Text("\(h.count)").font(.title2.bold())
          Text("\(shortDay(h.first)) – \(shortDay(h.last))").font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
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

  func stat(_ title: LocalizedStringKey, _ minor: Int, _ icon: String) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Label(title, systemImage: icon).font(.subheadline).foregroundStyle(.secondary)
      MoneyText(minor: minor, currency: h.currency).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.6)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .cardStyle()
  }

  var rhythm: some View {
    HStack(alignment: .top, spacing: 12) {
      IconBadge(lucide: h.every == nil ? "shuffle" : "repeat", tint: h.active == true ? .accentColor : .secondary)
      VStack(alignment: .leading, spacing: 4) {
        Text(every(h.every)).font(.headline)
        if let n = h.next {
          HStack(spacing: 4) {
            Text("Próximo, hacia el \(shortDay(n.date)):")
            MoneyText(minor: n.amount, currency: h.currency).fontWeight(.semibold)
          }
          .font(.subheadline)
          if let y = h.yearly {
            HStack(spacing: 4) { Text("Al año, unos"); MoneyText(minor: y, currency: h.currency) }
              .font(.footnote).foregroundStyle(.secondary)
          }
        } else if h.every != nil {
          Text("Ya no parece que siga: el último fue el \(shortDay(h.last)).").font(.subheadline).foregroundStyle(.secondary)
        } else {
          Text("Importes o fechas sin un patrón: no se puede prever el siguiente.").font(.subheadline).foregroundStyle(.secondary)
        }
      }
      Spacer(minLength: 0)
    }
    .cardStyle()
  }

  var chart: some View {
    let bins = byWeek ? (h.weeks ?? []) : h.months
    let out = h.dir == "out"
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
      }
      Chart(bins) { b in
        let day = parseISODate((b.month.map { "\($0)-15" } ?? b.week ?? "") + "T12:00:00.000Z") ?? .now
        BarMark(x: .value("Fecha", day, unit: byWeek ? .weekOfYear : .month), y: .value("Importe", fromMinor(out ? b.out : b.in, h.currency)))
          .foregroundStyle(out ? Color.accentColor : .green)
          .cornerRadius(3)
      }
      .chartXAxis { AxisMarks(values: .automatic(desiredCount: 6)) { _ in AxisGridLine(); AxisValueLabel(format: byWeek ? .dateTime.day().month(.abbreviated) : .dateTime.month(.abbreviated).year(.twoDigits)) } }
      .frame(height: 180)
      .privateAmount()
    }
    .cardStyle()
  }
}

// MARK: - A movement's page

struct TxnDetailView: View {
  let id: String
  @Environment(AppModel.self) private var model
  @State private var page: (txn: Txn, pair: Txn?, payee: PayeePage?)?
  @State private var error: String?
  @State private var editing = false
  @State private var newCategory: [String]?
  @State private var profile: ProfileEditor?

  var body: some View {
    Group {
      if let page {
        content(page.txn, page.pair, page.payee)
      } else if let error {
        ContentUnavailableView("No se pudo cargar", systemImage: "exclamationmark.triangle", description: Text(error))
      } else {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .navigationTitle("Movimiento")
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .task(id: model.store.transactions.first { $0.id == id }) { await load() }
    .newCategoryAlert(for: $newCategory)
  }

  func load() async {
    do { page = try await model.txnPage(id); error = nil } catch { self.error = error.localizedDescription }
  }

  func content(_ t: Txn, _ pair: Txn?, _ payee: PayeePage?) -> some View {
    let account = model.store.accounts.first { $0.id == t.account }?.shownName
    let cat = model.category(t.category)
    return ScrollView {
      VStack(spacing: 16) {
        // The hero: who, how much, when.
        VStack(spacing: 10) {
          Button { profile = ProfileEditor(key: payeeKey(t)) } label: {
            VStack(spacing: 10) {
              PayeeAvatar(key: payeeKey(t), icon: cat?.icon ?? "circle-dashed", tint: cat == nil ? .secondary : .accentColor, size: 52).padding(.bottom, 2)
              HStack(spacing: 4) {
                Text(verbatim: model.payeeName(t)).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                Image(systemName: "pencil.circle.fill").foregroundStyle(.tertiary).accessibilityHidden(true)
              }
            }
          }
          .buttonStyle(.plain)
          .accessibilityHint(Text("Cambia su nombre, su logo o su contacto"))
          MoneyText(minor: t.amount, currency: t.currency, signed: true).font(.largeTitle.bold()).moneyTone(t.amount)
          if let o = t.original { Text("Pagado en \(o.currency): \(fmtMoney(o.amount, o.currency))").font(.subheadline).foregroundStyle(.secondary).privateAmount() }
          HStack(spacing: 6) {
            Text(shortDay(t.bookingDate))
            if let account { Text(verbatim: "· \(account)") }
            if t.status == "pending" { Text("· pendiente").foregroundStyle(.orange) }
          }
          .font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .cardStyle()

        // How it's filed, and changing it.
        VStack(alignment: .leading, spacing: 12) {
          HStack {
            VStack(alignment: .leading, spacing: 2) {
              Text("Categoría").font(.caption).foregroundStyle(.secondary)
              Text(model.categoryName(t.category)).font(.headline)
              Text(source(t)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
              CategoryMenu(ids: [t.id], current: t.category) { newCategory = [t.id] }
            } label: {
              Text("Cambiar")
            }
            .menuStyle(.button).buttonStyle(.bordered)
          }
          if bucketOf(t, t.category) == .transfer {
            Label("Entre tus cuentas: no cuenta como gasto ni como ingreso.", systemImage: "arrow.left.arrow.right")
              .font(.footnote).foregroundStyle(.secondary)
          }
          if !t.tags.isEmpty || !t.note.isEmpty {
            Divider()
            if !t.note.isEmpty { Label { Text(verbatim: t.note) } icon: { Image(systemName: "note.text") }.font(.subheadline) }
            if !t.tags.isEmpty {
              HStack { ForEach(t.tags, id: \.self) { Text(verbatim: "#\($0)").font(.caption.weight(.medium)).padding(.horizontal, 8).padding(.vertical, 3).background(.quaternary, in: .capsule) } }
            }
          }
          Button("Nota, etiquetas y tipo…", systemImage: "pencil") { editing = true }.font(.subheadline)
        }
        .cardStyle()

        // What the bank says.
        VStack(alignment: .leading, spacing: 8) {
          LabeledContent("Concepto") { Text(verbatim: t.description).multilineTextAlignment(.trailing).textSelection(.enabled) }
          if !t.counterparty.isEmpty { LabeledContent("Comercio o persona") { Text(verbatim: t.counterparty).textSelection(.enabled) } }
          LabeledContent("Tipo de movimiento", value: loc(t.kind.label))
          if let v = t.valueDate, v != t.bookingDate { LabeledContent("Fecha valor", value: shortDay(v)) }
        }
        .font(.subheadline)
        .cardStyle()

        if let pair {
          NavigationLink { TxnDetailView(id: pair.id) } label: {
            HStack {
              IconBadge(lucide: "arrow-left-right")
              VStack(alignment: .leading) {
                Text("La otra parte").font(.caption).foregroundStyle(.secondary)
                Text(model.store.accounts.first { $0.id == pair.account }?.shownName ?? payeeOf(pair)).font(.headline)
              }
              Spacer()
              MoneyText(minor: pair.amount, currency: pair.currency, signed: true).moneyTone(pair.amount)
              Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
          }
          .buttonStyle(.plain)
          .cardStyle()
        }

        if let payee, payee.history.count > 1 {
          HStack {
            SectionHeader(title: String(localized: "Con \(model.payeeName(key: payee.history.key, payee.history.payee))"))
            Spacer()
            NavigationLink("Ver todo") { PayeeView(key: payee.history.key) }.font(.subheadline)
          }
          PayeeHistoryCards(h: payee.history)
          VStack(alignment: .leading, spacing: 4) {
            SectionHeader(title: String(localized: "Otros movimientos"))
            ForEach(payee.txns.filter { $0.id != t.id }.prefix(8)) { o in
              NavigationLink { TxnDetailView(id: o.id) } label: { TxnRow(t: o, account: nil) }.buttonStyle(.plain)
              Divider()
            }
          }
          .cardStyle()
        }
      }
      .padding()
      .frame(maxWidth: 800)
      .frame(maxWidth: .infinity)
    }
    .background(Color.canvas)
    .sheet(isPresented: $editing) { TxnEditor(txn: t, account: account) }
    .sheet(item: $profile) { $0 }
    .refreshable { await load() }
  }

  func source(_ t: Txn) -> String {
    switch t.categorySource {
    case "user": String(localized: "La elegiste tú: nada la cambia")
    case "rule": String(localized: "Por una regla (un movimiento parecido que clasificaste, o una transferencia entre tus cuentas)")
    case "ai": String(localized: "La eligió la IA")
    case "provider": String(localized: "La dio tu banco")
    default: (t.category ?? "").isEmpty ? String(localized: "Aún sin clasificar") : String(localized: "Por el nombre del comercio")
    }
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
      ToolbarItem(placement: .primaryAction) {
        Button("Editar", systemImage: "pencil") { editing = ProfileEditor(key: key) }
      }
    }
    .sheet(item: $editing) { $0 }
    // A new contact or website can bring other payees in.
    .task(id: model.profile(key)) { await load() }
  }

  func load() async {
    do { page = try await model.payeePage(key); error = nil } catch { self.error = error.localizedDescription }
    loaded = true
  }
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
