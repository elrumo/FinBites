import Charts
import SwiftUI

/// How a chart draws its figures. Each chart offers the kinds that suit it (a pie only for parts of a whole) and
/// remembers the person's choice (`@AppStorage("chart.<name>")`).
public enum ChartKind: String, CaseIterable, Identifiable, Sendable {
  case bar, line, area, pie
  public var id: Self { self }
  public var title: LocalizedStringKey {
    switch self { case .bar: "Barras"; case .line: "Líneas"; case .area: "Área"; case .pie: "Circular" }
  }
  public var symbol: String {
    switch self { case .bar: "chart.bar.xaxis"; case .line: "chart.line.uptrend.xyaxis"; case .area: "chart.xyaxis.line"; case .pie: "chart.pie" }
  }
  /// Figures over time.
  public static let series: [ChartKind] = [.bar, .line, .area]
}

/// The button at a chart's top right, beside its title: a menu of the kinds it can be drawn as.
public struct ChartKindMenu: View {
  @Binding var kind: ChartKind
  let kinds: [ChartKind]
  public init(_ kind: Binding<ChartKind>, kinds: [ChartKind] = ChartKind.series) { _kind = kind; self.kinds = kinds }
  public var body: some View {
    Menu {
      Picker("Tipo de gráfico", selection: $kind) {
        ForEach(kinds) { Label($0.title, systemImage: $0.symbol).tag($0) }
      }
      .pickerStyle(.inline)
    } label: {
      Image(systemName: kind.symbol)
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(.rect)
    }
    .menuIndicator(.hidden)
    .buttonStyle(.borderless)
    .fixedSize()
    .help(Text("Tipo de gráfico"))
    .accessibilityLabel(Text("Tipo de gráfico"))
    .accessibilityValue(Text(kind.title))
  }
}

/// One figure as the chosen kind's mark: a bar, a point of a line or of an area. `series` keeps two lines (or areas)
/// drawn in one `ForEach` apart; `stacked` piles areas up (parts of a total) instead of overlapping them; `dots` marks
/// each point of a line, so one of a single point still shows.
public struct KindMark<X: Plottable, Y: Plottable>: ChartContent {
  let kind: ChartKind
  let x: PlottableValue<X>
  let y: PlottableValue<Y>
  let series: PlottableValue<String>?
  let stacked: Bool
  let dots: Bool

  public init(_ kind: ChartKind, x: PlottableValue<X>, y: PlottableValue<Y>, series: PlottableValue<String>? = nil, stacked: Bool = false, dots: Bool = true) {
    self.kind = kind; self.x = x; self.y = y; self.series = series; self.stacked = stacked; self.dots = dots
  }

  public var body: some ChartContent {
    switch kind {
    case .line:
      if let series {
        LineMark(x: x, y: y, series: series).interpolationMethod(.monotone).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
          .symbol(.circle).symbolSize(dots ? 30 : 0)
      } else {
        LineMark(x: x, y: y).interpolationMethod(.monotone).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
          .symbol(.circle).symbolSize(dots ? 30 : 0)
      }
    case .area:
      if let series {
        AreaMark(x: x, y: y, series: series, stacking: stacked ? .standard : .unstacked).interpolationMethod(.monotone).opacity(stacked ? 0.9 : 0.5)
      } else {
        AreaMark(x: x, y: y, stacking: stacked ? .standard : .unstacked).interpolationMethod(.monotone).opacity(0.5)
      }
    case .bar, .pie:
      BarMark(x: x, y: y)
    }
  }
}
