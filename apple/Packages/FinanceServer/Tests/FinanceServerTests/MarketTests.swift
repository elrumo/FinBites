import FinanceServer
import Testing

@Test func symbols() {
  for s in ["IBM", "BRK.B", "^IBEX", "EURUSD=X", "SAN.MC", "A-B_C"] { #expect(MarketClient.isSymbol(s), "\(s)") }
  for s in ["", "IBM US", "ÑAN", "A/B", String(repeating: "A", count: 21)] { #expect(!MarketClient.isSymbol(s), "\(s)") }
}
