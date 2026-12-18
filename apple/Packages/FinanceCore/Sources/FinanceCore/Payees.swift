import Foundation

// The parts of analysis.ts the movement and payee pages need on the device (server mode asks the server's routes):
// who a movement is with, a payee's history and rhythm, a movement's bucket, and the user's own categories (money.ts).
// Fixture: money.json `payees`, `cadence`, `payeeHistory`, `bucketOf`, `userCategories`.

/// Who a movement is with, as shown: its counterparty, else its description.
public func payeeOf(_ t: Txn) -> String { jsSlice(jsTrim(t.counterparty).isEmpty ? jsTrim(t.description) : jsTrim(t.counterparty), 80) }

private let NOISE: Set<String> = ["compra", "compras", "pago", "pagos", "cargo", "abono", "recibo", "adeudo", "domiciliacion", "tarj", "tarjeta",
  "card", "purchase", "payment", "en", "de", "del", "la", "el", "los", "las", "con", "ref", "sepa", "transf", "transferencia", "contactless",
  "sl", "slu", "sa", "sau", "sl.", "ab", "ltd", "inc", "gmbh", "bv", "srl", "www", "com", "es", "eu"]

/// A payee reduced for grouping: «MERCADONA, S.A.» and «Mercadona SA» are one; card numbers, references and dates go.
public func merchantKey(_ t: Txn) -> String {
  let kept = String(String.UnicodeScalarView(jsFold(payeeOf(t)).unicodeScalars.map { s in
    (s >= "a" && s <= "z") || (s >= "0" && s <= "9") || s == "&" || s == "+" || s == " " ? s : " "
  }))
  return kept.split(separator: " ").map(String.init)
    .filter { $0.utf16.count > 1 && !$0.contains(where: \.isNumber) && !NOISE.contains($0) }
    .prefix(2).joined(separator: " ")
}

/// A payee's key for its page and its history: merchantKey, else the payee as written.
public func payeeKey(_ t: Txn) -> String { let k = merchantKey(t); return k.isEmpty ? payeeOf(t) : k }

/// The payee keys that are one company with `key`, among `keys`: a one-word key is a company as a bank or card names it
/// («uber»), so it and every key that starts with it («uber eats») go together, from whichever account. ponytail: a
/// one-word key that's a common word gathers unrelated payees; a profile's website or contact is the precise way.
public func companyKeys(_ keys: some Sequence<String>, _ key: String) -> [String] {
  var seen = Set<String>()
  let all = keys.filter { seen.insert($0).inserted }
  let head = String(key.split(separator: " ", omittingEmptySubsequences: false).first ?? "")
  guard !head.isEmpty, seen.contains(head) else { return [key] }
  return all.filter { $0 == head || $0.utf16.starts(with: (head + " ").utf16) }
}

/// Whether a payee key, among `keys`, is of the same company as one of `named` (companyKeys turned around, to test every
/// movement of a search at once): one of them, or one whose first word is a one-word key among `keys` that heads one.
public func sameCompany(as named: Set<String>, among keys: Set<String>) -> (String) -> Bool {
  func head(_ k: String) -> Substring { k.prefix { $0 != " " } }
  let heads = Set(named.map(head).filter { !$0.isEmpty && keys.contains(String($0)) })
  return { named.contains($0) || heads.contains(head($0)) }
}

/// The movements like `ids` (the same payee: `keysOf`, analysis.ts payeeKeys) that giving them `category` and the
/// secondary `subcategories` would change, newest first: what to offer filing the same way (similarTxns).
public func similarTxns(_ ts: [Txn], _ ids: [String], category: String?, subcategories: [String] = [], keysOf: (String) -> [String]) -> [Txn] {
  let picked = Set(ids)
  let keys = Set(ts.filter { picked.contains($0.id) }.flatMap { t in payeeKey(t).isEmpty ? [] : keysOf(payeeKey(t)) })
  func differs(_ t: Txn) -> Bool {
    (category != nil && (t.category ?? "") != category) || subcategories.contains { !(t.subcategories ?? []).contains($0) }
  }
  return ts.enumerated().filter { !picked.contains($0.element.id) && keys.contains(payeeKey($0.element)) && differs($0.element) }
    .sorted { ($0.element.bookingDate, $1.offset) > ($1.element.bookingDate, $0.offset) }.map(\.element)
}

/// What merchants' own categories (`merchants`: those with `applyAll`, the first category main) do to their movements
/// (`keysOf`): one without a category gets the first as main and the rest as secondary; one with a category keeps it
/// and gets them all as secondary. → the movements that change, in order: a main category, and the secondaries
/// (merchantCategories).
public func merchantCategories(_ ts: [Txn], _ merchants: [(key: String, categories: [String])], keysOf: (String) -> [String])
  -> [(id: String, category: String?, subcategories: [String])] {
  var out: [(id: String, category: String?, subcategories: [String])] = []
  var done = Set<String>()
  for m in merchants {
    guard let main = m.categories.first else { continue }
    let keys = Set(keysOf(m.key))
    for t in ts where !done.contains(t.id) && keys.contains(payeeKey(t)) {
      let had = t.subcategories ?? [], current = t.category.flatMap { $0.isEmpty ? nil : $0 }
      let category = current ?? main
      var subs: [String] = []
      for s in had + (current == nil ? Array(m.categories.dropFirst()) : m.categories) where s != category && !subs.contains(s) { subs.append(s) }
      guard category != t.category || subs != had else { continue }
      done.insert(t.id)
      out.append((t.id, category != t.category ? category : nil, subs))
    }
  }
  return out
}

/// transfer: own money moving (not counted); saving: put into savings or investments; income; spending.
public enum Bucket: String, Codable, Sendable { case income, spending, saving, transfer }

public func bucketOf(_ t: Txn, _ cat: String?) -> Bucket {
  if t.kind == .transfer || cat == "transferencias" { return .transfer }
  if cat == "ahorro" || cat == "inversion" || t.kind == .buy || t.kind == .sell { return .saving }
  if cat == "ingresos" || t.kind == .dividend || (t.kind == .interest && t.amount > 0) || (cat == nil && t.amount > 0) { return .income }
  return .spending
}

// MARK: - Rhythm

public enum Every: String, Codable, Sendable, CaseIterable { case week, month, quarter, year }
/// Each rhythm: the gaps it takes (days), how many a month, and how many charges it needs.
private let EVERY: [(Every, Double, Double, Double, Int)] = [(.week, 6, 8, 52.0 / 12, 4), (.month, 26, 35, 1, 3), (.quarter, 84, 97, 1.0 / 3, 3), (.year, 350, 380, 1.0 / 12, 2)]

public struct Cadence: Sendable, Equatable {
  public let every: Every, perMonth: Double, gap: Double, amount: Double, active: Bool, next: String
  public let change: (from: Double, to: Double)?
  public static func == (a: Cadence, b: Cadence) -> Bool {
    a.every == b.every && a.perMonth == b.perMonth && a.gap == b.gap && a.amount == b.amount && a.active == b.active && a.next == b.next
      && a.change?.from == b.change?.from && a.change?.to == b.change?.to
  }
}

func median(_ xs: [Double]) -> Double {
  let s = xs.sorted()
  guard !s.isEmpty else { return .nan }
  return s.count % 2 == 1 ? s[(s.count - 1) / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
}

/// How often charges come (oldest first, one a day, positive amounts): at a steady interval for about the same
/// amount. `active`: still coming (the last within 1.6 intervals); `next`: when the next one should come.
public func cadence(_ rs: [(date: String, amount: Double)], today: String) -> Cadence? {
  guard rs.count >= 2 else { return nil }
  let day = { (d: String) in Double(dayNumber(String(d.prefix(10))) ?? 0) }
  let gaps = (1..<rs.count).map { day(rs[$0].date) - day(rs[$0 - 1].date) }
  let gap = median(gaps)
  guard let every = EVERY.first(where: { gap >= $0.1 && gap <= $0.2 }), rs.count >= every.4 else { return nil }
  let amounts = rs.map(\.amount)
  let steady = { (xs: [Double], m: Double, by: Double) in Double(xs.filter { abs($0 - m) <= m * by }.count) >= (Double(xs.count) * 0.7).rounded(.up) }
  guard steady(gaps, gap, 0.25), steady(amounts, median(amounts), 0.2) else { return nil }
  let last = rs[rs.count - 1].date
  let amount = amounts[amounts.count - 1], before = amounts[amounts.count - 2], earlier = amounts.count >= 3 ? amounts[amounts.count - 3] : before
  let changed = abs(amount - before) > before * 0.01 && abs(before - earlier) <= earlier * 0.01
  return Cadence(every: every.0, perMonth: every.3, gap: gap, amount: amount, active: day(today) - day(last) <= gap * 1.6,
                 next: dayString(Int(day(last) + jsRound(gap))), change: changed ? (before, amount) : nil)
}

// MARK: - A payee's history

public struct PayeeHistory: Codable, Sendable, Equatable {
  public struct Bin: Codable, Sendable, Equatable, Identifiable {
    public var month: String?, week: String?
    public var out: Int, `in`: Int, count: Int
    public var id: String { month ?? week ?? "" }
  }
  public struct Next: Codable, Sendable, Equatable { public var date: String, amount: Int }
  public var key: String, payee: String, category: String?, currency: String, count: Int
  /// Money to them and from them, positive minor units of `currency`.
  public var out: Int, `in`: Int
  /// The way most of the money goes; `average`, `thisYear` and `next` are of that way.
  public var dir: String, average: Int, thisYear: Int, first: String, last: String
  public var months: [Bin], weeks: [Bin]?
  public var every: Every?, active: Bool?, next: Next?, yearly: Int?
  /// Newest first.
  public var ids: [String]
}

/// One payee's movements (those with the same payeeKey) → totals, month by month (and week by week), how often they
/// come and the next one, in the currency of the newest (analysis.ts payeeHistory).
public func payeeHistory(_ ts: [Txn], today: String) -> PayeeHistory? {
  let newest = ts.sorted { a, b in a.bookingDate != b.bookingDate ? a.bookingDate > b.bookingDate : a.id > b.id }
  guard let head = newest.first else { return nil }
  let list = newest.filter { $0.currency == head.currency }
  let out = list.filter { $0.amount < 0 }.reduce(0) { $0 - $1.amount }
  let into = list.filter { $0.amount > 0 }.reduce(0) { $0 + $1.amount }
  let dir = out >= into ? "out" : "in"
  let main = list.filter { dir == "out" ? $0.amount < 0 : $0.amount > 0 }
  let first = list[list.count - 1].bookingDate
  let now = String(today.prefix(7))
  var months: [PayeeHistory.Bin] = []
  var m = max(String(first.prefix(7)), shiftMonth(now, -35))
  while m <= now { months.append(.init(month: m, out: 0, in: 0, count: 0)); m = shiftMonth(m, 1) }
  let at = Dictionary(uniqueKeysWithValues: months.enumerated().map { ($1.month!, $0) })
  for t in list {
    guard let i = at[String(t.bookingDate.prefix(7))] else { continue }
    months[i].count += 1
    if t.amount < 0 { months[i].out -= t.amount } else { months[i].in += t.amount }
  }
  // One a day, oldest first, for cadence.
  var days: [Txn] = []
  for t in main.reversed() where days.last?.bookingDate != t.bookingDate { days.append(t) }
  let c = cadence(days.map { ($0.bookingDate, Double(abs($0.amount))) }, today: today)
  let dn = { (d: String) in dayNumber(String(d.prefix(10))) ?? 0 }
  let span = max(1, dn(today) - dn(first))
  var weeks: [PayeeHistory.Bin]?
  if c?.every == .week || (main.count >= 8 && Double(span) / Double(main.count) < 14) {
    let n = dn(today)
    let start = n - ((n + 3) % 7 + 7) % 7 - 25 * 7
    var w = (0..<26).map { PayeeHistory.Bin(week: dayString(start + $0 * 7), out: 0, in: 0, count: 0) }
    for t in list {
      let d = dn(t.bookingDate) - start
      guard d >= 0, d / 7 < 26 else { continue }
      w[d / 7].count += 1
      if t.amount < 0 { w[d / 7].out -= t.amount } else { w[d / 7].in += t.amount }
    }
    weeks = w
  }
  let lastThree = main.prefix(3).map { Double(abs($0.amount)) }
  let size = main.reduce(0) { $0 + abs($1.amount) }
  var h = PayeeHistory(
    key: payeeKey(head), payee: payeeOf(head), category: (head.category ?? "").isEmpty ? nil : head.category, currency: head.currency, count: list.count,
    out: out, in: into, dir: dir, average: Int(jsRound(Double(size) / Double(max(1, main.count)))),
    thisYear: main.filter { $0.bookingDate.hasPrefix(String(today.prefix(4))) }.reduce(0) { $0 + abs($1.amount) },
    first: first, last: head.bookingDate, months: months, weeks: weeks, ids: list.map(\.id))
  if let c {
    h.every = c.every; h.active = c.active
    if c.active {
      h.next = .init(date: c.next, amount: Int(jsRound(median(lastThree))))
      h.yearly = Int(jsRound(median(lastThree) * c.perMonth * 12))
    }
  }
  return h
}

/// 'YYYY-MM' moved by n months.
public func shiftMonth(_ ym: String, _ n: Int) -> String {
  let total = (Int(ym.prefix(4)) ?? 0) * 12 + (Int(ym.dropFirst(5).prefix(2)) ?? 1) - 1 + n
  let y = Int((Double(total) / 12).rounded(.down)), mo = total - y * 12 + 1
  return String(format: "%04d-%02d", y, mo)
}

// MARK: - The user's own categories (money.ts)

/// A category's id from its name: «Mascotas y veterinario» → 'mascotas-y-veterinario'.
public func categoryId(_ label: String) -> String {
  let folded = jsFold(label)
  var id = ""
  for s in folded.unicodeScalars {
    if (s >= "a" && s <= "z") || (s >= "0" && s <= "9") { id.unicodeScalars.append(s) } else if !id.hasSuffix("-") { id += "-" }
  }
  while id.hasPrefix("-") { id.removeFirst() }
  while id.hasSuffix("-") { id.removeLast() }
  id = String(id.prefix(40))
  while id.hasSuffix("-") { id.removeLast() }
  return id
}

/// The user's own categories as sent or stored → the ones kept: a name (≤ 40), its id, a Lucide icon (`i-lucide-tag` by
/// default) and a colour (CATEGORY_COLORS) if it has one. The id comes from the name, or is the one sent: a renamed
/// category keeps the id its movements are filed under. Neither its id nor its name's may be one the app has or another
/// one's; up to 50.
public func cleanCategories(_ x: JSONValue?) -> [TxnCategory] {
  var out: [TxnCategory] = []
  var taken = Set(TXN_CATEGORIES.map(\.id))
  for c in x?.array ?? [] {
    let label = jsSlice(jsTrim(jsString(c["label"] ?? .null).isEmpty || c["label"] == nil || c["label"] == .null ? "" : jsString(c["label"]!))
      .split(whereSeparator: { $0.isWhitespace }).joined(separator: " "), 40)
    let name = categoryId(label)
    let id = c["id"]?.string.flatMap { $0.count <= 40 && $0.wholeMatch(of: /[a-z0-9]+(-[a-z0-9]+)*/) != nil ? $0 : nil } ?? name
    let icon = c["icon"]?.string.flatMap { $0.wholeMatch(of: /i-lucide-[a-z0-9-]{1,40}/) != nil ? $0 : nil } ?? "i-lucide-tag"
    let color = c["color"]?.string.flatMap { CATEGORY_COLORS.contains($0) ? $0 : nil }
    if !name.isEmpty, !taken.contains(id), !taken.contains(name) {
      out.append(TxnCategory(id: id, label: label, icon: icon, color: color))
      taken.formUnion([id, name])
    }
  }
  return Array(out.prefix(50))
}
