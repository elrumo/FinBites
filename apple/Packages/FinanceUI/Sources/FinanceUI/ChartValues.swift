import Charts
import SwiftUI

/// What a chart says at one bar or point: its month, year or name, and each series' value there, already formatted.
/// `open`: something to open there (its payslip, its month), which makes the pill a button.
public struct ChartValues {
  public struct Row { let color: Color?, label: String, value: String }
  let title: String
  let rows: [Row]
  let open: (() -> Void)?

  public init(_ title: String, _ rows: [(color: Color?, label: String, value: String)], open: (() -> Void)? = nil) {
    self.title = title
    self.rows = rows.map { Row(color: $0.color, label: $0.label, value: $0.value) }
    self.open = open
  }

  /// One series: its value alone.
  public init(_ title: String, value: String, open: (() -> Void)? = nil) { self.init(title, [(nil, "", value)], open: open) }
}

public extension View {
  /// Tapping the chart shows, in a pill at its top, the values of the bar or point nearest the finger, with a line down
  /// to it; tapping the same one again, or the pill, hides it (or opens it, with `open`). `bins`: each bar's or point's
  /// x, in the chart's own units. Replaces the chart's other overlay.
  func chartValues<X: Plottable & Equatable>(at bins: [X], _ values: @escaping (X) -> ChartValues?) -> some View {
    modifier(ChartTap(bins: bins, values: values))
  }

  /// Tapping a ring chart picks the part under the finger (`values`, in the chart's order); the same one again, or the
  /// hole, unpicks it.
  func sectorTap(_ values: [Double], picked: Binding<Int?>) -> some View {
    chartOverlay { proxy in
      GeometryReader { geo in
        if let frame = proxy.plotFrame {
          let r = geo[frame]
          Rectangle().fill(.clear).contentShape(.rect)
            .onTapGesture { p in
              let (dx, dy) = (p.x - r.midX, p.y - r.midY)
              // Swift Charts starts the ring at the top and goes clockwise.
              let angle = atan2(dx, -dy), share = (angle < 0 ? angle + 2 * .pi : angle) / (2 * .pi)
              let total = values.reduce(0, +)
              var sum = 0.0
              let i = (dx * dx + dy * dy).squareRoot() < min(r.width, r.height) / 2 * 0.55 ? nil : values.firstIndex { sum += $0; return sum >= share * total }
              withAnimation(.snappy(duration: 0.2)) { picked.wrappedValue = i == picked.wrappedValue ? nil : i }
            }
        }
      }
    }
  }
}

private struct ChartTap<X: Plottable & Equatable>: ViewModifier {
  let bins: [X]
  let values: (X) -> ChartValues?
  @State private var picked: X?
  @State private var size = CGSize.zero

  func body(content: Content) -> some View {
    content.chartOverlay { proxy in
      GeometryReader { geo in
        if let frame = proxy.plotFrame {
          let plot = geo[frame]
          Rectangle().fill(.clear).contentShape(.rect)
            .frame(width: plot.width, height: plot.height)
            .position(x: plot.midX, y: plot.midY)
            .onTapGesture { p in
              let at = { (x: X) in abs((proxy.position(forX: x) ?? .infinity) - (p.x - plot.minX)) }
              let near = bins.min { at($0) < at($1) }
              withAnimation(.snappy(duration: 0.2)) { picked = near == picked ? nil : near }
            }
          if let picked, bins.contains(picked), let x = proxy.position(forX: picked), let v = values(picked) {
            Rectangle().fill(.secondary.opacity(0.6))
              .frame(width: 1, height: max(0, plot.height - size.height))
              .position(x: plot.minX + x, y: plot.maxY - max(0, plot.height - size.height) / 2)
              .allowsHitTesting(false)
            ChartPill(v: v)
              .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
              .onTapGesture { if let open = v.open { open() } else { withAnimation(.snappy(duration: 0.2)) { self.picked = nil } } }
              .position(x: min(max(plot.minX + x, plot.minX + size.width / 2), plot.maxX - size.width / 2), y: plot.minY + size.height / 2)
          }
        }
      }
    }
  }
}

/// The values at a bar or point, on glass: what, and each series' value.
private struct ChartPill: View {
  let v: ChartValues
  @Environment(\.hideAmounts) private var hidden

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(spacing: 4) {
        Text(v.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        if v.open != nil { Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.tertiary) }
      }
      Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 2) {
        ForEach(Array(v.rows.enumerated()), id: \.offset) { _, r in
          GridRow {
            if let c = r.color { Circle().fill(c).frame(width: 7, height: 7) }
            if !r.label.isEmpty { Text(r.label).font(.caption).foregroundStyle(.secondary) }
            Text(r.value).font(.subheadline.weight(.semibold)).monospacedDigit().gridColumnAlignment(.trailing)
              .blur(radius: hidden ? 5 : 0)
          }
        }
      }
    }
    .lineLimit(1)
    .fixedSize()
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .glassEffect(.regular, in: .rect(cornerRadius: 12))
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(v.open != nil ? .isButton : [])
  }
}
