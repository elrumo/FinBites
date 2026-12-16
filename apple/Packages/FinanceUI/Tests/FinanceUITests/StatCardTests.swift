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
