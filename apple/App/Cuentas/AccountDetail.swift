import Charts
import FinanceCore
import FinanceData
import FinanceUI
import SwiftUI

/// An account opened from Inicio, Cuentas or Inversiones (`AppModel.openAccount`): a sheet on iPhone and iPad
/// (AppChrome), the inspector beside the screen on the Mac (MacRootView).
struct OpenAccount: Identifiable { let id: String }

/// An account's page: its balance, what came in and went out over the last 12 months and month by month, what it holds
/// when it's a portfolio (the server's), and its movements, each opening its page.
struct AccountDetail: View {
  let id: String
  @Environment(AppModel.self) private var model
  @State private var editing: Account?
  @State private var limit = 60
  @AppStorage("chart.account") private var kind = ChartKind.bar

  var body: some View {
    NavigationStack {
      Group {
        if let a = model.store.accounts.first(where: { $0.id == id }) {
          content(a)
        } else {
          ContentUnavailableView("Cuenta no encontrada", systemImage: "wallet.bifold")
        }
      }
      .navigationTitle(model.store.accounts.first { $0.id == id }?.shownName ?? "")
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cerrar", systemImage: "xmark") { model.openAccount = nil }
        }
        ToolbarItem(placement: .primaryAction) {
          Button("Editar", systemImage: "pencil") { editing = model.store.accounts.first { $0.id == id } }
        }
      }
      .sheet(item: $editing) { AccountEditor(account: $0) }
    }
  }

  func content(_ a: Account) -> some View {
    let ts = model.store.transactions.filter { $0.account == a.id }.sorted { $0.bookingDate > $1.bookingDate }
    let cur = a.currency
    // In the account's currency; a euro account's movements in another currency by their euro value.
    let value = { (t: Txn) -> Int? in t.currency == cur ? t.amount : cur == "EUR" ? t.eur : nil }
    let thisMonth = String(isoString(.now).prefix(7))
    let months = (0..<12).reversed().map { shiftMonth(thisMonth, -$0) }
    let since = months.first ?? thisMonth
    let year = ts.filter { String($0.bookingDate.prefix(7)) >= since }
    let inflow = year.compactMap(value).filter { $0 > 0 }.reduce(0, +)
    let outflow = -year.compactMap(value).filter { $0 < 0 }.reduce(0, +)
    let byMonth = Dictionary(grouping: year) { String($0.bookingDate.prefix(7)) }
    let names = Dictionary(model.store.accounts.map { ($0.id, $0.shownName) }) { x, _ in x }

    return ScrollView {
      VStack(spacing: 16) {
        header(a)

        if !ts.isEmpty {
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
            stat("Ha entrado", inflow, cur, "arrow.down.left", hint: String(localized: "Últimos 12 meses"))
            stat("Ha salido", outflow, cur, "arrow.up.right", hint: String(localized: "Últimos 12 meses"))
            VStack(alignment: .leading, spacing: 6) {
              Label("Movimientos", systemImage: "number").font(.subheadline).foregroundStyle(.secondary)
              Text("\(ts.count)").font(.title2.bold())
              if let first = ts.last?.bookingDate, let last = ts.first?.bookingDate {
                Text("\(shortDay(first)) – \(shortDay(last))").font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
              }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
          }

          if inflow > 0 || outflow > 0 {
            VStack(alignment: .leading, spacing: 8) {
              HStack(alignment: .firstTextBaseline) {
                SectionHeader(title: String(localized: "Mes a mes"), hint: String(localized: "Lo que entra, arriba; lo que sale, abajo"))
                ChartKindMenu($kind)
              }
              Chart {
                ForEach(months, id: \.self) { m in
                  let list = (byMonth[m] ?? []).compactMap(value)
                  let day = midMonth(m)
                  KindMark(kind, x: .value("Mes", day, unit: .month), y: .value("Importe", fromMinor(list.filter { $0 > 0 }.reduce(0, +), cur)), series: .value("Serie", "in"))
                    .foregroundStyle(.green).cornerRadius(3)
                  KindMark(kind, x: .value("Mes", day, unit: .month), y: .value("Importe", fromMinor(list.filter { $0 < 0 }.reduce(0, +), cur)), series: .value("Serie", "out"))
                    .foregroundStyle(Color.accentColor).cornerRadius(3)
                }
              }
              .chartXAxis { AxisMarks(values: .stride(by: .month, count: 2)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.month(.abbreviated)) } }
              .chartValues(at: months.map(midMonth)) { d in
                guard let m = months.first(where: { midMonth($0) == d }) else { return nil }
                let list = (byMonth[m] ?? []).compactMap(value)
                return ChartValues(monthTitle(m).capitalized, [(Color.green, String(localized: "Ha entrado"), fmtMoney(list.filter { $0 > 0 }.reduce(0, +), cur)),
                                                              (Color.accentColor, String(localized: "Ha salido"), fmtMoney(-list.filter { $0 < 0 }.reduce(0, +), cur))])
              }
              .frame(height: 180)
              .privateAmount()
            }
            .cardStyle()
          }
        }

        if a.type == .brokerage, model.store is ServerStore { Portfolio(account: a.id) }

        VStack(alignment: .leading, spacing: 4) {
          SectionHeader(title: String(localized: "Movimientos"))
          if ts.isEmpty {
            Text("Esta cuenta aún no tiene movimientos.").font(.footnote).foregroundStyle(.secondary).padding(.vertical, 4)
          }
          let shown = Array(ts.prefix(limit))
          ForEach(Dictionary(grouping: shown) { String($0.bookingDate.prefix(7)) }.sorted { $0.key > $1.key }, id: \.key) { month, list in
            Text(monthTitle(month).capitalized).font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 10)
            ForEach(list) { t in
              NavigationLink { TxnDetailView(id: t.id) } label: { TxnRow(t: t, account: a.id == t.account ? nil : names[t.account]) }
                .buttonStyle(.plain)
              Divider()
            }
          }
          if ts.count > limit {
            Button("Ver \(min(200, ts.count - limit)) más") { limit += 200 }.font(.subheadline).buttonStyle(.borderless).padding(.top, 6)
          }
        }
        .cardStyle()
      }
      .padding()
      .frame(maxWidth: 800)
      .frame(maxWidth: .infinity)
    }
    .background(Color.canvas)
    .refreshable { await model.store.refresh() }
  }

  func header(_ a: Account) -> some View {
    let row = AccountRow(a: a)
    return VStack(spacing: 8) {
      IconBadge(lucide: a.type.icon).scaleEffect(1.4).padding(.bottom, 6)
      Text(a.shownName).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
      if !row.detail.isEmpty { Text(row.detail).font(.subheadline).foregroundStyle(.secondary) }
      let balances = balancesOf(a)
      if balances.isEmpty {
        Text(verbatim: "—").font(.largeTitle.bold()).foregroundStyle(.secondary)
      }
      ForEach(balances, id: \.currency) { b in
        MoneyText(minor: b.amount, currency: b.currency).font(.largeTitle.bold()).lineLimit(1).minimumScaleFactor(0.6)
      }
      HStack(spacing: 6) {
        Text(loc(a.type.label))
        if let at = a.balanceAt.flatMap(parseISODate) { Text("· al \(at.formatted(.dateTime.day().month(.abbreviated)))") }
        if !a.inNetWorth { Text("· fuera del patrimonio") }
      }
      .font(.footnote).foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity)
    .cardStyle()
  }

  func stat(_ title: LocalizedStringKey, _ minor: Int, _ currency: String, _ icon: String, hint: String) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Label(title, systemImage: icon).font(.subheadline).foregroundStyle(.secondary)
      MoneyText(minor: minor, currency: currency).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.6)
      Text(hint).font(.caption).foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .cardStyle()
  }
}

/// A brokerage account's portfolio, as Inversiones has it (`GET /api/investments`, the portfolio with its id): what it's
/// worth and has made, and each holding, opening its page.
private struct Portfolio: View {
  let account: String

  var body: some View {
    LiveJSON(path: "/api/investments") { j, _ in
      if let p = (j["portfolios"]?.array ?? []).first(where: { $0["id"]?.string == account }) {
        let euros = { (v: JSONValue?) in Int((v?.number ?? 0).rounded()) }
        VStack(alignment: .leading, spacing: 10) {
          HStack(alignment: .firstTextBaseline) {
            SectionHeader(title: String(localized: "Cartera"))
            VStack(alignment: .trailing, spacing: 2) {
              MoneyText(minor: euros(p["value"])).font(.headline)
              if p["costKnown"]?.bool == true {
                MoneyText(minor: euros(p["gain"]), signed: true).font(.footnote).moneyTone(euros(p["gain"]))
              }
            }
          }
          ForEach(Array((p["holdings"]?.array ?? []).enumerated()), id: \.offset) { _, h in
            NavigationLink { InversionView(id: h["id"]?.string ?? "") } label: { HoldingRow(h: h).contentShape(.rect) }
              .buttonStyle(.plain)
            Divider()
          }
          if euros(p["income12m"]) != 0 {
            HStack(spacing: 4) {
              Text("Dividendos e intereses (12 meses)")
              Spacer()
              MoneyText(minor: euros(p["income12m"]))
            }
            .font(.footnote).foregroundStyle(.secondary)
          }
        }
        .cardStyle()
      }
    }
  }
}

#Preview("Cuenta") {
  let model = AppModel.preview()
  return AccountDetail(id: model.store.accounts.first?.id ?? "").environment(model)
}
