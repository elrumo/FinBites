import FinanceCore
import Foundation

/// Yahoo Finance's public endpoints, from the app (AI.md, "Market data"): server/utils/market.ts's `quote` and
/// `searchSymbols`. An unofficial API: callers show "No se pudo consultar la cotización" on failure and keep going.
public actor MarketClient {
  public static let shared = MarketClient()

  public struct Failure: Error, LocalizedError, Sendable {
    public let message: String
    public var errorDescription: String? { message }
  }
  public struct Symbol: Sendable, Hashable { public let symbol, name, exchange, type: String }
  public enum Interval: String, Sendable { case day = "1d", week = "1wk", month = "1mo" }

  private let yahoo = URL(string: "https://query1.finance.yahoo.com")!
  private var memo: [String: (at: Date, value: JSONValue)] = [:]
  private let session: URLSession

  public init(session: URLSession = .shared) { self.session = session }

  /// Valid tickers: `^[\w.\-^=]{1,20}$`.
  public static func isSymbol(_ s: String) -> Bool { s.wholeMatch(of: #/[\w.\-^=]{1,20}/#.asciiOnlyWordCharacters()) != nil }

  /// Live price and closes (monthly since it listed, or `interval` from `from` to `to`, YYYY-MM-DD), in its currency
  /// and in euros.
  public func quote(_ symbol: String, interval: Interval = .month, from: String? = nil, to: String? = nil) async throws -> Quote {
    let symbol = symbol.trimmingCharacters(in: .whitespaces).uppercased()
    guard Self.isSymbol(symbol) else { throw Failure(message: String(localized: "Símbolo no válido")) }
    let p1 = try from.map(seconds) ?? 0
    let p2 = try to.map { try seconds($0) + 86_400 } ?? Int(Date().timeIntervalSince1970)
    func chart(_ s: String) async throws -> JSONValue {
      let path = "/v8/finance/chart/\(s.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: ".-^=_"))) ?? s)"
      guard let c = try await get(path, ["interval": interval.rawValue, "period1": String(p1), "period2": String(p2)])["chart"]?["result"]?[0]
      else { throw Failure(message: String(localized: "Ese símbolo no existe o no tiene datos")) }
      return c
    }
    let c = try await chart(symbol)
    let currency = (c["meta"]?["currency"]?.string ?? "EUR").uppercased()
    return toQuote(c, fx: currency == "EUR" ? nil : try await chart("\(currency)EUR=X"))
  }

  /// Symbols whose name matches, e.g. "Apple" → AAPL.
  public func searchSymbols(_ text: String) async throws -> [Symbol] {
    let quotes = try await get("/v1/finance/search", ["q": String(text.prefix(60)), "quotesCount": "8", "newsCount": "0"])["quotes"]?.array ?? []
    return quotes.compactMap { q in
      guard let s = q["symbol"]?.string else { return nil }
      return Symbol(symbol: s, name: q["longname"]?.string ?? q["shortname"]?.string ?? "", exchange: q["exchDisp"]?.string ?? "",
                    type: q["quoteType"]?.string ?? "")
    }
  }

  private func seconds(_ day: String) throws -> Int {
    guard day.wholeMatch(of: #/\d{4}-\d{2}-\d{2}/#) != nil, let d = parseISODate(day + "T00:00:00Z") else {
      throw Failure(message: "Fecha no válida: \(day) (YYYY-MM-DD)")
    }
    return Int(d.timeIntervalSince1970)
  }

  /// One GET, remembered for 5 minutes.
  private func get(_ path: String, _ query: [String: String]) async throws -> JSONValue {
    var c = URLComponents(url: yahoo.appending(path: path, directoryHint: .notDirectory), resolvingAgainstBaseURL: false)!
    c.percentEncodedPath = path
    c.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
    let key = c.url!.absoluteString
    if let hit = memo[key], Date().timeIntervalSince(hit.at) < 300 { return hit.value }
    if memo.count > 200 { memo.removeAll() }
    var req = URLRequest(url: c.url!, timeoutInterval: 10)
    req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
                 forHTTPHeaderField: "User-Agent")
    let (data, res): (Data, URLResponse)
    do { (data, res) = try await session.data(for: req) } catch { throw Failure(message: String(localized: "No se pudo consultar Yahoo Finance")) }
    let status = (res as? HTTPURLResponse)?.statusCode ?? 0
    let body = (try? JSONValue.parse(data)) ?? [:]
    if status == 404 || body["chart"]?["error"]?["code"] == "Not Found" { throw Failure(message: String(localized: "Ese símbolo no existe o no tiene datos")) }
    guard (200..<300).contains(status) else { throw Failure(message: String(localized: "Yahoo Finance respondió \(status)")) }
    memo[key] = (Date(), body)
    return body
  }
}
