import FinanceCore
import Foundation
import Testing
#if canImport(PDFKit)
import PDFKit
#endif
@testable import FinanceAI

/// apple/fixtures, read in place.
let fixtures = URL(fileURLWithPath: #filePath)
  .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  .deletingLastPathComponent().deletingLastPathComponent()
  .appending(path: "fixtures")
func fixture(_ name: String) -> JSONValue { try! JSONValue.parse(Data(contentsOf: fixtures.appending(path: "\(name).json"))) }

func decode<T: Decodable>(_ v: JSONValue?) -> T { try! JSONDecoder().decode(T.self, from: Data(v!.stringify().utf8)) }

/// Equal text, or where it first differs. A missing fixture text fails too.
func same(_ a: String, _ b: String?, _ what: String = "", sourceLocation: SourceLocation = #_sourceLocation) {
  guard let b else { Issue.record("\(what): the fixture has no such text", sourceLocation: sourceLocation); return }
  guard a != b else { return }
  let i = zip(a, b).prefix { $0 == $1 }.count
  let at = { (s: String) in String(s.dropFirst(max(0, i - 60)).prefix(160)).debugDescription }
  Issue.record("\(what) differs at \(i) (\(a.count) vs \(b.count) characters):\n  got  \(at(a))\n  want \(at(b))", sourceLocation: sourceLocation)
}

let fx = fixture("prompts")
let payslips: [Payslip] = decode(fixture("payroll")["payslips"])
let profiles = cleanProfiles(fixture("renta")["cleanProfiles"]![1])
let memories = cleanMemories(fx["memory"]!["memories"])
let quote: Quote = decode(fixture("shares")["quote"])
let demo = demoPayslips()
let today = parseISODate(fx["today"]!.string!)!
let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()

@Suite struct PromptsTests {
  @Test func payslip() {
    let p = fx["payslip"]!
    same(PayslipPrompts.system(), p["system"]!.string, "system")
    same(PayslipPrompts.example(demo[0]), p["example"]!.string, "example")
    same(PayslipPrompts.system(example: PayslipPrompts.example(demo[0])), p["systemWithExample"]!.string, "systemWithExample")
    same(PayslipPrompts.split, p["split"]!.string, "split")
    same(PayslipPrompts.retry(["Marzo 2026: Bruto − deducciones (3.000,00 €) no cuadra con el líquido (2.900,00 €)",
                               "Abril 2026: No se reconoce el periodo de la nómina"]), p["retry"]!.string, "retry")
    same(PayslipPrompts.scannedNote, p["scannedNote"]!.string, "scannedNote")
  }

  @Test func cards() {
    let c = fx["cards"]!
    let data = cardData(payslips, profiles, 2026)
    same(CardPrompts.system, c["system"]!.string, "system")
    same(CardPrompts.request(data, prompt: "Mi tipo efectivo"), c["request"]!.string, "request")
    same(CardPrompts.request(data, prompt: "Ponlo en verde", current: DEFAULT_CARDS[0]), c["change"]!.string, "change")
    same(CardPrompts.retry("no existe a.nope"), c["retry"]!.string, "retry")
  }

  @Test func renta() throws {
    let r = fx["renta"]!
    same(RentaPrompts.kindsHelp, r["kindsHelp"]!.string, "kindsHelp")
    #expect(RentaPrompts.maxFacts == Int(r["maxFacts"]!.number!))
    for y in [2025, 2026] { same(RentaPrompts.wizard(year: y, today: today), r["wizard"]![String(y)]!.string, "wizard \(y)") }
    for c in r["context"]!.array! {
      let y = Int(c["year"]!.number!)
      same(RentaPrompts.context(payslips, profiles: profiles, profile: try cleanProfile(c["profile"]), year: y), c["output"]!.string, "context \(y)")
    }
    same(RentaPrompts.context(payslips, profiles: profiles, profile: profiles[1], year: 2026, memories: memories),
         r["contextWithMemories"]!.string, "contextWithMemories")
    same(RentaPrompts.rules(today: today, calendar: utc), r["assistantRules"]!.string!, "assistantRules")
    same(RentaPrompts.profiles(profiles), r["assistantProfiles"]!.string!, "assistantProfiles")
    for c in r["rentaYear"]!.array! {
      #expect(RentaPrompts.rentaYear(parseISODate(c[0]!.string! + "T12:00:00Z")!, utc) == Int(c[1]!.number!))
    }
  }

  @Test func ask() {
    let a = fx["ask"]!
    same(AskPrompts.draw, a["draw"]!.string, "draw")
    #expect(AskPrompts.modes == Dictionary(uniqueKeysWithValues: a["modes"]!.object!.map { ($0.key, $0.value.string!) }))
    same(AskPrompts.summaries(demo, profiles: profiles).stringify(), a["summaries"]!.stringify(), "summaries")
    /// Three text parts, the first `cache: true`.
    func parts(_ got: [String], _ key: String) {
      let want = a[key]!.array!
      #expect(want.count == got.count, "\(key)")
      for (i, w) in want.enumerated() {
        #expect(w["type"] == "text" && w["cache"] == (i == 0 ? JSONValue.bool(true) : JSONValue?.none), "\(key)[\(i)]")
        same(i < got.count ? got[i] : "", w["text"]?.string, "\(key)[\(i)]")
      }
    }
    parts(AskPrompts.system(who: "Ana", payslips: demo, profiles: profiles, today: today, calendar: utc), "system")
    parts(AskPrompts.system(who: "Ana", payslips: demo, company: quote, profiles: profiles, today: today, calendar: utc), "systemWithCompany")
    parts(AskPrompts.system(who: "Ana", payslips: demo, company: quote, profiles: profiles, memories: memories, today: today, calendar: utc),
          "systemWithMemories")
    parts(AskPrompts.system(who: "Ana", payslips: demo, profiles: [], mode: "dashboard", today: today, calendar: utc), "systemDashboard")
    let docs: [WorkDoc] = decode(fx["docs"]!["docs"])
    parts(AskPrompts.system(who: "Ana", payslips: demo, profiles: profiles, docs: docs, today: today, calendar: utc), "systemWithDocs")
    #expect(AskPrompts.lotsTable([]) == "lots: []")
    let text = AskPrompts.payslipsText(payslips)
    same(text.legend, a["payslipsText"]?["legend"]?.string, "payslipsText.legend")
    same(text.payslips, a["payslipsText"]?["payslips"]?.string, "payslipsText.payslips")
  }

  @Test func workDocs() {
    let d = fx["docs"]!
    let docs: [WorkDoc] = decode(d["docs"])
    same(WorkDocs.prompt(docs), d["prompt"]!.string, "prompt")
    same(WorkDocs.prompt([]), d["empty"]!.string, "empty")
    let cut = [WorkDocs.passages(docs[0].text, size: 120), WorkDocs.passages(docs[1].text), WorkDocs.passages("a\nb", size: 1)]
    #expect(cut == d["passages"]!.array!.map { $0.array!.map { $0.string! } })
    for c in d["search"]!.array! {
      let got = WorkDocs.search(docs, c[0]!.string!).map { ["doc": JSONValue.string($0.doc), "kind": .string($0.kind.rawValue), "text": .string($0.text)] as JSONValue }
      #expect(JSONValue.array(got) == c[1]!, "search \(c[0]!.string!)")
    }
    #expect(WorkDocs.tool.json == ["name": d["tool"]!["name"]!, "description": d["tool"]!["description"]!, "parameters": d["tool"]!["parameters"]!])
    for r in d["run"]!.array! { #expect(WorkDocs.run(docs, r["args"]!) == r["output"]!) }
  }

  @Test func concepts() {
    let c = fx["concepts"]!
    same(ConceptPrompts.system, c["system"]!.string, "system")
    let list = ConceptPrompts.concepts(payslips)
    #expect(list.map { ["concept": JSONValue.string($0.concept), "sign": .string($0.sign), "tag": .string($0.tag)] as JSONValue } == c["list"]!.array!)
    same(ConceptPrompts.request(list), c["request"]!.string, "request")
    for r in c["read"]!.array! {
      #expect(ConceptPrompts.read(r[0]!.string!, list) == Dictionary(uniqueKeysWithValues: r[1]!.object!.map { ($0.key, $0.value.string!) }))
    }
  }

  @Test func memory() {
    let m = fx["memory"]!
    same(MemoryPrompts.rules, m["rules"]!.string!, "rules")
    same(MemoryPrompts.list(memories), m["list"]!.string!, "list")
    same(MemoryPrompts.list([]), m["empty"]!.string!, "empty")
    same(MemoryPrompts.context(memories), m["context"]!.string!, "context")
    #expect(MemoryPrompts.context([]) == "")
  }

  @Test func tools() async {
    same(JSONValue.array(AITools.all.map(\.json)).stringify(), fx["tools"]!.stringify(), "tools")
    for c in fx["normativa"]!.array! {
      same(RentaTools.normativa(c["args"]!, today: today, calendar: utc).stringify(), c["output"]!.stringify(), "normativa")
    }
    let g = fx["guardarRenta"]!
    var saver = RentaTools.Saver(cleanProfiles(g["profiles"]))
    let (output, saved) = saver.run(g["args"]!)
    same(output.stringify(), g["output"]!.stringify(), "guardar_renta")
    same(JSONValue.array([saved.json]).stringify(), g["saved"]!.stringify(), "saved")

    var ms: [Memory] = []
    let added = await MemoryTool.run(["texto": "Prefiere respuestas cortas"]) { c in ms = mergeMemory(ms, c); return ms }
    #expect(added["guardado"]?["text"] == "Prefiere respuestas cortas")
    #expect(await MemoryTool.run(["borrar": true]) { _ in ms } == ["error": "Falta el id del dato que quitar"])
    #expect(await MemoryTool.run([:]) { _ in ms } == ["error": "Falta el texto del dato"])
  }
}

@Suite struct ExtractionTests {
  let fx = fixture("extraction")

  @Test func redaction() {
    for c in fx["redactIds"]!.array! { #expect(redactIds(c[0]!.string!) == c[1]!.string!, "\(c[0]!.string!)") }
  }

  @Test func answers() {
    for c in fx["readAnswer"]!.array! { same(readAnswer(c["answer"]!.string!).json.stringify(), c["output"]!.stringify(), c["answer"]!.string!) }
    for c in fx["pageRanges"]!.array! {
      let got = pageRanges(c["answer"]!.string!, pages: Int(c["pages"]!.number!)).map { [$0.lowerBound, $0.upperBound] }
      #expect(got == c["output"]!.array!.map { $0.array!.map { Int($0.number!) } }, "\(c["answer"]!.string!)")
    }
  }

  #if canImport(PDFKit)
  /// Words and where they start on each line (columns of 4 points).
  func cells(_ page: String) -> [[(col: Int, text: String)]] {
    page.split(separator: "\n", omittingEmptySubsequences: false).map { line in
      line.ranges(of: #/\S+(?: \S+)*/#).map { (line.distance(from: line.startIndex, to: $0.lowerBound), String(line[$0])) }
    }
  }

  /// PDFKit's glyphs aren't pdf.js's: the same rows with the same cells, each within 2 columns (PARITY.md).
  @Test func layout() throws {
    let doc = try #require(PDFDocument(url: fixtures.appending(path: fx["samplePdf"]!.string!)))
    let pages = layoutPages(doc)
    for (got, want) in [(pages, fx["layout"]!), (pages.map(redactIds), fx["redacted"]!)] {
      #expect(got.count == want.array!.count)
      for (g, w) in zip(got, want.array!.map { $0.string! }) {
        let (gc, wc) = (cells(g), cells(w))
        #expect(gc.count == wc.count, "rows:\n\(g)\n---\n\(w)")
        for (gr, wr) in zip(gc, wc) {
          #expect(gr.map(\.text) == wr.map(\.text), "\(gr.map(\.text)) vs \(wr.map(\.text))")
          for (a, b) in zip(gr, wr) { #expect(abs(a.col - b.col) <= 2, "\(a.text): column \(a.col) vs \(b.col)") }
        }
      }
    }
  }
  #endif
}
