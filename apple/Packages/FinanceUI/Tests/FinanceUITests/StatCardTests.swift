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
}
