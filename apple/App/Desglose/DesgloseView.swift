import FinanceCore
import FinanceUI
import SwiftUI

/// Desglose (desglose.vue): shares, what the company pays, the gross split and every concept of the year.
struct DesgloseView: View {
  /// Pushed from Sueldo (iPhone) rather than a tab of its own.
  var embedded = false
  @Environment(AppModel.self) private var model
  /// Room for the split beside the concepts (the Mac, an iPad across).
  @State private var wide = false

  var body: some View {
    if embedded { content } else { NavigationStack { content } }
  }

  var content: some View {
    Group {
      if model.store.payslips.isEmpty {
        NoDataView()
      } else if let a = model.current {
        ScrollView {
          VStack(spacing: 20) {
            Stats(a: a)
            if wide {
              CardRow(spacing: 20, equalHeights: false) {
                Split(a: a).span(2)
                Concepts(year: a.year).span(3)
              }
            } else {
              Split(a: a)
              Concepts(year: a.year)
            }
          }
          .padding()
          .onGeometryChange(for: Bool.self) { $0.size.width >= 1000 } action: { wide = $0 }
          .pageColumn("desglose")
        }
        .background(Color.canvas)
      }
    }
    .dataScreen(String(localized: "Desglose"), subtitle: model.current.map { String(localized: "Lo que cobras en acciones, lo que paga tu empresa y cada concepto de \(String($0.year))") } ?? "")
  }
}

private struct Stats: View {
  let a: Annual
  @Environment(AppModel.self) private var model

  /// The year's ESPP or RSU at today's price, when there's a quote.
  func today(_ kind: Lot.Kind, _ fallback: String) -> String {
    let t = holding(model.lots.filter { $0.year == a.year && $0.kind == kind })
    return model.quote != nil && t.shares != 0 ? String(localized: "Hoy valen \(eur(t.value)) (\((t.pct >= 0 ? "+" : "") + pct(t.pct)))") : fallback
  }

  /// Four across, two or one: never three, which leaves one alone (an adaptive grid also left an empty column).
  @State private var across = 2

  var body: some View {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: across), spacing: 12) {
      StatCard(label: String(localized: "Acciones ESPP"), value: eur(a.espp), hint: today(.espp, String(localized: "Aportado desde la nómina")), icon: "chart-candlestick")
      StatCard(label: String(localized: "RSU devengadas"), value: eur(a.rsu), hint: today(.rsu, String(localized: "Bruto en especie, no acciones netas")), icon: "gem")
      StatCard(label: String(localized: "Cotiza la empresa"), value: eur(a.employerSS), hint: String(localized: "Lo paga aparte: no sale de tu sueldo"), icon: "building-2")
      StatCard(label: String(localized: "Plan de pensiones"), value: eur(a.pension), hint: String(localized: "Aportación de la empresa"), icon: "piggy-bank")
    }
    .onGeometryChange(for: Int.self) { $0.size.width >= 4 * 220 ? 4 : $0.size.width >= 2 * 160 ? 2 : 1 } action: { across = $0 }
  }
}

private struct Split: View {
  let a: Annual
  @AppStorage("chart.split") private var kind = ChartKind.pie
  var body: some View {
    let parts = Cat.allCases.map { ($0, jsRound(a.cats[$0])) }.filter { $0.1 > 0 }
    let total = sum(parts) { $0.1 }
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline) {
        SectionHeader(title: String(localized: "Reparto del bruto"), hint: String(localized: "Cada euro bruto de \(String(a.year)), por destino."))
        ChartKindMenu($kind, kinds: [.pie, .bar])
      }
      DonutChart(parts.map { (cat: $0.0, value: $0.1) }, total: a.gross, kind: kind).frame(height: 220)
      ForEach(parts, id: \.0) { c, v in
        LegendRow(color: c.color, label: c.localizedLabel, share: v / total * 100, value: v, format: eur0)
      }
    }
    .cardStyle()
  }
}

private struct Concepts: View {
  let year: Int
  @Environment(AppModel.self) private var model
  @State private var search = ""
  @State private var kind = Kind.all

  enum Kind: String, CaseIterable { case all = "Todos", earning = "Devengos", deduction = "Deducciones" }
  struct Row: Identifiable { var id: String { concept }; let concept, cat: String; var earning, deduction: Double; var months: Int }

  var rows: [Row] {
    var order: [String] = [], map: [String: Row] = [:]
    for p in model.list {
      for x in p.items {
        var r = map[x.concept] ?? Row(concept: x.concept, cat: x.deduction != 0 ? category(x).localizedLabel : String(localized: "Devengo"), earning: 0, deduction: 0, months: 0)
        if map[x.concept] == nil { order.append(x.concept) }
        r.earning += x.earning; r.deduction += x.deduction; r.months += 1
        map[x.concept] = r
      }
    }
    return stableSorted(order.map { map[$0]! }) { x, y in
      x.deduction != y.deduction ? x.deduction > y.deduction : x.earning > y.earning
    }
  }

  var body: some View {
    let q = search.trimmingCharacters(in: .whitespaces).lowercased()
    let shown = rows.filter { r in
      (kind == .all || (kind == .earning ? r.earning != 0 : r.deduction != 0))
        && (q.isEmpty || r.concept.lowercased().contains(q) || r.cat.lowercased().contains(q))
    }
    VStack(alignment: .leading, spacing: 12) {
      SectionHeader(title: String(localized: "Todos los conceptos de \(String(year))"), hint: String(localized: "Sumados entre todas tus nóminas del año."))
      HStack {
        Picker("Tipo de concepto", selection: $kind) { ForEach(Kind.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)).tag($0) } }
          .pickerStyle(.segmented).fixedSize()
        TextField("Buscar concepto", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 240)
      }
      if shown.isEmpty {
        Text("Ningún concepto coincide.").font(.subheadline).foregroundStyle(.secondary)
          .frame(maxWidth: .infinity).padding(.vertical, 24)
      }
      ForEach(shown) { r in
        HStack(alignment: .firstTextBaseline) {
          VStack(alignment: .leading, spacing: 2) {
            Text(r.concept).font(.subheadline.weight(.medium))
            Text(verbatim: "\(r.cat) · " + String(localized: "\(r.months) meses")).font(.caption).foregroundStyle(.secondary)
          }
          Spacer(minLength: 12)
          VStack(alignment: .trailing, spacing: 2) {
            if r.earning != 0 { AmountText(r.earning, format: { "+" + eur($0) }).font(.subheadline.weight(.medium)) }
            if r.deduction != 0 { AmountText(r.deduction, format: { "−" + eur($0) }).font(.subheadline).foregroundStyle(.secondary) }
          }
        }
        .accessibilityElement(children: .combine)
        Divider()
      }
    }
    .cardStyle()
  }
}
