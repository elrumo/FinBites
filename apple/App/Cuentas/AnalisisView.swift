import Charts
import FinanceCore
import FinanceData
import FinanceUI
import SwiftUI

/// Análisis (analisis.vue): where the money goes in a period, worked out by the server (`GET /api/analysis`) with the
/// categories, rules and payslips it has. On the device there's no such analysis yet: it says a server does it.
struct AnalisisView: View {
  var embedded = false
  @Environment(AppModel.self) private var model
  @State private var period = "12m"

  var body: some View {
    if embedded { content } else { NavigationStack { content } }
  }

  var periods: [(String, String)] {
    let now = Date.now
    let year = Calendar.current.component(.year, from: now)
    var out = [("12m", String(localized: "Últimos 12 meses")), (String(year), String(year)), (String(year - 1), String(year - 1))]
    for i in 0..<12 {
      let d = Calendar.current.date(byAdding: .month, value: -i, to: now)!
      let ym = String(isoString(d).prefix(7))
      out.append((ym, monthTitle(ym)))
    }
    return out
  }

  var content: some View {
    Group {
      if model.store is ServerStore {
        LiveJSON(path: "/api/analysis?period=\(period)") { a, reload in
          ScrollView {
            VStack(spacing: 20) {
              Summary(s: a["summary"])
              Insights(list: a["insights"]?.array ?? [])
              MonthsChart(months: a["months"]?.array ?? [])
              Categories(list: a["summary"]?["categories"]?.array ?? [])
              Merchants(list: a["summary"]?["merchants"]?.array ?? [])
              Recurring(list: a["recurring"]?.array ?? [])
              PayMatches(list: a["pay"]?["matches"]?.array ?? [])
              if let n = a["uncategorised"]?.number, n > 0 {
                Label("\(Int(n)) gastos sin categoría: dales una en Movimientos.", systemImage: "circle.dashed")
                  .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
              }
            }
            .padding()
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
          }
          .background(Color.canvas)
          .refreshable { await reload() }
        }
      } else {
        NeedsServerView(what: String(localized: "El análisis lo hace tu servidor"))
      }
    }
    .navigationTitle("Análisis")
    .navigationSubtitle(String(localized: "A dónde va tu dinero, mes a mes"))
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        Picker("Periodo", selection: $period) { ForEach(periods, id: \.0) { Text($0.1).tag($0.0) } }
          .pickerStyle(.menu)
      }
    }
    .accountButton()
  }
}

/// A minor-unit euro figure from the analysis.
private func euros(_ v: JSONValue?) -> Int { Int(v?.number ?? 0) }

private struct Summary: View {
  let s: JSONValue?
  var body: some View {
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12) {
      tile("Ingresos", euros(s?["income"]), "arrow.down.left", .green)
      tile("Gastos", euros(s?["spending"]), "arrow.up.right", .primary)
      tile("Ahorro e inversión", euros(s?["saving"]), "banknote", .blue)
      tile("Gastos fijos", euros(s?["fixed"]), "repeat", .secondary)
    }
  }

  func tile(_ label: LocalizedStringKey, _ minor: Int, _ icon: String, _ tint: Color) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Label(label, systemImage: icon).font(.subheadline).foregroundStyle(.secondary)
      MoneyText(minor: minor).font(.title2.bold()).foregroundStyle(tint)
    }
    .cardStyle()
  }
}

/// The server's insights: a Spanish template and its values (`{amount}` comes formatted; a period, a day or a
/// category comes raw and is worded here).
private struct Insights: View {
  let list: [JSONValue]

  static func text(_ i: JSONValue) -> String {
    var s = loc(i["text"]?.string ?? "")
    for (k, v) in i["params"]?.object ?? JSONObject() {
      let raw = v.string ?? v.number.map { esNumber($0, min: 0, max: 2) } ?? ""
      let shown = switch k {
      case "period": monthTitle(raw)
      case "date": shortDay(raw)
      case "category": category(raw).map { loc($0.label) } ?? raw
      default: raw
      }
      s = s.replacingOccurrences(of: "{\(k)}", with: shown)
    }
    return s
  }

  func tint(_ tone: String?) -> Color {
    switch tone { case "success": .green; case "warning": .orange; case "error": .red; case "info": .blue; default: .secondary }
  }

  var body: some View {
    if !list.isEmpty {
      VStack(alignment: .leading, spacing: 10) {
        ForEach(Array(list.enumerated()), id: \.offset) { _, i in
          HStack(alignment: .top, spacing: 10) {
            IconBadge(lucide: i["icon"]?.string ?? "info", tint: tint(i["tone"]?.string))
            Text(Self.text(i)).font(.subheadline).privateAmount()
            Spacer(minLength: 0)
          }
        }
      }
      .cardStyle()
    }
  }
}

private struct MonthsChart: View {
  let months: [JSONValue]
  var body: some View {
    if months.count > 1 {
      VStack(alignment: .leading, spacing: 8) {
        SectionHeader(title: String(localized: "Mes a mes"), hint: String(localized: "Lo que entra y lo que sale cada mes"))
        Chart {
          ForEach(Array(months.enumerated()), id: \.offset) { _, m in
            let month = m["month"]?.string ?? ""
            BarMark(x: .value("Mes", month), y: .value("Importe", Double(euros(m["income"])) / 100))
              .foregroundStyle(by: .value("Tipo", String(localized: "Ingresos")))
              .position(by: .value("Tipo", String(localized: "Ingresos")))
            BarMark(x: .value("Mes", month), y: .value("Importe", Double(euros(m["spending"])) / 100))
              .foregroundStyle(by: .value("Tipo", String(localized: "Gastos")))
              .position(by: .value("Tipo", String(localized: "Gastos")))
          }
        }
        .chartForegroundStyleScale([String(localized: "Ingresos"): Color.green, String(localized: "Gastos"): Color.accentColor])
        .chartXAxis { AxisMarks { v in AxisValueLabel { Text(monthTitle(v.as(String.self) ?? "").prefix(3)) } } }
        .frame(height: 200)
        .privateAmount()
      }
      .cardStyle()
    }
  }
}

private struct Categories: View {
  let list: [JSONValue]
  var body: some View {
    if !list.isEmpty {
      let total = max(list.reduce(0) { $0 + euros($1["amount"]) }, 1)
      VStack(alignment: .leading, spacing: 10) {
        SectionHeader(title: String(localized: "A dónde va"), hint: String(localized: "Gastos por categoría"))
        ForEach(Array(list.enumerated()), id: \.offset) { _, c in
          let cat = category(c["id"]?.string)
          let amount = euros(c["amount"])
          VStack(alignment: .leading, spacing: 4) {
            HStack {
              IconBadge(lucide: cat?.icon ?? "circle-dashed", tint: cat == nil ? .secondary : .accentColor)
              Text(cat.map { loc($0.label) } ?? String(localized: "Sin categoría"))
              Spacer()
              MoneyText(minor: amount).font(.body.weight(.semibold))
            }
            ProgressView(value: Double(amount), total: Double(total)).tint(.accentColor).privateAmount()
          }
        }
      }
      .cardStyle()
    }
  }
}

private struct Merchants: View {
  let list: [JSONValue]
  var body: some View {
    if !list.isEmpty {
      VStack(alignment: .leading, spacing: 10) {
        SectionHeader(title: String(localized: "Dónde más gastas"))
        ForEach(Array(list.prefix(10).enumerated()), id: \.offset) { _, m in
          HStack {
            Text(verbatim: m["payee"]?.string ?? "").lineLimit(1)
            Text("\(Int(m["count"]?.number ?? 0)) pagos").font(.footnote).foregroundStyle(.secondary)
            Spacer()
            MoneyText(minor: euros(m["amount"]))
          }
        }
      }
      .cardStyle()
    }
  }
}

private struct Recurring: View {
  let list: [JSONValue]
  func every(_ e: String?) -> String {
    switch e { case "week": String(localized: "cada semana"); case "quarter": String(localized: "cada trimestre"); case "year": String(localized: "cada año"); default: String(localized: "cada mes") }
  }
  var body: some View {
    if !list.isEmpty {
      VStack(alignment: .leading, spacing: 10) {
        SectionHeader(title: String(localized: "Cargos periódicos"), hint: String(localized: "Suscripciones, recibos y cuotas"))
        ForEach(Array(list.enumerated()), id: \.offset) { _, r in
          HStack {
            VStack(alignment: .leading) {
              Text(verbatim: r["payee"]?.string ?? "").lineLimit(1)
              Text("\(every(r["every"]?.string)) · próximo \(shortDay(r["next"]?.string ?? ""))").font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            MoneyText(minor: abs(euros(r["amount"])))
          }
        }
      }
      .cardStyle()
    }
  }
}

/// Each payslip's net against the deposit that paid it.
private struct PayMatches: View {
  let list: [JSONValue]
  func status(_ s: String?) -> (String, Color) {
    switch s {
    case "ok": (String(localized: "Cuadra"), .green)
    case "diff": (String(localized: "Distinto"), .orange)
    case "missing": (String(localized: "Sin ingreso"), .red)
    default: (String(localized: "Aún no"), .secondary)
    }
  }
  var body: some View {
    if !list.isEmpty {
      VStack(alignment: .leading, spacing: 10) {
        SectionHeader(title: String(localized: "Nóminas y su ingreso"), hint: String(localized: "El líquido de cada nómina frente a lo que llegó al banco"))
        ForEach(Array(list.prefix(12).enumerated()), id: \.offset) { _, m in
          let (label, tint) = status(m["status"]?.string)
          let ym = "\(Int(m["year"]?.number ?? 0))-\(String(format: "%02d", Int(m["month"]?.number ?? 0)))"
          FlexStack {
            Text(monthTitle(ym))
            Spacer()
            MoneyText(minor: euros(m["net"])).foregroundStyle(.secondary)
            if let t = m["txn"], !t.isNull { MoneyText(minor: euros(t["amount"])) }
            Text(label).font(.footnote.weight(.medium)).foregroundStyle(tint)
          }
        }
      }
      .cardStyle()
    }
  }
}

#Preview("Análisis") {
  AnalisisView().environment(AppModel.preview())
}
