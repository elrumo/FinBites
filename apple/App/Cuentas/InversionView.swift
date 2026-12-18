import Charts
import FinanceCore
import FinanceServer
import FinanceUI
import SwiftUI

/// A security in a portfolio (Inversiones › a row; inversion/[id].vue): what it's worth and has made, its price over
/// time (Yahoo Finance, with the average price paid as a flat line) and every movement of it there.
/// `GET /api/investments/holdings/:id`: `{ holding, portfolio, txns, stats }` (investments.ts holdingPageFor).
struct InversionView: View {
  let id: String
  var body: some View {
    LiveJSON(path: "/api/investments/holdings/\(id)") { j, reload in HoldingPage(j: j, reload: reload) }
  }
}

/// "7,5", to 6 decimals (the web's `units`).
private func units(_ q: Double) -> String { esNumber(q, min: 0, max: 6) }
/// A price per unit (minor units, may have decimals): "110,1234 €", 2 to 4 decimals.
private func unitPrice(_ p: Double, _ currency: String) -> String {
  esNumber(p / pow(10, Double(exponent(currency))), min: 2, max: 4) + fmtMoney(0, currency).drop { $0 != "\u{00A0}" }
}
/// "+12,34 %" or "−3,10 %" from a fraction.
private func signedPct(_ v: Double) -> String { (v >= 0 ? "+" : "−") + pct(abs(v) * 100) }
private func day(_ iso: String) -> String { shortDay(String(iso.prefix(10))) }

struct HoldingPage: View {
  let j: JSONValue
  var reload: () async -> Void = {}

  var body: some View {
    let h = j["holding"], s = j["stats"]
    let currency = h?["currency"]?.string ?? "EUR"
    let value = Int(h?["value"]?.number ?? 0)
    let quantity = h?["quantity"]?.number ?? 0
    let price = h?["price"]?.number ?? 0
    let avgCost = h?["avgCost"]?.number
    let cost = avgCost.map { Int((quantity * $0).rounded()) }
    let gain = cost.map { value - $0 }
    let money = { (minor: Double?) in fmtMoney(Int(minor ?? 0), currency) }
    let eur = currency != "EUR" ? h?["eur"]?.number.map { " · ≈ \(fmtMoney(Int($0)))" } ?? "" : ""
    let mwr = returnStat(s?["mwr"])
    let txns: [Txn] = (try? decodeJSON(j["txns"])) ?? []
    let subtitle = "\(h?["isin"]?.string ?? "") · \(j["portfolio"]?["name"]?.string ?? "")"

    ScrollView {
      VStack(spacing: 16) {
        if h?["unvested"]?.bool == true, let v = h?["vests"]?.string {
          Label("Consolidan el \(shortDay(v))", systemImage: "lock").frame(maxWidth: .infinity, alignment: .leading).cardStyle()
        }

        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12) {
          StatCard(label: String(localized: "Valor"), value: fmtMoney(value, currency), hint: "\(units(quantity)) × \(unitPrice(price, currency))\(eur)", icon: "briefcase")
          StatCard(label: String(localized: "Ganancia"), value: gain.map { fmtMoney($0, currency, signed: true) } ?? "—",
                   hint: gain == nil ? String(localized: "Sin el precio medio de compra")
                     : cost! > 0 ? "\(signedPct(Double(gain!) / Double(cost!))) \(String(localized: "sobre lo invertido"))" : "",
                   icon: "trending-up", tone: gain.map { $0 >= 0 ? ShownCard.Tone.success : .error })
          StatCard(label: String(localized: "Rentabilidad"), value: mwr?.value ?? "—",
                   hint: mwr?.hint ?? String(localized: "Falta alguna compra, venta o traspaso: sin todos los movimientos no se calcula."),
                   icon: "percent", tone: mwr.map { $0.up ? ShownCard.Tone.success : .error })
          StatCard(label: String(localized: "Dividendos e intereses"), value: money(s?["income"]?.number), icon: "hand-coins")
        }

        PriceChart(symbol: h?["symbol"]?.string, currency: currency, avgCost: avgCost, name: h?["name"]?.string ?? "")

        VStack(alignment: .leading, spacing: 8) {
          LabeledContent("Títulos", value: units(quantity))
          LabeledContent("Precio") { Text(unitPrice(price, currency)).privateAmount() }
            .help(priceSource(h))
          if let avgCost { LabeledContent("Precio medio") { Text(unitPrice(avgCost, currency)).privateAmount() } }
          if let n = s?["bought"]?.number, n != 0 { LabeledContent("Comprado") { Text(money(n)).privateAmount() } }
          if let n = s?["sold"]?.number, n != 0 { LabeledContent("Vendido") { Text(money(n)).privateAmount() } }
          if let n = s?["fees"]?.number, n != 0 { LabeledContent("Comisiones") { Text(money(n)).privateAmount() } }
          if let n = s?["taxes"]?.number, n != 0 { LabeledContent("Impuestos") { Text(money(n)).privateAmount() } }
          if let first = s?["first"]?.string { LabeledContent("Desde", value: day(first)) }
        }
        .font(.subheadline)
        .monospacedDigit()
        .cardStyle()

        VStack(alignment: .leading, spacing: 4) {
          SectionHeader(title: String(localized: "Movimientos"))
          if txns.isEmpty {
            Text("Sin movimientos de este valor.").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 12)
          }
          ForEach(txns) { t in
            NavigationLink { TxnDetailView(id: t.id) } label: { MoveRow(t: t) }.buttonStyle(.plain)
            if t.id != txns.last?.id { Divider() }
          }
        }
        .cardStyle()
      }
      .padding()
      .frame(maxWidth: 800)
      .frame(maxWidth: .infinity)
    }
    .background(Color.canvas)
    .refreshable { await reload() }
    .navigationTitle(h?["name"]?.string ?? String(localized: "Inversiones"))
    .navigationSubtitle(subtitle)
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
  }

  /// The money-weighted return: a year's rate past a year, what it made before (the web's `mwr`).
  func returnStat(_ m: JSONValue?) -> (value: String, hint: String, up: Bool)? {
    guard let m, let annual = m["annual"]?.number, let period = m["period"]?.number, let since = m["since"]?.string else { return nil }
    return (m["days"]?.number ?? 0) >= 365
      ? ("\(signedPct(annual)) \(String(localized: "al año"))", String(localized: "Ponderada por el dinero, desde el \(day(since)). Solo con todos tus movimientos."), annual >= 0)
      : (signedPct(period), String(localized: "Desde el \(day(since)), ponderada por el dinero. Solo con todos tus movimientos."), period >= 0)
  }

  func priceSource(_ h: JSONValue?) -> String {
    let at = day(h?["pricedAt"]?.string ?? "")
    switch h?["priceSource"]?.string {
    case "yahoo": return String(localized: "Precio de Yahoo Finance, \(at)")
    case "statement": return String(localized: "Precio del extracto, \(at)")
    default: return ""
    }
  }
}

/// One movement of the security: its kind and day, units × price, and the amount.
private struct MoveRow: View {
  let t: Txn
  var body: some View {
    FlexStack {
      VStack(alignment: .leading, spacing: 2) {
        Text(loc(t.kind.label)).font(.body.weight(.medium))
        HStack(spacing: 4) {
          Text(shortDay(t.bookingDate))
          if let q = t.quantity { Text(verbatim: "· \(units(q))\(t.price.map { " × \(unitPrice($0, t.currency))" } ?? "")").privateAmount() }
        }
        .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
      }
      Spacer(minLength: 8)
      MoneyText(minor: t.amount, currency: t.currency, signed: true).font(.body.weight(.semibold)).moneyTone(t.amount)
      Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary).accessibilityHidden(true)
    }
    .padding(.vertical, 6)
    .contentShape(.rect)
  }
}

/// The price over the range picked, from Yahoo Finance (the app asks it itself: MarketClient), in the holding's
/// currency when Yahoo quotes it in it, else in euros; with the average price paid as a flat line.
private struct PriceChart: View {
  let symbol: String?
  let currency: String
  /// Minor units per unit.
  let avgCost: Double?
  let name: String
  @State private var span = Span.year
  @State private var quote: Quote?
  @State private var loading = true
  @AppStorage("chart.price") private var kind = ChartKind.line

  enum Span: CaseIterable, Identifiable {
    case month, half, year, five, all
    var id: Self { self }
    var label: LocalizedStringKey {
      switch self { case .month: "1 mes"; case .half: "6 meses"; case .year: "1 año"; case .five: "5 años"; case .all: "Todo" }
    }
    var interval: MarketClient.Interval { self == .five ? .week : self == .all ? .month : .day }
    var months: Int { [Span.month: 1, .half: 6, .year: 12, .five: 60][self] ?? 0 }
  }

  struct Point: Identifiable { let id: Int; let date: Date; let price: Double }

  var body: some View {
    let own = quote?.currency == currency
    let avg = own ? avgCost.map { $0 / pow(10, Double(exponent(currency))) } : nil
    let points = (quote?.points ?? []).enumerated().compactMap { i, p in
      parseISODate(String(p.date.prefix(10)) + "T12:00:00.000Z").map { Point(id: i, date: $0, price: own ? p.close : p.eur) }
    }
    let change = points.count > 1 ? points.last!.price / points[0].price - 1 : nil
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline) {
        Text("Precio").font(.headline)
        if let change {
          Text(signedPct(change)).font(.subheadline.weight(.medium)).monospacedDigit().foregroundStyle(change >= 0 ? .green : .red)
        }
        Spacer()
        ChartKindMenu($kind, kinds: [.line, .area, .bar])
      }
      Text(verbatim: (["Yahoo Finance", quote?.symbol, quote?.exchange] as [String?]).compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · "))
        .font(.footnote).foregroundStyle(.secondary)
      if symbol != nil {
        Picker("Periodo", selection: $span) { ForEach(Span.allCases) { Text($0.label).tag($0) } }
          .pickerStyle(.segmented)
          .labelsHidden()
      }
      if symbol != nil && loading && points.isEmpty {
        ProgressView().frame(maxWidth: .infinity, minHeight: 220)
      } else if points.count < 2 {
        Text("Yahoo Finance no tiene su histórico.").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 80)
      } else {
        Chart {
          ForEach(points) { KindMark(kind, x: .value("Fecha", $0.date), y: .value("Precio", $0.price), dots: false) }
          if let avg {
            RuleMark(y: .value("Precio medio", avg))
              .foregroundStyle(.secondary)
              .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
              .annotation(position: .top, alignment: .leading) { Text("Precio medio").font(.caption2).foregroundStyle(.secondary) }
          }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartValues(at: points.map(\.date)) { d in
          points.first { $0.date == d }.map { p in
            ChartValues(d.formatted(.dateTime.day().month(.abbreviated).year()), value: unitPrice(p.price * pow(10, Double(exponent(own ? currency : "EUR"))), own ? currency : "EUR"))
          }
        }
        .frame(height: 220)
        .privateAmount()
        .accessibilityLabel(Text(verbatim: "\(name): \(String(localized: "Precio"))"))
      }
    }
    .cardStyle()
    .task(id: span) { await load() }
  }

  func load() async {
    guard let symbol else { loading = false; return }
    loading = true
    let from = span.months > 0 ? Calendar.current.date(byAdding: .month, value: -span.months, to: .now).map { String(isoString($0).prefix(10)) } : nil
    quote = try? await MarketClient.shared.quote(symbol, interval: span.interval, from: from)
    loading = false
  }
}

#Preview("Una posición") {
  let j: JSONValue = [
    "holding": ["id": "h1", "isin": "IE00B4L5Y983", "symbol": "EUNL.DE", "name": "iShares Core MSCI World", "quantity": 7.5, "avgCost": 9800,
                "price": 11012.5, "value": 82594, "currency": "EUR", "priceSource": "yahoo", "pricedAt": "2026-12-17T10:00:00.000Z",
                "unvested": false, "eur": 82594],
    "portfolio": ["id": "p1", "name": "Trade Republic"],
    "txns": [["id": "t1", "account": "p1", "kind": "buy", "amount": -73500, "bookingDate": "2025-03-04", "isin": "IE00B4L5Y983", "quantity": 7.5, "price": 9800]],
    "stats": ["bought": 73500, "sold": 0, "income": 0, "fees": 100, "taxes": 0, "first": "2025-03-04", "other": 0,
              "mwr": ["annual": 0.0912, "period": 0.1405, "since": "2025-03-04", "days": 653]],
  ]
  NavigationStack { HoldingPage(j: j) }.environment(AppModel.preview())
}
