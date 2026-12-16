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
      ScrollView(.horizontal) {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
          GridRow { ForEach(Array(head.enumerated()), id: \.offset) { Text(inline($1)).font(.subheadline.weight(.semibold)) } }
          Divider()
          ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
            GridRow { ForEach(Array(r.enumerated()), id: \.offset) { Text(inline($1)).font(.subheadline).monospacedDigit() } }
          }
        }
        .padding(.vertical, 4)
      }
      .scrollIndicators(.hidden)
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

  func inline(_ s: String) -> AttributedString {
    (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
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
    guard let j = try? JSONValue.parse(code), let index = j["index"]?.string, let data = j["data"]?.array,
          let cats = j["categories"]?.array, !cats.isEmpty else { return nil }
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
  public init(code: String, streaming: Bool = false) { self.code = code; self.streaming = streaming }

  public var body: some View {
    if let c = AIChartSpec(code) {
      VStack(alignment: .leading, spacing: 8) {
        if !c.title.isEmpty { Text(c.title).font(.headline) }
        chart(c).frame(height: 240)
      }
      .accessibilityElement(children: .combine)
      .accessibilityLabel(c.title.isEmpty ? String(localized: "Gráfico") : c.title)
      .accessibilityValue(c.rows.map { r in "\(r.x): " + c.categories.compactMap { k in r.values[k.key].map { "\(k.label) \(c.formatted($0))" } }.joined(separator: ", ") }.joined(separator: "; "))
    } else if streaming {
      RoundedRectangle(cornerRadius: 12).fill(.quaternary.opacity(0.5)).frame(height: 240)
    } else {
      Text("No se pudo dibujar este gráfico.").font(.footnote).foregroundStyle(.secondary)
    }
  }

  static let palette: [Color] = [.chart1, .chart2, .chart3, .chart4, .chart5, .chart6]

  @ViewBuilder func chart(_ c: AIChartSpec) -> some View {
    let points = c.rows.flatMap { r in c.categories.compactMap { k in r.values[k.key].map { (x: r.x, label: k.label, v: $0) } } }
    let labels = c.categories.map(\.label)
    if c.type == "donut" {
      let k = c.categories[0]
      Chart(c.rows, id: \.x) { r in
        SectorMark(angle: .value(k.label, r.values[k.key] ?? 0), innerRadius: .ratio(0.6), angularInset: 1)
          .foregroundStyle(by: .value(c.index, r.x))
      }
      .chartForegroundStyleScale(range: Self.palette)
    } else {
      Chart(points, id: \.x) { p in
        switch c.type {
        case "line":
          LineMark(x: .value(c.index, p.x), y: .value("Valor", p.v)).foregroundStyle(by: .value("Serie", p.label)).symbol(by: .value("Serie", p.label))
        case "area":
          AreaMark(x: .value(c.index, p.x), y: .value("Valor", p.v), stacking: c.stacked ? .standard : .unstacked)
            .foregroundStyle(by: .value("Serie", p.label)).opacity(c.stacked ? 1 : 0.5)
        default:
          if c.stacked {
            BarMark(x: .value(c.index, p.x), y: .value("Valor", p.v)).foregroundStyle(by: .value("Serie", p.label))
          } else {
            BarMark(x: .value(c.index, p.x), y: .value("Valor", p.v)).foregroundStyle(by: .value("Serie", p.label)).position(by: .value("Serie", p.label))
          }
        }
      }
      .chartForegroundStyleScale(domain: labels, range: Array(Self.palette.prefix(max(labels.count, 1))))
      .chartYAxis {
        AxisMarks { v in
          AxisGridLine()
          if !hidden, let d = v.as(Double.self) { AxisValueLabel(c.formatted(d)) }
        }
      }
      .chartLegend(labels.count > 1 ? .visible : .hidden)
    }
  }
}
