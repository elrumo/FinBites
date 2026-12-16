import FinanceCore
import FinanceServer
import Foundation
import Testing

@Test func symbols() {
  for s in ["IBM", "BRK.B", "^IBEX", "EURUSD=X", "SAN.MC", "A-B_C"] { #expect(MarketClient.isSymbol(s), "\(s)") }
  for s in ["", "IBM US", "ÑAN", "A/B", String(repeating: "A", count: 21)] { #expect(!MarketClient.isSymbol(s), "\(s)") }
}

@Test func addresses() throws {
  #expect(try APIClient.normalize("nominas.ejemplo.es/").absoluteString == "https://nominas.ejemplo.es")
  #expect(try APIClient.normalize(" http://localhost:3100 ").absoluteString == "http://localhost:3100")
  #expect(try APIClient.normalize("http://nas.local").absoluteString == "http://nas.local")
  #expect(throws: APIError.self) { try APIClient.normalize("http://ejemplo.es") }
  #expect(throws: APIError.self) { try APIClient.normalize("") }
}

@Test func events() async throws {
  let text = ": hb\n\nevent: step\ndata: {\"stage\":\"ai\"}\n\n: hb\nevent: token\ndata: {\"delta\":\"Ho\"}\n\nevent: done\ndata: {\"model\":\"m\"}\n"
  let lines = AsyncStream<String> { c in for l in text.split(separator: "\n", omittingEmptySubsequences: false) { c.yield(String(l)) }; c.finish() }
  var got: [SSEEvent] = []
  for try await e in SSEReader.events(lines) { got.append(e) }
  #expect(got == [SSEEvent(type: "step", data: ["stage": "ai"]), SSEEvent(type: "token", data: ["delta": "Ho"]), SSEEvent(type: "done", data: ["model": "m"])])
}

@Test func serverChecks() {
  let base = URL(string: "https://x.es")!
  #expect(ServerInfo(["app": "financeBites", "mode": "full", "api": [1], "signup": "open"]).problem(base: base, build: 1) == nil)
  #expect(ServerInfo(["app": "financeBites", "mode": "lite", "api": []]).problem(base: base, build: 1)?.contains("Lite") == true)
  #expect(ServerInfo(["app": "financeBites", "mode": "full", "api": [1], "setupNeeded": true]).problem(base: base, build: 1)?.contains("https://x.es/setup") == true)
  #expect(ServerInfo(["app": "financeBites", "mode": "full", "api": [1], "minimumBuild": 5]).problem(base: base, build: 1) == "Actualiza la app para conectarte a ese servidor.")
}
