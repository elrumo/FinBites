import FinanceCore
import SwiftUI
import WidgetKit

/// The figures the app last wrote; the app reloads the timelines when they change.
struct Provider: TimelineProvider {
  struct Entry: TimelineEntry { var date = Date.now; var s: Snapshot? }
  static let sample = Snapshot(period: String(localized: "Noviembre 2026"), lastID: "", net: 2724.59, previousNet: 2701.13,
                               years: [.init(year: 2026, count: 11, gross: 43266.13, net: 29970.54, refund: 180.72)])

  func placeholder(in context: Context) -> Entry { Entry(s: Self.sample) }
  func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
    completion(Entry(s: context.isPreview ? Snapshot.load() ?? Self.sample : Snapshot.load()))
  }
  func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
    completion(Timeline(entries: [Entry(s: Snapshot.load())], policy: .never))
  }
}

@main
struct FinBitesWidgets: WidgetBundle {
  var body: some SwiftUI.Widget {
    NetWidget()
    RentaWidget()
    YearWidget()
  }
}

private let families: [WidgetFamily] = {
  #if os(iOS)
  [.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline]
  #else
  [.systemSmall, .systemMedium]
  #endif
}()

struct NetWidget: SwiftUI.Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "net", provider: Provider()) { e in
      Card(e.s) { s in
        Figure(label: String(localized: "Líquido · \(s.period)"), amount: s.net,
               detail: s.previousNet.map { p -> String? in
                 guard p != 0 else { return nil }
                 let change = "\(s.net >= p ? "↑" : "↓") \(pct(abs(s.net / p - 1) * 100))"
                 return String(localized: "\(change) vs el mes anterior")
               } ?? nil)
      }
    }
    .configurationDisplayName("Líquido del mes")
    .description("Lo que cobraste en tu última nómina.")
    .supportedFamilies(families)
  }
}

struct RentaWidget: SwiftUI.Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "renta", provider: Provider()) { e in
      Card(e.s) { s in
        if let y = s.years.first {
          Figure(label: y.refund >= 0 ? String(localized: "Renta \(String(y.year)) · a devolver") : String(localized: "Renta \(String(y.year)) · a pagar"),
                 amount: abs(y.refund), detail: String(localized: "Estimada con \(y.count) nóminas"), tint: y.refund >= 0 ? .green : .red)
        }
      }
    }
    .configurationDisplayName("Renta estimada")
    .description("Lo que te devolverán o pagarás en la renta de este año.")
    .supportedFamilies(families)
  }
}

struct YearWidget: SwiftUI.Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "year", provider: Provider()) { e in
      Card(e.s) { s in
        if let y = s.years.first {
          // A no-break space: "11 nóminas" stays on one line (and its key differs from the app's "%lld nóminas").
          Figure(label: "\(String(y.year)) · \(String(localized: "\(y.count)\u{00A0}nóminas"))", amount: y.net,
                 detail: String(localized: "netos de \(eur0(y.gross)) brutos") + " · " + pct(y.gross > 0 ? y.net / y.gross * 100 : 0))
        }
      }
    }
    .configurationDisplayName("Este año")
    .description("Lo que llevas cobrado este año, neto y bruto.")
    .supportedFamilies(families)
  }
}

/// The widget's frame: the figures, or a hint to open the app.
struct Card<Content: View>: View {
  @Environment(\.widgetFamily) private var family
  let s: Snapshot?
  @ViewBuilder let content: (Snapshot) -> Content
  init(_ s: Snapshot?, @ViewBuilder content: @escaping (Snapshot) -> Content) { self.s = s; self.content = content }

  var body: some View {
    Group {
      if let s { content(s) } else {
        Text(family == .systemSmall || family == .systemMedium ? "Abre FinBites y sube tus nóminas para verlas aquí." : "Abre FinBites")
          .font(.footnote).foregroundStyle(.secondary)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .containerBackground(.fill.tertiary, for: .widget)
  }
}

struct Figure: View {
  @Environment(\.widgetFamily) private var family
  /// Already in the person's language (String(localized:)).
  var label: String
  var amount: Double
  var detail: String?
  var tint: Color?

  var body: some View {
    switch family {
    #if os(iOS)
    case .accessoryInline:
      Text(verbatim: "\(label): \(eur0(amount))").privacySensitive()
    case .accessoryRectangular:
      VStack(alignment: .leading) {
        Text(label).font(.caption).lineLimit(1)
        Text(eur0(amount)).font(.headline).privacySensitive()
        if let detail { Text(detail).font(.caption2).lineLimit(1) }
      }
    #endif
    default:
      VStack(alignment: .leading, spacing: 6) {
        Text(label).font(.caption.weight(.medium)).foregroundStyle(.secondary).lineLimit(2)
        Spacer(minLength: 0)
        Text(eur(amount)).font(.title2.bold()).foregroundStyle(tint ?? .primary)
          .minimumScaleFactor(0.5).lineLimit(1).privacySensitive()
        if let detail { Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(2).privacySensitive() }
      }
    }
  }
}
