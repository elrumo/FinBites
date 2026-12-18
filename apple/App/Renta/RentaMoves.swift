import FinanceCore
import FinanceData
import FinanceUI
import SwiftUI

/// Renta › Lo que dicen tus cuentas (RentaMoves.vue): the year's sales with their gains (the oldest shares first, the
/// payslips' ESPP and RSU at what they cost), dividends and interest from the accounts, and what the server's AI finds in
/// the bank movements, each added to the estimate once checked. Below, the payslips' share lots and the security each
/// is, guessed or linked by hand. The server works every figure out (`GET /api/native/v1/renta/moves`, shared/utils/taxable.ts):
/// this shows them and saves the profile. Server mode only: the accounts live there.
struct RentaMoves: View {
  let year: Int
  @Environment(AppModel.self) private var model
  @State private var m: TaxMoves?
  @State private var loadError: String?
  @State private var models: [String] = []
  @State private var aiModel = ""
  @State private var busy = false
  @State private var error: String?

  private var server: ServerStore? { model.store as? ServerStore }
  private func profile(_ y: Int) -> TaxProfile { model.profile(y) ?? emptyProfile(y) }
  private var p: TaxProfile { profile(year) }

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      header
      if busy {
        HStack { ProgressView(); Text("Leyendo tus movimientos de \(String(year))…").foregroundStyle(.secondary) }
          .font(.subheadline)
      }
      if let error { Label(error, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.red) }
      if let m {
        content(m)
      } else if let loadError {
        HStack {
          Label(loadError, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.secondary)
          Button("Reintentar") { Task { await load() } }.buttonStyle(.borderless)
        }
      } else {
        ProgressView().frame(maxWidth: .infinity)
      }
    }
    .cardStyle()
    .task(id: year) { m = nil; error = nil; await load() }
  }

  private var header: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .top, spacing: 12) {
        Image(systemName: "receipt").foregroundStyle(.tint).frame(width: 36, height: 36).background(.tint.opacity(0.12), in: .rect(cornerRadius: 9))
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
          Text("Lo que dicen tus cuentas").font(.headline)
          Text("Ventas, dividendos e intereses de \(String(year)) en tus cuentas, y lo que la IA encuentra en tus movimientos. Revísalo y súmalo a la estimación.")
            .font(.footnote).foregroundStyle(.secondary)
        }
      }
      HStack {
        if models.count > 1 {
          Picker("Modelo", selection: $aiModel) { ForEach(models, id: \.self) { Text(verbatim: $0).tag($0) } }
            .pickerStyle(.menu).labelsHidden().fixedSize()
        }
        if !models.isEmpty {
          Button("Buscar con la IA", systemImage: "sparkles") { scan() }.buttonStyle(.borderedProminent).disabled(busy)
        }
      }
    }
  }

  @ViewBuilder private func content(_ m: TaxMoves) -> some View {
    let gains = gainsItem(m), income = incomeItem(m), abroad = abroadItem(m)
    let found = m.found.filter { $0.sale != true }
    let items = ([gains, income, abroad].compactMap { $0 } + found.map(\.item)).filter { abs($0.amount) >= 0.01 }
    let pending = items.filter { state($0) != .added }

    if m.sales.isEmpty && items.isEmpty && m.found.isEmpty {
      Text("No hay ventas, dividendos ni intereses de \(String(year)) en tus cuentas. Busca con la IA otros ingresos y deducciones en tus movimientos.")
        .font(.subheadline).foregroundStyle(.secondary)
    }

    if !m.sales.isEmpty {
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          eyebrow("Ventas de \(String(year))")
          Spacer()
          if let gains { addButton(gains, label: "Sumar \(signed(gains.amount))") }
        }
        rows(m.sales) { s in saleRow(s, m) }
      }
    }

    let paid = [income, abroad].compactMap { $0 }.filter { $0.amount >= 0.01 }
    if !paid.isEmpty {
      VStack(alignment: .leading, spacing: 8) {
        eyebrow("Dividendos e intereses")
        rows(paid) { x in
          HStack(alignment: .top) {
            itemText(x)
            Spacer()
            AmountText(x.amount).font(.subheadline)
            addButton(x, label: "Sumar")
          }
        }
        moves(m.income.txns)
      }
    }

    if !found.isEmpty {
      VStack(alignment: .leading, spacing: 8) {
        eyebrow("Encontrado por la IA en tus movimientos")
        rows(found) { f in
          VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
              itemText(f.item)
              Spacer()
              AmountText(f.amount).font(.subheadline)
            }
            HStack {
              addButton(f.item, label: "Sumar")
              Button("No cuenta", systemImage: "xmark") { drop(f.ids) }.buttonStyle(.borderless).controlSize(.small)
            }
            moves(f.txns)
          }
        }
      }
    }

    if pending.count > 1 {
      Button("Sumar todo a la estimación", systemImage: "plus") { add(pending) }
        .buttonStyle(.borderedProminent).frame(maxWidth: .infinity, alignment: .trailing)
    }

    if !m.lots.isEmpty { Divider(); lots(m) }
  }

  // MARK: Rows

  private func saleRow(_ s: TaxMoves.Sale, _ m: TaxMoves) -> some View {
    HStack(alignment: .top) {
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 6) {
          Text(verbatim: "\(s.name) · \(shortDay(s.date))").font(.subheadline.weight(.medium))
          if s.estimated == true { badge(Text("Cobrada en el banco")) }
        }
        Text(verbatim: saleLine(s)).font(.caption).foregroundStyle(.secondary).privateAmount()
        if !s.from.isEmpty {
          Text(verbatim: s.from.map(fromText).joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).privateAmount()
        }
        if s.deferred > 0 {
          Text("Compraste más en los dos meses de antes o de después: \(eur(s.deferred)) de la pérdida se aplaza hasta que vendas esas (art. 33.5.f LIRPF).")
            .font(.caption).foregroundStyle(.orange)
        }
        ForEach(s.warn, id: \.self) { Text(warnText($0)).font(.caption).foregroundStyle(.orange) }
        if let ids = s.ids {
          Picker("Acciones vendidas", selection: Binding(get: { s.security ?? "" }, set: { if !$0.isEmpty { linkSale(s, $0) } })) {
            if s.security == nil { Text("¿Qué acciones vendiste?").tag("") }
            ForEach(choices(m), id: \.id) { Text(verbatim: $0.label).tag($0.id) }
          }
          .pickerStyle(.menu).labelsHidden().controlSize(.small)
          FlowLayout(spacing: 8) {
            NavigationLink("Ver movimiento") { TxnDetailView(id: s.id) }.buttonStyle(.borderless)
            Button("No cuenta", systemImage: "xmark") { drop(ids) }.buttonStyle(.borderless)
          }
          .controlSize(.small).padding(.top, 2)
        }
      }
      Spacer()
      if let gain = s.gain {
        AmountText(gain, format: signed).font(.subheadline.weight(.medium)).foregroundStyle(gain >= 0 ? .green : .red)
      }
    }
  }

  private func lots(_ m: TaxMoves) -> some View {
    DisclosureGroup("Acciones de tus nóminas (\(m.lots.count) lotes)") {
      VStack(alignment: .leading, spacing: 10) {
        Text("Lo que compraste (ESPP) o recibiste (RSU) con tus nóminas. Cuestan lo que pagaste más lo que la nómina ya tributó como retribución en especie, así ese descuento no tributa dos veces al vender. Vincula cada lote a las acciones de tu cuenta de inversión: una compra suya de esas fechas es el mismo lote.")
          .font(.caption).foregroundStyle(.secondary)
        Menu("Vincular todos a…") {
          ForEach(lotChoices(m), id: \.id) { c in Button(c.label) { linkAll(c.id, m) } }
        }
        .fixedSize()
        rows(m.lots) { l in
          VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
              badge(Text(verbatim: l.kind.uppercased()))
              Text(verbatim: lotWhen(l)).font(.subheadline.weight(.medium))
            }
            Text(verbatim: lotLine(l)).font(.caption).foregroundStyle(.secondary).privateAmount()
            if l.buy != nil {
              Text("Es la compra de tu cuenta de inversión de esas fechas.").font(.caption).foregroundStyle(.secondary)
            } else if l.security == nil {
              Text("Elige qué acciones son, o pon el ticker de tu empresa en Ajustes.").font(.caption).foregroundStyle(.orange)
            } else if l.units == nil {
              Text("No hay cotización de ese mes: no cuenta en las ventas.").font(.caption).foregroundStyle(.orange)
            }
            Picker("Acciones de este lote", selection: Binding(get: { l.linked ? l.security ?? AUTO : AUTO }, set: { linkLot(l.key, $0) })) {
              ForEach(lotChoices(m), id: \.id) { Text(verbatim: $0.label).tag($0.id) }
            }
            .pickerStyle(.menu).labelsHidden().controlSize(.small)
          }
        }
      }
      .padding(.top, 8)
    }
    .font(.subheadline)
  }

  /// The movements a figure comes from, each opening Movimiento.
  private func moves(_ txns: [TaxMoves.Move]) -> some View {
    DisclosureGroup("Movimientos (\(txns.count))") {
      VStack(spacing: 0) {
        ForEach(txns) { x in
          NavigationLink { TxnDetailView(id: x.id) } label: {
            HStack {
              Text(verbatim: "\(shortDay(x.date)) · \(x.payee)").lineLimit(1)
              Spacer()
              if let a = x.amount { AmountText(a) }
            }
            .padding(.vertical, 5).contentShape(.rect)
          }
          .buttonStyle(.plain)
        }
      }
      .font(.caption)
    }
    .font(.caption)
  }

  private func rows<T>(_ xs: [T], @ViewBuilder _ row: @escaping (T) -> some View) -> some View {
    VStack(spacing: 0) {
      ForEach(Array(xs.enumerated()), id: \.offset) { i, x in
        row(x).padding(.vertical, 8)
        if i < xs.count - 1 { Divider() }
      }
    }
  }

  private func eyebrow(_ s: LocalizedStringKey) -> some View {
    Text(s).font(.caption.weight(.semibold)).textCase(.uppercase).foregroundStyle(.secondary)
  }

  private func badge(_ t: Text) -> some View {
    t.font(.caption2).padding(.horizontal, 6).padding(.vertical, 2).background(.quaternary, in: .capsule)
  }

  private func itemText(_ x: RentaItem) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(spacing: 6) {
        Text(verbatim: x.label).font(.subheadline.weight(.medium))
        badge(Text(LocalizedStringKey(x.kind.label)))
      }
      if !x.note.isEmpty { Text(verbatim: x.note).font(.caption).foregroundStyle(.secondary).privateAmount() }
    }
  }

  private func addButton(_ x: RentaItem, label: LocalizedStringKey) -> some View {
    let s = state(x)
    return Button { add([x]) } label: {
      Label(s == .added ? "Sumado" : s == .changed ? "Actualizar cifra" : label, systemImage: s == .added ? "checkmark" : "plus")
    }
    .buttonStyle(.bordered).controlSize(.small).disabled(s == .added)
  }

  // MARK: What goes into the estimate

  private func gainsItem(_ m: TaxMoves) -> RentaItem? {
    let g = m.gains
    guard !m.sales.isEmpty else { return nil }
    var notes = [String(localized: "\(m.sales.count) ventas, primero las acciones más antiguas (FIFO, art. 37.2 LIRPF): ganancias \(eur(g.won)), pérdidas \(eur(-g.lost))")]
    if g.deferred != 0 { notes.append(String(localized: "\(eur(g.deferred)) de pérdidas aplazadas por recompra (art. 33.5.f LIRPF)")) }
    if g.unknown != 0 { notes.append(String(localized: "\(g.unknown) sin coste conocido, no sumadas")) }
    return RentaItem(kind: .savings, label: String(localized: "Ventas de acciones y fondos \(String(year))"), amount: g.net, note: notes.joined(separator: "; "))
  }

  private func incomeItem(_ m: TaxMoves) -> RentaItem {
    let i = m.income
    return RentaItem(kind: .savings, label: String(localized: "Dividendos e intereses \(String(year))"), amount: r2((i.dividends ?? 0) + (i.interest ?? 0)),
                     note: String(localized: "Cobrados en tus cuentas. Si te los pagaron netos, el bruto está en el certificado de tu banco o bróker."))
  }

  // ponytail: capped at the savings scale's first 19 %, not the real average rate (art. 80 LIRPF), as the web.
  private func abroadItem(_ m: TaxMoves) -> RentaItem {
    let i = m.income
    return RentaItem(kind: .extraDed, label: String(localized: "Doble imposición internacional \(String(year))"), amount: r2(min(i.withheld ?? 0, 0.19 * (i.dividends ?? 0))),
                     note: String(localized: "Impuestos retenidos en el extranjero sobre tus dividendos, hasta el 19 % de lo cobrado (art. 80 LIRPF)."))
  }

  private enum ItemState { case new, changed, added }
  /// new: not in the estimate; changed: there, with another amount; added: as it is.
  private func state(_ x: RentaItem) -> ItemState {
    guard let had = p.items.first(where: { $0.label.lowercased() == x.label.lowercased() }) else { return .new }
    return abs(had.amount - x.amount) < 0.01 ? .added : .changed
  }

  private func add(_ xs: [RentaItem]) { change([mergeProfile(p, facts: nil, items: .array(xs.map(\.json)))]) }

  /// A find the user says doesn't count: out of the list, and its movements out of the next search.
  private func drop(_ ids: [String]) {
    var next = p
    next.found = p.found?.filter { $0.ids.first != ids.first }
    next.skipped = (p.skipped ?? []) + ids
    change([next])
  }

  // MARK: Linking shares

  private let AUTO = "auto"
  private func choices(_ m: TaxMoves) -> [(id: String, label: String)] {
    m.securities.map { ($0.id, $0.name == $0.id ? $0.id : "\($0.name) · \($0.id)") }
  }
  private func lotChoices(_ m: TaxMoves) -> [(id: String, label: String)] {
    let company = m.company.map { c in m.securities.first { $0.id == c }?.name ?? c }
    return [(AUTO, company.map { String(localized: "Automático: \($0)") } ?? String(localized: "Automático"))] + choices(m)
  }
  private func linkProfile(_ y: Int, _ keys: [String], _ sec: String) -> TaxProfile {
    var next = profile(y), links = next.links ?? [:]
    for k in keys { links[k] = sec == AUTO ? nil : sec }
    next.links = links // empty, not nil: the server then clears the last link
    return next
  }
  /// A lot's link lives in the profile of the year of its payslips (`YYYY-MM:espp`).
  private func linkLot(_ key: String, _ sec: String) {
    guard let y = Int(key.prefix(4)) else { return }
    change([linkProfile(y, [key], sec)])
  }
  private func linkAll(_ sec: String, _ m: TaxMoves) {
    let keys = m.lots.map(\.key)
    change(Set(keys.compactMap { Int($0.prefix(4)) }).sorted().map { y in linkProfile(y, keys.filter { $0.hasPrefix("\(y)-") }, sec) })
  }
  private func linkSale(_ s: TaxMoves.Sale, _ sec: String) {
    var next = p
    next.found = p.found?.map { f in var f = f; if f.ids.first == s.id { f.security = sec }; return f }
    change([next])
  }

  // MARK: Server

  private func load() async {
    guard let server else { return }
    var path = "/api/native/v1/renta/moves?year=\(year)"
    if let t = model.settings.ticker, !t.isEmpty { path += "&ticker=" + (t.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? t) }
    do {
      let j = try await server.web("GET", path)
      m = try JSONDecoder().decode(TaxMoves.self, from: Data(j.stringify().utf8))
      loadError = nil
    } catch is CancellationError {
    } catch {
      loadError = message(error)
    }
    if models.isEmpty, case .array(let ms)? = try? await server.web("GET", "/api/native/v1/models") {
      models = ms.compactMap(\.string)
      if aiModel.isEmpty { aiModel = models.first ?? "" }
    }
  }

  /// Buscar con la IA: the server's AI looks through the year's bank movements and stores what it finds in the profile.
  private func scan() {
    guard let server, !busy else { return }
    busy = true
    error = nil
    Task {
      defer { busy = false }
      do {
        let ticker = model.settings.ticker.flatMap { $0.isEmpty ? nil : JSONValue.string($0) }
        try await server.web("POST", "/api/native/v1/renta/scan", json: ["year": JSONValue(year), "model": aiModel.isEmpty ? nil : .string(aiModel), "ticker": ticker])
        await server.refresh()
        await load()
      } catch {
        self.error = message(error)
      }
    }
  }

  /// Saves the profiles (the outbox sends them before this goes on), then asks for the figures again.
  private func change(_ next: [TaxProfile]) {
    Task {
      await model.run { for x in next { try await model.store.save(profile: x) } }
      await load()
    }
  }

  private func message(_ e: Error) -> String { (e as? LocalizedError)?.errorDescription ?? "\(e)" }

  // MARK: Words

  private func r2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
  private func units(_ n: Double) -> String { esNumber(n, min: 0, max: 4) }
  private func signed(_ v: Double) -> String { (v > 0 ? "+" : "") + eur(v) }

  private func saleLine(_ s: TaxMoves.Sale) -> String {
    var out = s.units.map { String(localized: "\(units($0)) acciones") + " · " } ?? ""
    out += String(localized: "vendidas por \(s.proceeds.map(eur) ?? "—")")
    if let c = s.cost { out += ", " + String(localized: "costaron \(eur(c))") }
    return out
  }

  private func fromText(_ f: TaxMoves.From) -> String {
    let d = shortDay(f.date)
    let what = switch f.kind {
    case "buy": String(localized: "compra del \(d)")
    case "espp": String(localized: "ESPP de la nómina, \(d)")
    case "rsu": String(localized: "RSU de la nómina, \(d)")
    default: String(localized: "al precio medio de tu bróker")
    }
    return "\(units(f.units)) × \(what) (\(eur(f.cost)))"
  }

  private func warnText(_ w: String) -> LocalizedStringKey {
    switch w {
    case "noSecurity": "¿De qué acciones era esta venta? Elígelo para calcular lo que ganaste."
    case "noPrice": "No hay cotización de ese día para saber cuántas acciones eran."
    case "avgCost": "Parte de las acciones son de antes de lo que tiene la app: cuestan lo que dice el precio medio de tu bróker."
    case "noRate": "Falta el cambio de divisa de ese día."
    default: "No sé lo que costaron: añade sus compras (importa el extracto del bróker) o súmalo a mano."
    }
  }

  private func lotLine(_ l: TaxMoves.Lot) -> String {
    var parts: [String] = []
    if l.paid != 0 { parts.append(String(localized: "Pagaste \(eur(l.paid))")) }
    parts.append(l.inKind != 0 ? String(localized: "tributó en especie \(eur(l.inKind))") : String(localized: "sin especie en la nómina"))
    parts.append(String(localized: "coste \(eur(l.cost))"))
    if let u = l.units { parts.append(String(localized: "\(units(u)) acciones")) }
    return parts.joined(separator: " · ")
  }

  /// "marzo de 2026", or "ene – marzo de 2026" for an ESPP lot that gathered several months.
  private func lotWhen(_ l: TaxMoves.Lot) -> String {
    guard let a = l.months.first, let b = l.months.last else { return "" }
    if a == b { return monthTitle(b) }
    let first = midMonth(a).formatted(a.prefix(4) == b.prefix(4) ? .dateTime.month(.abbreviated) : .dateTime.month(.abbreviated).year())
    return "\(first) – \(monthTitle(b))"
  }
}

/// `GET /api/native/v1/renta/moves` (shared/utils/taxable.ts `TaxMoves`). A figure the server can't work out comes as null.
struct TaxMoves: Decodable {
  struct From: Decodable { let kind: String, date: String, units: Double, cost: Double }
  struct Sale: Decodable {
    let id: String
    let ids: [String]?
    let date: String
    let security: String?
    let name: String
    let units, proceeds, cost, gain: Double?
    let deferred: Double
    let from: [From]
    let estimated: Bool?
    let warn: [String]
  }
  struct Gains: Decodable { let won, lost, deferred, net: Double; let unknown: Int }
  struct Move: Decodable, Identifiable { let id, date, payee: String; let amount: Double? }
  struct Income: Decodable { let dividends, interest, withheld: Double?; let txns: [Move] }
  struct Found: Decodable {
    let kind: RentaKind
    let label: String
    let amount: Double
    let note: String
    let ids: [String]
    let sale: Bool?
    let security: String?
    let txns: [Move]
    var item: RentaItem { RentaItem(kind: kind, label: label, amount: amount, note: note) }
  }
  struct Lot: Decodable {
    let key, kind: String
    let paid, inKind, cost: Double
    let months: [String]
    let security: String?
    let linked: Bool
    let units: Double?
    let buy: String?
  }
  struct Security: Decodable { let id, name: String }
  let sales: [Sale]
  let gains: Gains
  let income: Income
  let found: [Found]
  let lots: [Lot]
  let company: String?
  let securities: [Security]
}
