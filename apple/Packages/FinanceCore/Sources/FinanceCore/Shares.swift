import Foundation

// ← shared/utils/shares.ts, plus toQuote and closes from server/utils/market.ts (the app calls Yahoo itself in device
// mode). ESPP bought with deductions and RSU received in kind, priced at the payslip month's close.

public struct PricePoint: Sendable, Hashable, Codable {
  public var date: String
  public var close: Double
  public var eur: Double
  public var json: JSONValue { ["date": .string(date), "close": .number(close), "eur": .number(eur)] }
}

/// A symbol's live price and closes, in its currency and in euros. `rate` = euros for 1 unit of its currency now.
public struct Quote: Sendable, Hashable, Codable {
  public var symbol, name, exchange, currency: String
  public var price, eur, rate: Double
  public var time: String
  public var points: [PricePoint]
  public var json: JSONValue {
    ["symbol": .string(symbol), "name": .string(name), "exchange": .string(exchange), "currency": .string(currency),
     "price": .number(price), "eur": .number(eur), "rate": .number(rate), "time": .string(time),
     "points": .array(points.map(\.json))]
  }
}

public struct Lot: Sendable, Hashable {
  public enum Kind: String, Sendable, Codable { case espp, rsu }
  public var year, month: Int
  public var kind: Kind
  public var cost: Double
  /// What it was worth at the market price when it came: the cost, and for ESPP the cost / (1 − discount).
  public var market: Double
  public var price: PricePoint?
  public var shares, value: Double
  public var json: JSONValue {
    ["year": JSONValue(year), "month": JSONValue(month), "kind": .string(kind.rawValue), "cost": .number(cost),
     "market": .number(market), "price": price?.json, "shares": .number(shares), "value": .number(value)]
  }
}

/// One lot per payslip with ESPP deductions or RSU in kind. Without a price, shares and value are NaN.
/// `esppDiscount` (%): ESPP shares cost that much less than the close. `market` needs no price (100 € at 15 % = 117,65 €).
public func lots(_ ps: [Payslip], _ q: Quote?, _ esppDiscount: Double = 0) -> [Lot] {
  stableSorted(ps, by: byPeriod).flatMap { p -> [Lot] in
    let month = "\(p.year)-\(p.month < 10 ? "0" : "")\(p.month)"
    let price = q?.points.last { String($0.date.prefix(7)) <= month }
    func lot(_ kind: Lot.Kind, _ cost: Double) -> [Lot] {
      if cost < 0.005 { return [] }
      let paid = kind == .espp ? 1 - esppDiscount / 100 : 1 // of the market price
      let shares = price.map { cost / ($0.eur * paid) } ?? .nan
      return [Lot(year: p.year, month: p.month, kind: kind, cost: cost, market: cost / paid, price: price, shares: shares,
                  value: shares * (q?.eur ?? .nan))]
    }
    let shares = p.items.filter { tagOf($0) == .shares }
    return lot(.espp, sum(shares) { $0.deduction }) + lot(.rsu, sum(shares) { $0.earning })
  }
}

/// Lots added up: ESPP put in (`espp`) and what it bought at the market price (`esppMarket`), RSU received, shares, the
/// average price paid in the share's currency, value and gain.
public struct Holding: Sendable, Hashable {
  public var espp, esppMarket, rsu, shares, value, gain, pct, avg: Double
  public var fields: [(String, JSONValue?)] {
    [("espp", .number(espp)), ("esppMarket", .number(esppMarket)), ("rsu", .number(rsu)), ("shares", .number(shares)), ("value", .number(value)),
     ("gain", .number(gain)), ("pct", .number(pct)), ("avg", .number(avg))]
  }
  public var json: JSONValue { .object(JSONObject(fields)) }
}

public func holding(_ ls: [Lot]) -> Holding {
  let priced = ls.filter { $0.price != nil }
  let shares = sum(priced) { $0.shares }
  let value = sum(priced) { $0.value }
  let cost = sum(priced) { $0.cost }
  return Holding(espp: sum(ls) { $0.kind == .espp ? $0.cost : 0 }, esppMarket: sum(ls) { $0.kind == .espp ? $0.market : 0 },
                 rsu: sum(ls) { $0.kind == .rsu ? $0.cost : 0 },
                 shares: shares, value: value, gain: value - cost, pct: jsTruthy(cost) ? (value - cost) / cost * 100 : 0,
                 avg: jsTruthy(shares) ? sum(priced) { $0.cost / $0.price!.eur * $0.price!.close } / shares : 0)
}

/// A holding's figures at today's price, NaN without a quote (instead of 0: nothing priced), for the AI's cards and widgets.
public func quoted(_ h: Holding, _ q: Quote?) -> Holding {
  guard q == nil else { return h }
  var h = h
  h.shares = .nan; h.value = .nan; h.gain = .nan; h.pct = .nan; h.avg = .nan
  return h
}

/// One holding per year with lots, newest first.
public func holdingsByYear(_ ls: [Lot]) -> [(year: Int, holding: Holding)] {
  var years: [Int] = []
  for l in ls where !years.contains(l.year) { years.append(l.year) }
  return years.sorted(by: >).map { y in (y, holding(ls.filter { $0.year == y })) }
}

/// A chart's closes by the exchange's own day (YYYY-MM-DD), oldest first.
public func closes(_ c: JSONValue) -> [(date: String, close: Double)] {
  var cal = Calendar(identifier: .gregorian)
  cal.timeZone = c["meta"]?["exchangeTimezoneName"]?.string.flatMap(TimeZone.init(identifier:)) ?? TimeZone(identifier: "UTC")!
  var out: [(date: String, close: Double)] = []
  let closes = c["indicators"]?["quote"]?[0]?["close"]?.array ?? []
  for (i, t) in (c["timestamp"]?.array ?? []).enumerated() {
    guard i < closes.count, let close = closes[i].number, let t = t.number else { continue }
    let d = cal.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: t))
    let day = String(format: "%04d-%02d-%02d", d.year!, d.month!, d.day!)
    if let j = out.firstIndex(where: { $0.date == day }) { out[j].close = close } else { out.append((day, close)) }
  }
  return out
}

/// `new Date(ms).toISOString()`.
public func isoString(_ date: Date) -> String {
  var cal = Calendar(identifier: .gregorian)
  cal.timeZone = TimeZone(identifier: "UTC")!
  let d = cal.dateComponents([.year, .month, .day, .hour, .minute, .second, .nanosecond], from: date)
  let ms = Int((date.timeIntervalSince1970 * 1000).rounded(.down)) % 1000
  return String(format: "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ", d.year!, d.month!, d.day!, d.hour!, d.minute!, d.second!,
                (ms + 1000) % 1000)
}

/// A price chart and its currency's chart against the euro (none for euros) → the Quote the app and the assistant use.
public func toQuote(_ c: JSONValue, fx: JSONValue? = nil) -> Quote {
  let m = c["meta"] ?? .null
  let currency = m["currency"]?.string ?? ""
  // Prices in pence or cents (GBp, ZAc): the rate is per pound or rand.
  let minor: Double = currency.wholeMatch(of: #/[A-Z]{2}[a-z]/#) != nil ? 100 : 1
  let rates = fx.map(closes) ?? []
  func rateAt(_ day: String) -> Double { fx == nil ? 1 : rates.last { $0.date <= day }?.close ?? .nan }
  let rate = (fx?["meta"]?["regularMarketPrice"]?.number ?? 1) / minor
  let price = m["regularMarketPrice"]?.number ?? .nan
  func text(_ keys: String...) -> String { keys.lazy.compactMap { m[$0]?.string }.first { !$0.isEmpty } ?? "" }
  return Quote(symbol: text("symbol"), name: text("longName", "shortName", "symbol"),
               exchange: text("fullExchangeName", "exchangeName"), currency: currency, price: price, eur: price * rate,
               rate: rate, time: isoString(Date(timeIntervalSince1970: m["regularMarketTime"]?.number ?? 0)),
               points: closes(c).map { PricePoint(date: $0.date, close: $0.close, eur: $0.close * rateAt($0.date) / minor) }
                 .filter { $0.eur.isFinite })
}
