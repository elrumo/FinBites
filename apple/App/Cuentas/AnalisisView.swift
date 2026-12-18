import Charts
import FinanceCore
import FinanceData
import FinanceUI
import SwiftUI

/// Análisis (analisis.vue): where the money goes in a period, worked out by the server (`GET /api/analysis`) with the
/// categories, rules and payslips it has. Every figure opens what it's made of; payees open their page. On the
/// device there's no such analysis yet: it says a server does it.
struct AnalisisView: View {
  var embedded = false
  @Environment(AppModel.self) private var model
  @State private var period = "12m"
  @State private var items: AnalysisItemsSheet?
  @State private var filing = false
  @State private var searching = false
  @State private var found: WebFoundSheet?

  var body: some View {
    if embedded { content } else { NavigationStack { content } }
  }

  var periods: [(String, String)] {
    let now = Date.now
    let year = Calendar.current.component(.year, from: now)
    var out = [("12m", String(localized: "Últimos 12 meses")), ("all", String(localized: "Todos los datos")), (String(year), String(year)), (String(year - 1), String(year - 1))]
    for i in 0..<12 {
      let d = Calendar.current.date(byAdding: .month, value: -i, to: now)!
      let ym = String(isoString(d).prefix(7))
      out.append((ym, monthTitle(ym)))
    }
    return out
  }

  var periodPicker: some View {
    Picker("Periodo", selection: $period) { ForEach(periods, id: \.0) { Text($0.1).tag($0.0) } }.pickerStyle(.menu)
  }

  func open(_ bucket: String?, category: String? = nil, _ title: String) {
    items = AnalysisItemsSheet(period: period, bucket: bucket, category: category, title: title)
  }

  var content: some View {
    Group {
      if model.store is ServerStore {
        LiveJSON(path: "/api/analysis?period=\(period)") { a, reload in
          ScrollView {
            VStack(spacing: 20) {
              #if os(macOS)
              // In the page: the Mac's window keeps the same toolbar on every section.
              HStack { Spacer(); periodPicker.fixedSize() }
              #endif
              Summary(s: a["summary"], open: open)
              Insights(list: a["insights"]?.array ?? [])
              MonthsChart(months: a["months"]?.array ?? [])
              Categories(list: a["summary"]?["categories"]?.array ?? []) { id in open("spending", category: id, model.categoryName(id == "-" ? nil : id)) }
              Payees(title: String(localized: "Dónde más gastas"), hint: nil, list: a["summary"]?["merchants"]?.array ?? [])
              Payees(title: String(localized: "Entre tus cuentas"), hint: String(localized: "A tus otras cuentas, a ti o a tus tarjetas: no es gasto ni ingreso"),
                     list: a["summary"]?["moves"]?.array ?? [])
              Recurring(list: a["recurring"]?.array ?? [])
              PayMatches(list: a["pay"]?["matches"]?.array ?? [])
              if let n = a["uncategorised"]?.number, n > 0 {
                HStack(alignment: .top) {
                  Label("\(Int(n)) gastos sin categoría: dales una en Movimientos.", systemImage: "circle.dashed")
                    .font(.footnote).foregroundStyle(.secondary)
                  Spacer()
                  if a["ai"]?.bool == true {
                    Button { Task { await categorise(reload) } } label: {
                      if searching {
                        Label { Text("Buscando en la web…") } icon: { ProgressView().controlSize(.small) }
                      } else if filing { ProgressView().controlSize(.small) } else { Label("Clasificar con IA", systemImage: "sparkles") }
                    }
                    .buttonStyle(.bordered).disabled(filing)
                  }
                }
                .cardStyle()
              }
            }
            .padding()
            .pageColumn("analisis")
          }
          .background(Color.canvas)
          .refreshable { await reload() }
        }
      } else {
        NeedsServerView(what: String(localized: "El análisis lo hace tu servidor"))
      }
    }
    .sectionTitle("Análisis", subtitle: periods.first { $0.0 == period }?.1 ?? "")
    #if os(iOS)
    .toolbar { ToolbarItem(placement: .primaryAction) { periodPicker } }
    #endif
    .accountButton()
    .sectionTask {
      if model.due("categories") { await model.loadCategories() }
      if model.due("profiles") { await model.loadProfiles() }
    }
    .sheet(item: $items) { $0 }
    .sheet(item: $found) { $0 }
  }

  /// «Clasificar con IA»: the server's AI files what nobody filed and looks the rest up on the web (when the server has
  /// a search model; lookup.post.ts), then the rules run again. What the web found shows in a sheet.
  func categorise(_ reload: () async -> Void) async {
    guard let s = model.server else { return }
    filing = true
    defer { filing = false; searching = false }
    do {
      _ = try await s.web("POST", "/api/transactions/categorise", json: ["ai": true])
      searching = true
      let w = try await s.web("POST", "/api/transactions/lookup", json: [:])
      if let list = w["found"]?.array, !list.isEmpty {
        await model.loadProfiles()
        found = WebFoundSheet(list: list)
      } else if w["web"]?.bool == true {
        model.toast = Toast(text: String(localized: "La web no aclaró ningún comercio más"))
      }
      await reload()
    } catch {
      model.toast = Toast(text: error.localizedDescription, isError: true)
    }
  }
}

/// A minor-unit euro figure from the analysis.
private func euros(_ v: JSONValue?) -> Int { Int(v?.number ?? 0) }

/// The period's result, then each figure as a card that opens its movements.
private struct Summary: View {
  let s: JSONValue?
  let open: (String?, String?, String) -> Void

  var body: some View {
    let income = euros(s?["income"]), spending = euros(s?["spending"]), saving = euros(s?["saving"])
    VStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 10) {
        Text("Te ha sobrado").font(.subheadline).foregroundStyle(.secondary)
        MoneyText(minor: income - spending - saving, signed: true).font(.system(.largeTitle, design: .rounded).bold()).moneyTone(income - spending - saving)
        if income > 0 {
          GeometryReader { g in
            HStack(spacing: 2) {
              Rectangle().fill(Color.accentColor).frame(width: g.size.width * min(1, Double(spending) / Double(income)))
              Rectangle().fill(Color.blue.opacity(0.6)).frame(width: g.size.width * min(1, Double(saving) / Double(income)))
              Rectangle().fill(Color.green.opacity(0.35))
            }
          }
          .frame(height: 8).clipShape(.capsule).privateAmount()
          Text("De cada 100 € que entran, \(pctOf(spending, income)) se gastan y \(pctOf(saving, income)) se ahorran o invierten.")
            .font(.caption).foregroundStyle(.secondary).privateAmount()
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .cardStyle()
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12) {
        tile("Ingresos", "income", income, "arrow.down.left", .green)
        tile("Gastos", "spending", spending, "arrow.up.right", .primary)
        tile("Ahorro e inversión", "saving", saving, "banknote", .blue)
        tile("Gastos fijos", "fixed", euros(s?["fixed"]), "repeat", .secondary)
        tile("Entre tus cuentas", "moved", euros(s?["moved"]), "arrow.left.arrow.right", .secondary)
      }
    }
  }

  func pctOf(_ a: Int, _ b: Int) -> String { b > 0 ? esNumber((Double(a) / Double(b) * 100).rounded(), min: 0, max: 0) : "0" }

  func tile(_ label: LocalizedStringResource, _ bucket: String, _ minor: Int, _ icon: String, _ tint: Color) -> some View {
    Button { open(bucket, nil, String(localized: label)) } label: {
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Label { Text(label) } icon: { Image(systemName: icon) }.font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
          Spacer(minLength: 0)
          Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        MoneyText(minor: minor).font(.title2.bold()).foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.6)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .cardStyle()
  }
}

/// The server's insights: a Spanish template and its values (`{amount}` comes formatted; a period, a day or a
/// category comes raw and is worded here).
private struct Insights: View {
  let list: [JSONValue]
  @Environment(AppModel.self) private var model

  static func text(_ i: JSONValue, name: (String) -> String = { category($0).map { loc($0.label) } ?? $0 }) -> String {
    var s = loc(i["text"]?.string ?? "")
    for (k, v) in i["params"]?.object ?? JSONObject() {
      let raw = v.string ?? v.number.map { esNumber($0, min: 0, max: 2) } ?? ""
      let shown = switch k {
      case "period": monthTitle(raw)
      case "date": shortDay(raw)
      case "category": name(raw)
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
            Text(Self.text(i) { model.categoryName($0) }).font(.subheadline).privateAmount()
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
  @AppStorage("chart.analysis") private var kind = ChartKind.bar
  var body: some View {
    if months.count > 1 {
      // A label every 1, 2, 3 or 6 months, so 24 (or every month there is) never overlap; the year when it spans more than one.
      let step = months.count <= 8 ? 1 : months.count <= 16 ? 2 : months.count <= 36 ? 3 : 6
      VStack(alignment: .leading, spacing: 8) {
        HStack(alignment: .firstTextBaseline) {
          SectionHeader(title: String(localized: "Mes a mes"), hint: String(localized: "Lo que entra y lo que sale cada mes"))
          ChartKindMenu($kind)
        }
        Chart {
          ForEach(Array(months.enumerated()), id: \.offset) { _, m in
            let month = midMonth(m["month"]?.string ?? "")
            KindMark(kind, x: .value("Mes", month, unit: .month), y: .value("Importe", Double(euros(m["income"])) / 100), series: .value("Tipo", String(localized: "Ingresos")))
              .foregroundStyle(by: .value("Tipo", String(localized: "Ingresos")))
              .position(by: .value("Tipo", kind == .bar ? String(localized: "Ingresos") : ""))
            KindMark(kind, x: .value("Mes", month, unit: .month), y: .value("Importe", Double(euros(m["spending"])) / 100), series: .value("Tipo", String(localized: "Gastos")))
              .foregroundStyle(by: .value("Tipo", String(localized: "Gastos")))
              .position(by: .value("Tipo", kind == .bar ? String(localized: "Gastos") : ""))
          }
        }
        .chartForegroundStyleScale([String(localized: "Ingresos"): Color.green, String(localized: "Gastos"): Color.accentColor])
        .chartXAxis {
          AxisMarks(values: .stride(by: .month, count: step)) { _ in
            AxisGridLine()
            AxisValueLabel(format: months.count > 12 ? .dateTime.month(.abbreviated).year(.twoDigits) : .dateTime.month(.abbreviated), centered: true)
          }
        }
        .chartValues(at: months.map { midMonth($0["month"]?.string ?? "") }) { d in
          months.first { midMonth($0["month"]?.string ?? "") == d }.map { m in
            ChartValues(monthTitle(m["month"]?.string ?? "").capitalized, [(Color.green, String(localized: "Ingresos"), fmtMoney(euros(m["income"]))),
                                                                          (Color.accentColor, String(localized: "Gastos"), fmtMoney(euros(m["spending"])))])
          }
        }
        .chartLegend(position: .top, alignment: .leading)
        .frame(height: 220)
        .privateAmount()
      }
      .cardStyle()
    }
  }
}

private struct Categories: View {
  let list: [JSONValue]
  let open: (String) -> Void
  @Environment(AppModel.self) private var model
  var body: some View {
    if !list.isEmpty {
      let total = max(list.reduce(0) { $0 + euros($1["amount"]) }, 1)
      VStack(alignment: .leading, spacing: 4) {
        SectionHeader(title: String(localized: "A dónde va"), hint: String(localized: "Gastos por categoría: toca una para ver sus movimientos"))
        ForEach(Array(list.enumerated()), id: \.offset) { _, c in
          let id = c["id"]?.string ?? "-"
          let cat = model.category(id)
          let amount = euros(c["amount"])
          Button { open(id) } label: {
            VStack(alignment: .leading, spacing: 6) {
              HStack {
                IconBadge(lucide: cat?.icon ?? "circle-dashed", tint: cat == nil ? .secondary : .accentColor)
                VStack(alignment: .leading, spacing: 0) {
                  Text(model.categoryName(id == "-" ? nil : id))
                  Text("\(Int(c["count"]?.number ?? 0)) movimientos · \(esNumber((Double(amount) / Double(total) * 100).rounded(), min: 0, max: 0)) %")
                    .font(.caption).foregroundStyle(.secondary).privateAmount()
                }
                Spacer()
                MoneyText(minor: amount).font(.body.weight(.semibold))
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
              }
              ProgressView(value: Double(amount), total: Double(total)).tint(.accentColor).privateAmount()
            }
            .padding(.vertical, 6)
            .contentShape(.rect)
          }
          .buttonStyle(.plain)
        }
      }
      .cardStyle()
    }
  }
}

/// Payees with what went to them (where the money goes most, or «Entre tus cuentas»), each opening its page.
private struct Payees: View {
  let title: String
  let hint: String?
  let list: [JSONValue]
  @Environment(AppModel.self) private var model
  var body: some View {
    if !list.isEmpty {
      VStack(alignment: .leading, spacing: 4) {
        SectionHeader(title: title, hint: hint)
        ForEach(Array(list.prefix(10).enumerated()), id: \.offset) { _, m in
          NavigationLink { PayeeView(key: m["key"]?.string ?? "") } label: {
            HStack {
              VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: model.payeeName(key: m["key"]?.string ?? "", m["payee"]?.string ?? "")).lineLimit(1)
                Text("\(Int(m["count"]?.number ?? 0)) pagos").font(.footnote).foregroundStyle(.secondary)
              }
              Spacer()
              MoneyText(minor: euros(m["amount"]))
              Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 6)
            .contentShape(.rect)
          }
          .buttonStyle(.plain)
        }
      }
      .cardStyle()
    }
  }
}

/// The payees the AI didn't know, as the web found them (analisis.vue «Encontrado en la web»): who they are and where
/// they were filed, each opening its page.
private struct WebFoundSheet: View, @MainActor Identifiable {
  let list: [JSONValue]
  let id = UUID()
  @Environment(\.dismiss) private var dismiss
  @Environment(AppModel.self) private var model

  var body: some View {
    NavigationStack {
      List {
        Section {
          ForEach(Array(list.enumerated()), id: \.offset) { _, f in
            let key = f["key"]?.string ?? ""
            let category = f["category"]?.string
            NavigationLink { PayeeView(key: key) } label: {
              HStack(spacing: 12) {
                PayeeAvatar(key: key, icon: "store", domain: f["profile"]?["domain"]?.string)
                VStack(alignment: .leading, spacing: 2) {
                  Text(verbatim: f["profile"]?["name"]?.string ?? key).fontWeight(.medium).lineLimit(1)
                  if let about = f["about"]?.string, !about.isEmpty {
                    Text(verbatim: about).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                  }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                  Text(model.categoryName(category)).foregroundStyle(category == nil ? .secondary : .primary)
                  if let n = f["count"]?.number, n > 0 {
                    Text("\(Int(n)) movimientos").font(.caption).foregroundStyle(.secondary)
                  }
                }
              }
            }
          }
        } header: {
          Text("Los comercios que la IA no conocía, y dónde los ha clasificado.")
        }
      }
      .navigationTitle("Encontrado en la web")
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } } }
    }
    .macSheet(width: 520, height: 640)
  }
}

private struct Recurring: View {
  let list: [JSONValue]
  func every(_ e: String?) -> String {
    switch e { case "week": String(localized: "cada semana"); case "quarter": String(localized: "cada trimestre"); case "year": String(localized: "cada año"); default: String(localized: "cada mes") }
  }
  @Environment(AppModel.self) private var model
  var body: some View {
    if !list.isEmpty {
      VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .firstTextBaseline) {
          SectionHeader(title: String(localized: "Cargos periódicos"), hint: String(localized: "Suscripciones, recibos y cuotas"))
          Spacer()
          NavigationLink { RecurringView() } label: { Text("Ver todos") }.font(.subheadline)
        }
        ForEach(Array(list.enumerated()), id: \.offset) { _, r in
          NavigationLink { PayeeView(key: r["key"]?.string ?? "") } label: {
            HStack {
              VStack(alignment: .leading) {
                Text(verbatim: model.payeeName(key: r["key"]?.string ?? "", r["payee"]?.string ?? "")).lineLimit(1)
                Text("\(every(r["every"]?.string)) · próximo \(shortDay(r["next"]?.string ?? ""))").font(.footnote).foregroundStyle(.secondary)
              }
              Spacer()
              MoneyText(minor: abs(euros(r["amount"])))
              Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
          }
          .buttonStyle(.plain)
        }
      }
      .cardStyle()
    }
  }
}

/// A PayMatch's status (shared/utils/analysis.ts), as Análisis and the payslip say it.
func payStatus(_ s: String?) -> (String, Color) {
  switch s {
  case "ok": (String(localized: "Cuadra"), .green)
  case "diff": (String(localized: "Distinto"), .orange)
  case "missing": (String(localized: "Sin ingreso"), .red)
  default: (String(localized: "Aún no"), .secondary)
  }
}

/// Each payslip's net against the deposit that paid it; each opens its payslip, where the deposit can be picked by hand.
private struct PayMatches: View {
  let list: [JSONValue]
  @Environment(AppModel.self) private var model
  var body: some View {
    if !list.isEmpty {
      VStack(alignment: .leading, spacing: 10) {
        SectionHeader(title: String(localized: "Nóminas y su ingreso"), hint: String(localized: "El líquido de cada nómina frente a lo que llegó al banco"))
        ForEach(Array(list.prefix(12).enumerated()), id: \.offset) { _, m in
          let (label, tint) = payStatus(m["status"]?.string)
          let ym = "\(Int(m["year"]?.number ?? 0))-\(String(format: "%02d", Int(m["month"]?.number ?? 0)))"
          let id = m["payslips"]?.array?.first?.string
          let p = model.store.payslips.first(where: { $0.id == id })
          let row = FlexStack {
            Text(monthTitle(ym))
            Spacer()
            MoneyText(minor: euros(m["net"])).foregroundStyle(.secondary)
            if let t = m["txn"], !t.isNull { MoneyText(minor: euros(t["amount"])) }
            Text(label).font(.footnote.weight(.medium)).foregroundStyle(tint)
            if p != nil { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary) }
          }
          if let p {
            NavigationLink { PayslipDetail(p: p) } label: { row.contentShape(.rect) }.buttonStyle(.plain)
          } else {
            row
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
