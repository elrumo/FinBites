import Charts
import FinanceCore
import SwiftUI

/// The gross split as one rounded bar (Resumen's hero).
public struct SplitBar: View {
  let parts: [(cat: Cat, value: Double)]
  public init(_ parts: [(cat: Cat, value: Double)]) { self.parts = parts }
  public var body: some View {
    let total = sum(parts) { $0.value }
    Chart(Array(parts.enumerated()), id: \.offset) { _, p in
      BarMark(x: .value("Importe", p.value), y: .value("Bruto", "Bruto"))
        .foregroundStyle(p.cat.color)
    }
    .chartXScale(domain: 0...max(total, 1))
    .chartXAxis(.hidden).chartYAxis(.hidden).chartLegend(.hidden)
    .frame(height: 14)
    .clipShape(.capsule)
    .accessibilityLabel("A dónde va tu bruto: \(parts.map { "\($0.cat.localizedLabel) \(pct($0.value / total * 100))" }.joined(separator: ", "))")
  }
}

/// Mes a mes: each payslip of the year, as where its gross went or as gross and net. Tapping a month shows its figures,
/// and those open its payslip.
public struct MonthlyChart: View {
  public enum Mode: String, CaseIterable, Identifiable, Sendable {
    case cats = "Reparto", net = "Bruto y líquido"
    public var id: Self { self }
  }
  let payslips: [Payslip]
  let mode: Mode
  let kind: ChartKind
  let open: (Payslip) -> Void
  @Environment(\.hideAmounts) private var hidden

  public init(_ payslips: [Payslip], mode: Mode, kind: ChartKind = .bar, open: @escaping (Payslip) -> Void) {
    self.payslips = payslips; self.mode = mode; self.kind = kind; self.open = open
  }

  struct Point: Identifiable { let id: Int; let x: String; let series: String; let value: Double }

  var labels: [String] { monthLabels(payslips).map(localizedMonth) }
  static var net: [String] { [String(localized: "Bruto"), String(localized: "Líquido")] }

  var points: [Point] {
    let labels = self.labels, net = Self.net
    var out: [Point] = []
    for (i, p) in payslips.enumerated() {
      switch mode {
      case .cats: let c = cats(p); for cat in Cat.allCases { out.append(Point(id: out.count, x: labels[i], series: cat.localizedLabel, value: c[cat])) }
      case .net: out += [Point(id: out.count, x: labels[i], series: net[0], value: p.gross), Point(id: out.count + 1, x: labels[i], series: net[1], value: p.net)]
      }
    }
    return out
  }

  public var body: some View {
    let labels = self.labels
    Chart(points) { pt in
      // Where the gross went piles up, as its bars do; gross and net overlap.
      KindMark(kind, x: .value("Mes", pt.x), y: .value("Importe", pt.value), series: .value("Serie", pt.series), stacked: mode == .cats)
        .foregroundStyle(by: .value("Serie", pt.series))
        .position(by: .value("Serie", mode == .net && kind == .bar ? pt.series : "todo"))
    }
    .chartForegroundStyleScale(domain: mode == .cats ? Cat.allCases.map(\.localizedLabel) : Self.net,
                               range: mode == .cats ? Cat.allCases.map(\.color) : [.chart2, .chart1])
    .chartXScale(domain: labels)
    .chartYAxis {
      AxisMarks { v in
        AxisGridLine()
        if !hidden, let d = v.as(Double.self) { AxisValueLabel(eur0(d)) }
      }
    }
    .chartValues(at: labels) { label in
      guard let i = labels.firstIndex(of: label) else { return nil }
      let p = payslips[i], c = cats(p)
      var rows: [(color: Color?, label: String, value: String)] = []
      if mode == .cats {
        for cat in Cat.allCases where c[cat] > 0 { rows.append((cat.color, cat.localizedLabel, eur(c[cat]))) }
      } else {
        rows = [(Color.chart2, Self.net[0], eur(p.gross)), (Color.chart1, Self.net[1], eur(p.net))]
      }
      return ChartValues(label, rows) { open(p) }
    }
    .accessibilityLabel("Nóminas, mes a mes")
  }
}

/// Evolución: the chosen figures per year (bars) or per month (lines) unless `kind` says, as they are or as change.
public struct TrendChart: View {
  let rows: [TrendRow]
  let metrics: [Metric]
  let months: Bool
  let compare: Compare
  let kind: ChartKind?
  let open: (String) -> Void
  @Environment(\.hideAmounts) private var hidden

  public init(rows: [TrendRow], metrics: [Metric], months: Bool, compare: Compare, kind: ChartKind? = nil, open: @escaping (String) -> Void = { _ in }) {
    self.rows = rows; self.metrics = metrics; self.months = months; self.compare = compare; self.kind = kind; self.open = open
  }

  struct Point: Identifiable { let id: Int; let x: String; let metric: Metric; let value: Double }

  public var body: some View {
    let shown = Metric.allCases.filter(metrics.contains)
    let points = rows.flatMap { r in shown.map { (localizedMonth(r.x), $0, r[$0]) } }.enumerated()
      .compactMap { i, p in p.2.isFinite ? Point(id: i, x: p.0, metric: p.1, value: p.2) : nil }
    let kind = kind ?? (months ? .line : .bar)
    Chart(points) { pt in
      KindMark(kind, x: .value("Periodo", pt.x), y: .value("Valor", pt.value), series: .value("Cifra", pt.metric.localizedLabel))
        .foregroundStyle(by: .value("Cifra", pt.metric.localizedLabel))
        .position(by: .value("Cifra", kind == .bar ? pt.metric.localizedLabel : ""))
    }
    .chartForegroundStyleScale(domain: shown.map(\.localizedLabel), range: shown.map(\.color))
    .chartXScale(domain: rows.map { localizedMonth($0.x) })
    .chartLegend(.hidden)
    .chartYAxis {
      AxisMarks { v in
        AxisGridLine()
        if let d = v.as(Double.self), !(hidden && compare == .value) {
          AxisValueLabel(compare == .value ? eur0(d) : signedChange(d, "%"))
        }
      }
    }
    .chartValues(at: rows.map { localizedMonth($0.x) }) { x in values(x, shown) }
    .accessibilityLabel("Evolución de \(shown.map(\.localizedLabel).joined(separator: ", "))")
  }

  /// A period's figures, for its pill; a month's open it.
  func values(_ x: String, _ shown: [Metric]) -> ChartValues? {
    guard let r = rows.first(where: { localizedMonth($0.x) == x }) else { return nil }
    var out: [(color: Color?, label: String, value: String)] = []
    for m in shown where r[m].isFinite {
      out.append((m.color, m.localizedLabel, compare == .value ? eur(r[m]) : signedChange(r[m], "%")))
    }
    return ChartValues(x, out, open: months ? r.id.map { id in { open(id) } } : nil)
  }
}

/// "Tipo de retención": IRPF retenido over gross, and the rate printed on the payslips.
public struct RateChart: View {
  let rows: [TrendRow]
  let months: Bool
  let compare: Compare
  let kind: ChartKind?
  public init(rows: [TrendRow], months: Bool, compare: Compare, kind: ChartKind? = nil) {
    self.rows = rows; self.months = months; self.compare = compare; self.kind = kind
  }

  struct Point: Identifiable { let id: Int; let x: String; let series: String; let value: Double }

  public var body: some View {
    let series = [String(localized: "Retenido sobre bruto"), String(localized: "Tipo en la nómina")]
    let points = rows.flatMap { r in [(localizedMonth(r.x), series[0], r.rate), (localizedMonth(r.x), series[1], r.printed)] }.enumerated()
      .compactMap { i, p in p.2.isFinite ? Point(id: i, x: p.0, series: p.1, value: p.2) : nil }
    let kind = kind ?? (months ? .line : .bar)
    Chart(points) { pt in
      KindMark(kind, x: .value("Periodo", pt.x), y: .value("Tipo", pt.value), series: .value("Serie", pt.series))
        .foregroundStyle(by: .value("Serie", pt.series)).position(by: .value("Serie", kind == .bar ? pt.series : ""))
    }
    .chartForegroundStyleScale(domain: series, range: [Color.chart2, Color.secondary])
    .chartXScale(domain: rows.map { localizedMonth($0.x) })
    .chartYAxis {
      AxisMarks { v in
        AxisGridLine()
        if let d = v.as(Double.self) { AxisValueLabel(compare == .value ? pct(d) : signedChange(d, "p.p.")) }
      }
    }
    .chartValues(at: rows.map { localizedMonth($0.x) }) { x in
      guard let r = rows.first(where: { localizedMonth($0.x) == x }) else { return nil }
      var out: [(color: Color?, label: String, value: String)] = []
      for (s, c, v) in [(series[0], Color.chart2, r.rate), (series[1], Color.secondary, r.printed)] where v.isFinite {
        out.append((c, s, compare == .value ? pct(v) : signedChange(v, "p.p.")))
      }
      return ChartValues(x, out)
    }
    .accessibilityLabel("Tipo de retención")
  }
}

/// `+5,2 %` / `-0,3 p.p.`: a change, one decimal (TrendChart.vue's `signed`).
public func signedChange(_ v: Double, _ unit: String) -> String { "\(v > 0 ? "+" : "")\(es(v, 1)) \(unit)" }

/// "Ene 24" → "Gen 24": FinanceCore's month on a chart axis in the person's language ("Ene"… are in the app's
/// catalog); a year stays as it is.
func localizedMonth(_ x: String) -> String {
  let m = String(x.prefix(3))
  guard x.count == 3 || x.dropFirst(3).first == " ", MONTHS.contains(where: { $0.hasPrefix(m) }) else { return x }
  return String(localized: String.LocalizationValue(m)) + x.dropFirst(3)
}

/// A donut of the gross split, with the total in the middle (Desglose); a part tapped says its own in the middle. Or,
/// as `.bar`, a bar a part.
public struct DonutChart: View {
  let parts: [(cat: Cat, value: Double)]
  let total: Double
  let kind: ChartKind
  @State private var picked: Int?
  public init(_ parts: [(cat: Cat, value: Double)], total: Double, kind: ChartKind = .pie) { self.parts = parts; self.total = total; self.kind = kind }
  public var body: some View {
    Group {
      if kind == .bar {
        Chart(Array(parts.enumerated()), id: \.offset) { _, p in
          BarMark(x: .value("Importe", p.value), y: .value("Destino", p.cat.localizedLabel))
            .foregroundStyle(p.cat.color)
            .cornerRadius(3)
        }
        .chartXAxis(.hidden)
      } else {
        donut
      }
    }
    .accessibilityLabel("Reparto del bruto: \(parts.map { "\($0.cat.localizedLabel) \(eur0($0.value))" }.joined(separator: ", "))")
  }

  var donut: some View {
    let part = picked.flatMap { parts.indices.contains($0) ? parts[$0] : nil }
    return Chart(Array(parts.enumerated()), id: \.offset) { i, p in
      SectorMark(angle: .value("Importe", p.value), innerRadius: .ratio(0.62), angularInset: 1)
        .foregroundStyle(p.cat.color)
        .opacity(picked == nil || picked == i ? 1 : 0.35)
        .cornerRadius(3)
    }
    .chartBackground { proxy in
      GeometryReader { geo in
        if let frame = proxy.plotFrame {
          VStack(spacing: 2) {
            Text(part?.cat.localizedLabel ?? String(localized: "Bruto")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            AmountText(part?.value ?? total, format: eur0).font(.headline)
          }
          .frame(maxWidth: geo[frame].width * 0.55)
          .position(x: geo[frame].midX, y: geo[frame].midY)
        }
      }
    }
    .sectorTap(parts.map(\.value), picked: $picked)
  }
}

/// A legend row: colour dot, name, % and amount.
public struct LegendRow: View {
  let color: Color, label: String, detail: String?, share: Double, value: Double, format: (Double) -> String
  /// `detail`: a smaller line under the label (a private amount).
  public init(color: Color, label: String, detail: String? = nil, share: Double, value: Double, format: @escaping (Double) -> String = eur) {
    self.color = color; self.label = label; self.detail = detail; self.share = share; self.value = value; self.format = format
  }
  public var body: some View {
    HStack(spacing: 10) {
      Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 0) {
        Text(label).lineLimit(1)
        if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(2).privateAmount() }
      }
      Spacer(minLength: 8)
      Text(pct(share)).font(.caption).foregroundStyle(.secondary).monospacedDigit().privateAmount()
      AmountText(value, format: format).fontWeight(.medium)
    }
    .font(.subheadline)
  }
}
