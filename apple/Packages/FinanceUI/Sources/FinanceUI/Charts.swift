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

/// Mes a mes: each payslip of the year, as where its gross went or as gross and net. Tapping a month opens its payslip.
public struct MonthlyChart: View {
  public enum Mode: String, CaseIterable, Identifiable, Sendable {
    case cats = "Reparto", net = "Bruto y líquido"
    public var id: Self { self }
  }
  let payslips: [Payslip]
  let mode: Mode
  let open: (Payslip) -> Void
  @Environment(\.hideAmounts) private var hidden

  public init(_ payslips: [Payslip], mode: Mode, open: @escaping (Payslip) -> Void) {
    self.payslips = payslips; self.mode = mode; self.open = open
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
      BarMark(x: .value("Mes", pt.x), y: .value("Importe", pt.value))
        .foregroundStyle(by: .value("Serie", pt.series))
        .position(by: .value("Serie", mode == .net ? pt.series : "todo"))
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
    .chartOverlay { proxy in
      GeometryReader { geo in
        Rectangle().fill(.clear).contentShape(.rect)
          .onTapGesture { location in
            guard let frame = proxy.plotFrame else { return }
            let x = location.x - geo[frame].origin.x
            if let label: String = proxy.value(atX: x), let i = labels.firstIndex(of: label) { open(payslips[i]) }
          }
      }
    }
    .accessibilityLabel("Nóminas, mes a mes")
  }
}

/// Evolución: the chosen figures per year (bars) or per month (lines), as they are or as change.
public struct TrendChart: View {
  let rows: [TrendRow]
  let metrics: [Metric]
  let months: Bool
  let compare: Compare
  let open: (String) -> Void
  @Environment(\.hideAmounts) private var hidden

  public init(rows: [TrendRow], metrics: [Metric], months: Bool, compare: Compare, open: @escaping (String) -> Void = { _ in }) {
    self.rows = rows; self.metrics = metrics; self.months = months; self.compare = compare; self.open = open
  }

  struct Point: Identifiable { let id: Int; let x: String; let metric: Metric; let value: Double }

  public var body: some View {
    let shown = Metric.allCases.filter(metrics.contains)
    let points = rows.flatMap { r in shown.map { (localizedMonth(r.x), $0, r[$0]) } }.enumerated()
      .compactMap { i, p in p.2.isFinite ? Point(id: i, x: p.0, metric: p.1, value: p.2) : nil }
    Chart(points) { pt in
      if months {
        LineMark(x: .value("Periodo", pt.x), y: .value("Valor", pt.value))
          .foregroundStyle(by: .value("Cifra", pt.metric.localizedLabel))
          .interpolationMethod(.monotone)
      } else {
        BarMark(x: .value("Periodo", pt.x), y: .value("Valor", pt.value))
          .foregroundStyle(by: .value("Cifra", pt.metric.localizedLabel))
          .position(by: .value("Cifra", pt.metric.localizedLabel))
      }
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
    .chartOverlay { proxy in tapOverlay(proxy) }
    .accessibilityLabel("Evolución de \(shown.map(\.localizedLabel).joined(separator: ", "))")
  }

  @ViewBuilder func tapOverlay(_ proxy: ChartProxy) -> some View {
    GeometryReader { geo in
      Rectangle().fill(.clear).contentShape(.rect)
        .onTapGesture { location in
          guard months, let frame = proxy.plotFrame else { return }
          if let x: String = proxy.value(atX: location.x - geo[frame].origin.x), let id = rows.first(where: { localizedMonth($0.x) == x })?.id { open(id) }
        }
    }
  }
}

/// "Tipo de retención": IRPF retenido over gross, and the rate printed on the payslips.
public struct RateChart: View {
  let rows: [TrendRow]
  let months: Bool
  let compare: Compare
  public init(rows: [TrendRow], months: Bool, compare: Compare) { self.rows = rows; self.months = months; self.compare = compare }

  struct Point: Identifiable { let id: Int; let x: String; let series: String; let value: Double }

  public var body: some View {
    let series = [String(localized: "Retenido sobre bruto"), String(localized: "Tipo en la nómina")]
    let points = rows.flatMap { r in [(localizedMonth(r.x), series[0], r.rate), (localizedMonth(r.x), series[1], r.printed)] }.enumerated()
      .compactMap { i, p in p.2.isFinite ? Point(id: i, x: p.0, series: p.1, value: p.2) : nil }
    Chart(points) { pt in
      if months {
        LineMark(x: .value("Periodo", pt.x), y: .value("Tipo", pt.value)).foregroundStyle(by: .value("Serie", pt.series))
      } else {
        BarMark(x: .value("Periodo", pt.x), y: .value("Tipo", pt.value))
          .foregroundStyle(by: .value("Serie", pt.series)).position(by: .value("Serie", pt.series))
      }
    }
    .chartForegroundStyleScale(domain: series, range: [Color.chart2, Color.secondary])
    .chartXScale(domain: rows.map { localizedMonth($0.x) })
    .chartYAxis {
      AxisMarks { v in
        AxisGridLine()
        if let d = v.as(Double.self) { AxisValueLabel(compare == .value ? pct(d) : signedChange(d, "p.p.")) }
      }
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

/// A donut of the gross split, with the total in the middle (Desglose).
public struct DonutChart: View {
  let parts: [(cat: Cat, value: Double)]
  let total: Double
  public init(_ parts: [(cat: Cat, value: Double)], total: Double) { self.parts = parts; self.total = total }
  public var body: some View {
    Chart(Array(parts.enumerated()), id: \.offset) { _, p in
      SectorMark(angle: .value("Importe", p.value), innerRadius: .ratio(0.62), angularInset: 1)
        .foregroundStyle(p.cat.color)
        .cornerRadius(3)
    }
    .chartBackground { proxy in
      GeometryReader { geo in
        if let frame = proxy.plotFrame {
          VStack(spacing: 2) {
            Text("Bruto").font(.caption).foregroundStyle(.secondary)
            AmountText(total, format: eur0).font(.headline)
          }
          .position(x: geo[frame].midX, y: geo[frame].midY)
        }
      }
    }
    .accessibilityLabel("Reparto del bruto: \(parts.map { "\($0.cat.localizedLabel) \(eur0($0.value))" }.joined(separator: ", "))")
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
