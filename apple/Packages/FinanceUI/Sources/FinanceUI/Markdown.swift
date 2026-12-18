import Charts
import FinanceCore
import SwiftUI

/// What the AI writes (answers, dashboard widgets): Markdown whose ```chart fence is a chart and ```vue fence a
/// component (AiMarkdown.vue). Inline styles come from `AttributedString(markdown:)`; blocks are parsed here.
public struct MarkdownView: View {
  let text: String
  let streaming: Bool
  @Environment(\.vueRenderer) private var vue

  public init(_ text: String, streaming: Bool = false) { self.text = text; self.streaming = streaming }

  public var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      ForEach(Array(MarkdownBlock.parse(text).enumerated()), id: \.offset) { _, block in
        view(block)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .textSelection(.enabled)
  }

  @ViewBuilder func view(_ b: MarkdownBlock) -> some View {
    switch b {
    case .heading(let level, let s):
      Text(inline(s)).font(level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline).padding(.top, 4)
    case .paragraph(let s):
      Text(inline(s))
    case .quote(let s):
      Text(inline(s)).foregroundStyle(.secondary).padding(.leading, 10)
        .overlay(alignment: .leading) { Rectangle().fill(.quaternary).frame(width: 3) }
    case .list(let ordered, let items):
      VStack(alignment: .leading, spacing: 4) {
        ForEach(Array(items.enumerated()), id: \.offset) { i, item in
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: ordered ? "\(i + 1)." : "•").monospacedDigit().foregroundStyle(.secondary)
            Text(inline(item))
          }
          .padding(.leading, CGFloat(item.prefix { $0 == " " }.count) * 4)
        }
      }
    case .table(let head, let rows):
      TableBlockView(table: MarkdownTable(head, rows))
    case .code(let lang, let code):
      if lang == "chart" {
        AIChartView(code: code, streaming: streaming)
      } else if lang == "vue", let vue {
        vue(code, streaming)
      } else {
        ScrollView(.horizontal) {
          Text(code).font(.callout.monospaced()).padding(10)
        }
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
      }
    case .rule:
      Divider()
    }
  }

  func inline(_ s: String) -> AttributedString { inlineMarkdown(s) }
}

func inlineMarkdown(_ s: String) -> AttributedString {
  (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
}

extension View {
  /// The frame around a table or a chart in an answer.
  func answerPanel() -> some View {
    background(.fill.quinary, in: .rect(cornerRadius: 14))
      .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.separator, lineWidth: 0.5) }
  }
}

/// A figure the AI wrote in a table cell ("18838.36", "18.838,36 €", "**-1,234.5 USD**", "19,6 %"), read so the app
/// writes it again its own way.
struct Figure: Equatable {
  var value: Double
  /// The ISO code the cell names ("€" → EUR), if any.
  var currency: String?
  var percent: Bool
  /// Emphasis around it (`**`), put back around the new text.
  var wrap: String

  init?(_ cell: String) {
    var s = Substring(cell.trimmingCharacters(in: .whitespaces))
    let wrap = String(s.prefix { $0 == "*" || $0 == "_" })
    guard s.count > wrap.count * 2, s.hasSuffix(wrap) else { return nil }
    s = s.dropFirst(wrap.count).dropLast(wrap.count)
    let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "−", with: "-")
    guard let m = t.wholeMatch(of: #/(?<pre>US\$|[€$£¥]|[A-Z]{3})?\s*(?<sign>[-+]?)\s*(?<pre2>US\$|[€$£¥])?\s*(?<num>\d(?:[\d.,\s]*\d)?)\s*(?<post>%|US\$|[€$£¥]|[A-Z]{3})?/#),
          let v = Self.number(m.num) else { return nil }
    let marks = [m.pre, m.pre2, m.post].compactMap { $0.map(String.init) }
    value = m.sign == "-" ? -v : v
    percent = marks.contains("%")
    currency = marks.lazy.compactMap(Self.code).first
    self.wrap = wrap
  }

  /// A symbol or an ISO code → its code; nil for other capitals ("RSU", "IVA").
  static func code(_ s: String) -> String? {
    ["€": "EUR", "$": "USD", "US$": "USD", "£": "GBP", "¥": "JPY"][s] ?? (isoCodes.contains(s) ? s : nil)
  }
  static let isoCodes = Set(Locale.Currency.isoCurrencies.map(\.identifier))

  /// "18838.36", "18.838,36", "1,234.5", "1.500" (thousands: a lone separator before exactly three digits).
  static func number(_ raw: Substring) -> Double? {
    let t = String(raw.filter { !$0.isWhitespace })
    let seps = t.filter { $0 == "." || $0 == "," }
    var decimal = seps.last
    if let d = decimal, Set(seps).count == 1,
       seps.count > 1 || (t.count - 1 - t.distance(from: t.startIndex, to: t.lastIndex(of: d)!) == 3 && !t.hasPrefix("0")) {
      decimal = nil
    }
    return Double(t.compactMap { $0 == decimal ? "." : $0 == "." || $0 == "," ? nil : String($0) }.joined())
  }
}

/// A Markdown table with its columns read: figures right-aligned and written the app's way, amounts with their
/// currency (euros, as the assistant is told to answer, unless the cell or its header names another).
struct MarkdownTable {
  enum Column: Equatable { case text, money(String), number, percent }
  let head: [String], rows: [[String]], columns: [Column]

  init(_ head: [String], _ rows: [[String]]) {
    let rows = rows.map { r in head.indices.map { $0 < r.count ? r[$0] : "" } }
    self.head = head
    self.rows = rows
    columns = head.indices.map { c in Self.column(head[c], first: c == 0, rows.map { $0[c] }) }
  }

  /// ponytail: a column of figures is money unless its header says it counts or it's the first (a year, a month);
  /// the header's words are the only hint, so a count with an unknown name gets "€".
  static func column(_ header: String, first: Bool, _ cells: [String]) -> Column {
    let filled = cells.filter { $0.contains(where: \.isNumber) }  // "—" and "n/d" don't count
    let figures = filled.compactMap(Figure.init)
    guard !figures.isEmpty, figures.count * 2 >= filled.count else { return .text }
    let h = header.lowercased()
    if h.contains("%") || figures.contains(where: \.percent) { return .percent }
    let named = figures.lazy.compactMap(\.currency).first
      ?? header.firstMatch(of: #/US\$|[€$£¥]|\b[A-Z]{3}\b/#).flatMap { Figure.code(String($0.output)) }
    if let named { return .money(named) }
    if first { return .text }
    if h.contains(#/\b(importe|valor|value|amount|precio|price|coste|cost|saldo|balance)/#) { return .money("EUR") }
    if h.contains(#/\b(nº|n\.º|núm|número|number|cantidad|count|nóminas|payslips|acciones|shares|títulos|unidades|units|días|days|meses|months|años|years|veces|times|operaciones|movimientos|transactions)\b/#) {
      return .number
    }
    return .money("EUR")
  }

  /// The cell as shown: its figure rewritten for its column, or the text as written.
  func display(_ r: Int, _ c: Int) -> String {
    let cell = rows[r][c]
    guard columns[c] != .text, let f = Figure(cell) else { return cell }
    let s: String = switch columns[c] {
    case .percent: pct(f.value)
    case .number: esNumber(f.value, min: 0, max: 2)
    case .money(let named):
      safeInt(toMinor(f.value, f.currency ?? named)).map { fmtMoney($0, f.currency ?? named) } ?? cell
    case .text: cell
    }
    return f.wrap + s + f.wrap
  }

  func numeric(_ c: Int) -> Bool { columns[c] != .text }
  /// The row's first link (the assistant links a movement or an account it shows): the whole row opens it.
  func link(_ r: Int) -> URL? {
    rows[r].lazy.compactMap { inlineMarkdown($0).runs.lazy.compactMap(\.link).first }.first
  }
  /// A "Total" row is drawn in bold.
  func total(_ r: Int) -> Bool {
    rows[r].first.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "*_ ")).lowercased().hasPrefix("total") } ?? false
  }
}

struct TableBlockView: View {
  let table: MarkdownTable
  @Environment(\.openURL) private var openURL

  var body: some View {
    // As wide as the answer when it fits (labels take the room, figures line up on the right); scrolls when not.
    ViewThatFits(in: .horizontal) {
      grid(fill: true)
      ScrollView(.horizontal) { grid(fill: false) }.scrollIndicators(.hidden)
    }
    .answerPanel()
  }

  func grid(fill: Bool) -> some View {
    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 0) {
      GridRow {
        ForEach(table.head.indices, id: \.self) { c in
          cell(table.head[c], c, fill).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            .gridColumnAlignment(table.numeric(c) ? .trailing : .leading)
        }
      }
      ForEach(table.rows.indices, id: \.self) { r in
        Divider()
        let link = table.link(r)
        GridRow {
          ForEach(table.head.indices, id: \.self) { c in
            cell(table.display(r, c), c, fill).font(.subheadline).fontWeight(table.total(r) ? .semibold : nil)
              .contentShape(.rect)
              .onTapGesture { if let link { openURL(link) } }
          }
        }
      }
    }
    .padding(.horizontal, 14)
  }

  func cell(_ s: String, _ c: Int, _ fill: Bool) -> some View {
    Text(inlineMarkdown(s))
      .monospacedDigit()
      .lineLimit(table.numeric(c) ? 1 : nil)
      .multilineTextAlignment(table.numeric(c) ? .trailing : .leading)
      .frame(maxWidth: fill && c == 0 ? .infinity : nil, alignment: table.numeric(c) ? .trailing : .leading)
      .padding(.vertical, 8)
  }
}

public extension EnvironmentValues {
  /// The app's sandboxed web view for ```vue fences; nil shows them as code.
  @Entry var vueRenderer: (@MainActor (String, Bool) -> AnyView)? = nil
}

enum MarkdownBlock: Equatable {
  case heading(Int, String), paragraph(String), quote(String), list(ordered: Bool, [String]), table([String], [[String]])
  case code(String, String), rule

  /// Line-based: fences first (an unclosed one, while streaming, runs to the end), then tables, lists and the rest.
  static func parse(_ text: String) -> [MarkdownBlock] {
    var out: [MarkdownBlock] = []
    let lines = text.components(separatedBy: "\n")
    var i = 0, para: [String] = []
    func flush() { if !para.isEmpty { out.append(.paragraph(para.joined(separator: "\n"))); para = [] } }
    func cells(_ l: String) -> [String] {
      var t = l.trimmingCharacters(in: .whitespaces)
      if t.hasPrefix("|") { t.removeFirst() }
      if t.hasSuffix("|") { t.removeLast() }
      return t.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }
    while i < lines.count {
      let line = lines[i], t = line.trimmingCharacters(in: .whitespaces)
      if t.hasPrefix("```") || t.hasPrefix("~~~") {
        flush()
        let mark = String(t.prefix(3)), lang = String(t.dropFirst(3)).trimmingCharacters(in: .whitespaces).lowercased()
        var code: [String] = []
        i += 1
        while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(mark) { code.append(lines[i]); i += 1 }
        out.append(.code(lang, code.joined(separator: "\n")))
        i += 1
        continue
      }
      if t.isEmpty { flush(); i += 1; continue }
      if let m = t.wholeMatch(of: #/(#{1,6})\s+(.*?)\s*#*/#) { flush(); out.append(.heading(m.1.count, String(m.2))); i += 1; continue }
      if t.wholeMatch(of: #/(-\s*){3,}|(\*\s*){3,}|(_\s*){3,}/#) != nil { flush(); out.append(.rule); i += 1; continue }
      if t.hasPrefix("|"), i + 1 < lines.count, lines[i + 1].wholeMatch(of: #/\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?\s*/#) != nil {
        flush()
        let head = cells(t)
        var rows: [[String]] = []
        i += 2
        while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") { rows.append(cells(lines[i])); i += 1 }
        out.append(.table(head, rows))
        continue
      }
      if let m = line.wholeMatch(of: #/(\s*)([-*+]|\d+[.)])\s+(.*)/#) {
        flush()
        let ordered = m.2.first?.isNumber == true
        var items = [String(m.1) + String(m.3)]
        i += 1
        while i < lines.count, let n = lines[i].wholeMatch(of: #/(\s*)([-*+]|\d+[.)])\s+(.*)/#), (n.2.first?.isNumber == true) == ordered {
          items.append(String(n.1) + String(n.3)); i += 1
        }
        out.append(.list(ordered: ordered, items))
        continue
      }
      if t.hasPrefix(">") { flush(); out.append(.quote(String(t.dropFirst()).trimmingCharacters(in: .whitespaces))); i += 1; continue }
      para.append(line)
      i += 1
    }
    flush()
    return out.flatMap(repair)
  }

  /// What small models (Apple Intelligence) get wrong: a chart left unfenced or fenced as json, and Markdown wrapped in
  /// a plain fence. ponytail: a heuristic on the fence's text; a real code block with `**` or `## ` renders as Markdown.
  static func repair(_ b: MarkdownBlock) -> [MarkdownBlock] {
    switch b {
    case .paragraph(let s) where s.hasPrefix("{") && AIChartSpec(s) != nil:
      return [.code("chart", s)]
    case .code(let lang, let s) where lang != "chart" && lang != "vue":
      let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
      if t.hasPrefix("{"), AIChartSpec(t) != nil { return [.code("chart", t)] }
      let markdown = lang == "markdown" || lang == "md"
        || (lang.isEmpty && (t.contains("**") || t.hasPrefix("#") || t.hasPrefix("|")))
      return markdown ? parse(t) : [b]
    default:
      return [b]
    }
  }
}

/// A ```chart fence (AiChart.vue): `{type: bar|line|area|donut, title, index, data, categories[{key,label}], stacked,
/// format: eur|pct|num}`.
public struct AIChartSpec: Equatable {
  public var type: String, title: String, index: String, stacked: Bool, format: String
  public var categories: [(key: String, label: String)]
  /// Each row: its index label and the category values.
  public var rows: [(x: String, values: [String: Double])]

  public static func == (a: Self, b: Self) -> Bool { a.type == b.type && a.title == b.title && a.rows.count == b.rows.count }

  public init?(_ code: String) {
    guard var j = try? JSONValue.parse(code) else { return nil }
    // Small models (Apple Intelligence) often write Chart.js ({labels, datasets: [{label, data}]}) or leave out
    // `index` or `categories`: read those as the web's shape, the index from the first text field and the
    // categories from the numeric ones.
    if j["data"]?.array == nil, let labels = (j["labels"] ?? j["data"]?["labels"])?.array, let sets = (j["datasets"] ?? j["data"]?["datasets"])?.array {
      let names = sets.enumerated().map { $1["label"]?.string ?? "Serie \($0 + 1)" }
      let rows: [JSONValue] = labels.enumerated().map { i, l in
        var o = JSONObject()
        o["x"] = .string(l.string ?? jsString(l))
        for (k, set) in sets.enumerated() { if let v = set["data"]?.array, i < v.count { o[names[k]] = v[i] } }
        return .object(o)
      }
      j = .object(JSONObject([("type", j["type"] ?? .null), ("title", j["title"] ?? j["options"]?["plugins"]?["title"]?["text"] ?? .null),
                              ("index", "x"), ("format", j["format"] ?? .null), ("data", .array(rows)),
                              ("categories", .array(names.map { .string($0) }))]))
    }
    guard let data = j["data"]?.array, let first = data.first?.object else { return nil }
    let index = j["index"]?.string ?? first.first { $0.value.string != nil }?.key
    let cats = j["categories"]?.array.flatMap { $0.isEmpty ? nil : $0 }
      ?? first.filter { $0.key != index && $0.value.number != nil }.map { .string($0.key) }
    guard let index, !cats.isEmpty else { return nil }
    self.index = index
    type = ["bar", "line", "area", "donut"].contains(j["type"]?.string ?? "") ? j["type"]!.string! : "bar"
    title = j["title"]?.string ?? ""
    stacked = j["stacked"]?.bool ?? false
    format = j["format"]?.string ?? "eur"
    let keys: [(key: String, label: String)] = cats.compactMap { c in
      if let k = c.string { return (k, k) }
      guard let k = c["key"]?.string else { return nil }
      return (k, c["label"]?.string ?? k)
    }
    guard !keys.isEmpty else { return nil }
    categories = keys
    rows = data.map { d in
      let x = d[index].map { $0.string ?? jsString($0) } ?? ""
      return (x, Dictionary(keys.compactMap { c in d[c.key]?.number.map { (c.key, $0) } }) { a, _ in a })
    }
  }

  public func formatted(_ v: Double) -> String {
    switch format {
    case "pct": pct(v)
    case "num": esNumber(v, min: 0, max: 2)
    default: eur0(v)
    }
  }
}

public struct AIChartView: View {
  let code: String
  let streaming: Bool
  @Environment(\.hideAmounts) private var hidden
  /// The donut's part tapped, said in its middle.
  @State private var sector: Int?
  /// The kind picked instead of the AI's.
  @State private var picked: ChartKind?
  public init(code: String, streaming: Bool = false) { self.code = code; self.streaming = streaming }

  public var body: some View {
    if let c = AIChartSpec(code) {
      let kind = picked ?? (c.type == "donut" ? .pie : ChartKind(rawValue: c.type) ?? .bar)
      VStack(alignment: .leading, spacing: 12) {
        HStack(alignment: .firstTextBaseline) {
          Text(c.title).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading)
          // A pie only of one series' parts.
          ChartKindMenu(Binding { kind } set: { picked = $0 }, kinds: c.categories.count == 1 ? ChartKind.allCases : ChartKind.series)
        }
        if kind == .pie { donut(c) } else { chart(c, kind).frame(height: 220) }
      }
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .answerPanel()
      .accessibilityElement(children: .combine)
      .accessibilityLabel(c.title.isEmpty ? String(localized: "Gráfico") : c.title)
      .accessibilityValue(c.rows.map { r in "\(r.x): " + c.categories.compactMap { k in r.values[k.key].map { "\(k.label) \(c.formatted($0))" } }.joined(separator: ", ") }.joined(separator: "; "))
    } else if streaming {
      RoundedRectangle(cornerRadius: 14).fill(.quaternary.opacity(0.5)).frame(height: 260)
    } else {
      Text("No se pudo dibujar este gráfico.").font(.footnote).foregroundStyle(.secondary)
    }
  }

  static let palette: [Color] = [.chart1, .chart2, .chart3, .chart4, .chart5, .chart6, .chart7, .chart8, .chart9, .chart10]

  @ViewBuilder func chart(_ c: AIChartSpec, _ kind: ChartKind) -> some View {
    let points = c.rows.flatMap { r in c.categories.compactMap { k in r.values[k.key].map { (x: r.x, label: k.label, v: $0) } } }
    let labels = c.categories.map(\.label)
    // One series of a few bars: each bar says its amount, and the axis goes.
    let labelled = kind == .bar && labels.count == 1 && points.count <= 8
    let top = points.map(\.v).max() ?? 0
    Chart {
      ForEach(Array(points.enumerated()), id: \.offset) { _, p in
        switch kind {
        case .line:
          LineMark(x: .value(c.index, p.x), y: .value("Valor", p.v))
            .foregroundStyle(by: .value("Serie", p.label)).symbol(by: .value("Serie", p.label))
            .interpolationMethod(.monotone).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        case .area:
          AreaMark(x: .value(c.index, p.x), y: .value("Valor", p.v), stacking: c.stacked ? .standard : .unstacked)
            .foregroundStyle(by: .value("Serie", p.label)).opacity(c.stacked ? 0.9 : 0.45).interpolationMethod(.monotone)
        default:
          BarMark(x: .value(c.index, p.x), y: .value("Valor", p.v), width: .ratio(labels.count > 1 && !c.stacked ? 0.8 : 0.6))
            .cornerRadius(5)
            .foregroundStyle(by: .value("Serie", p.label))
            .position(by: .value("Serie", c.stacked ? "" : p.label))
            .annotation(position: p.v < 0 ? .bottom : .top, spacing: 4) {
              if labelled {
                Text(c.formatted(p.v)).font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
              }
            }
        }
      }
      // Room above the tallest bar for its label.
      if labelled, top > 0 {
        RuleMark(y: .value("Valor", top * 1.18)).foregroundStyle(.clear).accessibilityHidden(true)
      }
    }
    .chartForegroundStyleScale(domain: labels, range: labels.indices.map { Self.palette[$0 % Self.palette.count] })
    .chartYAxis {
      AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in
        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
        if !hidden, let d = v.as(Double.self) { AxisValueLabel(c.formatted(d)) }
      }
    }
    .chartYAxis(labelled ? .hidden : .automatic)
    .chartXAxis { AxisMarks { _ in AxisValueLabel() } }
    .chartLegend(position: .top, alignment: .leading)
    .chartLegend(labels.count > 1 ? .visible : .hidden)
    .chartValues(at: c.rows.map(\.x)) { x in
      guard let r = c.rows.first(where: { $0.x == x }) else { return nil }
      return ChartValues(x, c.categories.enumerated().compactMap { i, k in
        r.values[k.key].map { (color: labels.count > 1 ? Self.palette[i % Self.palette.count] : nil, label: labels.count > 1 ? k.label : "", value: c.formatted($0)) }
      })
    }
  }

  /// A ring of the parts with their sum inside, and a legend that says each part's amount and share.
  @ViewBuilder func donut(_ c: AIChartSpec) -> some View {
    let k = c.categories[0]
    let parts = c.rows.compactMap { r in r.values[k.key].flatMap { $0 > 0 ? (x: r.x, v: $0) : nil } }
    let total = parts.reduce(0) { $0 + $1.v }
    let color = { (i: Int) in Self.palette[i % Self.palette.count] }
    let part = sector.flatMap { parts.indices.contains($0) ? parts[$0] : nil }
    Chart(Array(parts.enumerated()), id: \.offset) { i, p in
      SectorMark(angle: .value(k.label, p.v), innerRadius: .ratio(0.62), angularInset: 1.5)
        .cornerRadius(4)
        .foregroundStyle(color(i))
        .opacity(sector == nil || sector == i ? 1 : 0.35)
    }
    .chartLegend(.hidden)
    .chartBackground { proxy in
      GeometryReader { geo in
        if c.format != "pct" || part != nil, let frame = proxy.plotFrame {
          let r = geo[frame]
          VStack(spacing: 2) {
            Text(part?.x ?? String(localized: "Total")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(c.formatted(part?.v ?? total)).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
          }
          .frame(width: r.width * 0.55)
          .position(x: r.midX, y: r.midY)
        }
      }
    }
    .sectorTap(parts.map(\.v), picked: $sector)
    .frame(height: 200)
    VStack(spacing: 8) {
      ForEach(Array(parts.enumerated()), id: \.offset) { i, p in
        HStack(spacing: 8) {
          Circle().fill(color(i)).frame(width: 8, height: 8)
          Text(p.x).lineLimit(1)
          Spacer(minLength: 8)
          Text(c.formatted(p.v)).monospacedDigit()
          if c.format != "pct", total > 0 {
            Text(esNumber(p.v / total * 100, min: 0, max: 1) + "\u{00A0}%").monospacedDigit().foregroundStyle(.secondary)
              .frame(minWidth: 44, alignment: .trailing)
          }
        }
        .font(.subheadline)
      }
    }
  }
}
