@testable import FinanceUI
import Testing

@Test func trendHints() {
  let up = StatCard.trend("+5,2 % vs año anterior")
  #expect(up?.up == true && up?.change == "5,2 %" && up?.rest == "vs año anterior")
  let down = StatCard.trend("-0,3 p.p. vs año anterior · en nómina 19,60 %")
  #expect(down?.up == false && down?.change == "0,3 p.p." && down?.rest == "vs año anterior · en nómina 19,60 %")
  #expect(StatCard.trend("−12 % menos")?.up == false)
  #expect(StatCard.trend("11 nóminas") == nil)
  #expect(StatCard.trend("Tipo medio 19,18 %") == nil)
  #expect(signedChange(2.345, "%") == "+2,3 %" && signedChange(-0.04, "p.p.") == "-0 p.p.")
}

@Test func markdownBlocks() {
  let md = "# Título\nTexto **fuerte**\n\n- uno\n- dos\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\n```chart\n{\"index\":\"x\"}\n```\nfin"
  #expect(MarkdownBlock.parse(md) == [
    .heading(1, "Título"), .paragraph("Texto **fuerte**"), .list(ordered: false, ["uno", "dos"]),
    .table(["A", "B"], [["1", "2"]]), .code("chart", "{\"index\":\"x\"}"), .paragraph("fin"),
  ])
  // Still streaming: an unclosed fence runs to the end.
  #expect(MarkdownBlock.parse("Hola\n```chart\n{\"a\"") == [.paragraph("Hola"), .code("chart", "{\"a\"")])
}

/// What Apple Intelligence writes: Markdown in a plain fence, a chart without its fence. Real code stays code.
@Test func markdownRepairs() {
  let chart = #"{"type":"bar","title":"Bruto","index":"año","categories":[{"key":"bruto","label":"Bruto"}],"data":[{"año":"2026","bruto":3848}]}"#
  #expect(MarkdownBlock.parse("```\n2026: **3848 €** de bruto\n```\n" + chart) == [
    .paragraph("2026: **3848 €** de bruto"), .code("chart", chart),
  ])
  #expect(MarkdownBlock.parse("```json\n" + chart + "\n```") == [.code("chart", chart)])
  #expect(MarkdownBlock.parse("```\nlet x = 1\n```") == [.code("", "let x = 1")])
}

@Test func chartSpec() throws {
  let c = try #require(AIChartSpec(#"{"type":"bar","title":"Bruto","index":"año","categories":[{"key":"bruto","label":"Bruto"}],"format":"eur","data":[{"año":"2023","bruto":48355.21},{"año":2024,"bruto":74416.85}]}"#))
  #expect(c.rows.map(\.x) == ["2023", "2024"] && c.rows[1].values["bruto"] == 74416.85)
  #expect(c.formatted(48355.21) == "48.355\u{00A0}€")
  #expect(AIChartSpec(#"{"index":"x","data":[],"categories":[]}"#) == nil)
  // What small models write instead: no categories or index (read from the rows), or Chart.js.
  let bare = try #require(AIChartSpec(#"{"type":"line","data":[{"año":"2024","base":30000,"puesto":2000},{"año":"2025","base":31000,"puesto":2100}]}"#))
  #expect(bare.index == "año" && bare.categories.map(\.key) == ["base", "puesto"] && bare.rows[1].values["puesto"] == 2100)
  let cjs = try #require(AIChartSpec(#"{"type":"bar","data":{"labels":["2024","2025"],"datasets":[{"label":"Base","data":[30000,31000]},{"label":"Puesto","data":[2000,2100]}]}}"#))
  #expect(cjs.rows.map(\.x) == ["2024", "2025"] && cjs.categories.map(\.label) == ["Base", "Puesto"] && cjs.rows[0].values["Puesto"] == 2000)
  #expect(AIChartSpec(#"{"data":[{"año":"2024"}]}"#) == nil)
}

/// Figures in an answer's table get the app's format and their currency; years, counts and text stay as written.
@Test func tableFigures() {
  let t = MarkdownTable(["Año", "Nóminas", "Variable (incentivos, bonus)", "En USD", "Tipo"], [
    ["2024", "12", "18838.36", "$1,234.5", "19,6 %"],
    ["2025", "14", "6.946,57 €", "-200 USD", "—"],
    ["**Total**", "26", "**25784.93**", "", "n/d"],
  ])
  #expect(t.columns == [.text, .number, .money("EUR"), .money("USD"), .percent])
  #expect((0..<5).map { t.display(0, $0) } == ["2024", "12", "18.838,36\u{00A0}€", "1234,50\u{00A0}US$", "19,60 %"])
  #expect(t.display(1, 2) == "6946,57\u{00A0}€" && t.display(1, 3) == "-200,00\u{00A0}US$" && t.display(1, 4) == "—")
  #expect(t.display(2, 2) == "**25.784,93\u{00A0}€**" && t.total(2) && !t.total(0))
  #expect(Figure("1.500")?.value == 1500 && Figure("0.125")?.value == 0.125 && Figure("1.234.567,8")?.value == 1234567.8)
  #expect(Figure("Q1 2024") == nil && Figure("RSU 12")?.currency == nil)
  #expect(MarkdownTable(["Concepto", "Importe"], [["ESPP", "120"]]).columns == [.text, .money("EUR")])
}

/// A row with a link (a movement the assistant linked) opens it from any cell; one without, nothing.
@Test @MainActor func tableRowLinks() {
  let t = MarkdownTable(["Comercio", "Importe"], [["[Mercadona](/movimiento/abc)", "-12"], ["Lidl", "-3"]])
  #expect(t.link(0)?.absoluteString == "/movimiento/abc" && t.link(1) == nil)
  #expect(t.columns == [.text, .money("EUR")])
}
