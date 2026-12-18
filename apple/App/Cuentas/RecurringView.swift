import Charts
import FinanceCore
import FinanceData
import FinanceUI
import SwiftUI

/// Pagos periódicos (GET /api/recurring, shared/utils/analysis.ts recurringView): those found by their rhythm, those
/// the user marked and those they added by hand (a subscription, PUT /api/recurring/own), what they cost a month and a
/// year, the next ones, month by month and year by year, and a calendar where any payment of a day can be marked as
/// recurring (PUT /api/recurring) or a new one added. Needs the server, like Análisis.
struct RecurringView: View {
  @Environment(AppModel.self) private var model
  @State private var calendar = false
  @State private var editing: SubscriptionDraft?

  var body: some View {
    LiveJSON(path: "/api/recurring") { r, reload in
      let mark = { (key: String, every: JSONValue) in Task { await model.markRecurring(key, every) } }
      // One the user added: its editor (it has no movements to show).
      let edit = { (key: String) in editing = (r["items"]?.array ?? []).first { $0["key"]?.string == key }.map(SubscriptionDraft.init) }
      ScrollView {
        VStack(spacing: 20) {
          Picker("Vista", selection: $calendar) {
            Label("Lista", systemImage: "list.bullet").tag(false)
            Label("Calendario", systemImage: "calendar").tag(true)
          }
          .pickerStyle(.segmented)
          .labelsHidden()
          if calendar {
            RecurringCalendar(r: r, mark: { mark($0, $1) }, edit: edit, add: { editing = SubscriptionDraft(start: $0) })
          } else {
            RecurringSummary(r: r)
            RecurringByAccount(items: r["items"]?.array ?? [])
            Upcoming(list: r["upcoming"]?.array ?? [], items: r["items"]?.array ?? [], edit: edit)
            RecurringHistory(months: r["months"]?.array ?? [], years: r["years"]?.array ?? [])
            RecurringList(r: r, mark: { mark($0, $1) }, edit: edit)
          }
        }
        .padding()
        .frame(maxWidth: 900)
        .frame(maxWidth: .infinity)
      }
      .background(Color.canvas)
      .refreshable { await reload() }
      .onChange(of: model.recurringChanges) { Task { await reload() } }
      .sectionToolbar {
        ToolbarItem(placement: .primaryAction) { RemindersButton(r: r) }
        ToolbarItem(placement: .primaryAction) {
          Button("Añadir un pago periódico", systemImage: "plus") { editing = SubscriptionDraft(start: String(isoString(.now).prefix(10))) }
        }
      }
      .sheet(item: $editing) { SubscriptionEditor(d: $0, rules: r["rules"]) { await reload() } }
    }
    .sectionTitle("Pagos periódicos")
  }
}

extension AppModel {
  /// How often a payee's payments come, `.null` for not a recurring payment, "auto" for as the app finds it
  /// (PUT /api/recurring), and what counts as it (`more`: amounts, keys, from; only those sent change); the screens that
  /// show them then read them again.
  func markRecurring(_ key: String, _ every: JSONValue, _ more: [(String, JSONValue?)] = []) async {
    guard let s = store as? ServerStore else { return }
    do {
      _ = try await s.web("PUT", "/api/recurring", json: .object(JSONObject([("key", .string(key)), ("every", every)] + more)))
      recurringChanges += 1
    } catch {
      toast = Toast(text: error.localizedDescription, isError: true)
    }
  }
}

private func cents(_ v: JSONValue?) -> Int { Int(v?.number ?? 0) }

/// "Mensual" and the others, in the order of the menu.
let EVERY_LABELS: [(String, LocalizedStringResource)] = [("week", "Semanal"), ("month", "Mensual"), ("quarter", "Trimestral"), ("year", "Anual")]
func everyLabel(_ e: String?) -> String { EVERY_LABELS.first { $0.0 == e }.map { String(localized: $0.1) } ?? "" }

/// Hoy, Mañana, «En 3 días» within a week; the date after that.
func when(_ day: String, today: String) -> String {
  guard let d = dayNumber(day), let t = dayNumber(today) else { return day }
  switch d - t {
  case 0: return String(localized: "Hoy")
  case 1: return String(localized: "Mañana")
  case 2...7: return String(localized: "En \(d - t) días")
  default: return shortDay(day)
  }
}

/// The menu's items for one payee: how often it comes, not recurring, or back to what the app finds.
@MainActor @ViewBuilder func recurringItems(every: String?, said: JSONValue?, _ mark: @escaping @MainActor (JSONValue) -> Void) -> some View {
  ForEach(EVERY_LABELS, id: \.0) { e, label in
    Button { mark(.string(e)) } label: {
      if every == e { Label(String(localized: label), systemImage: "checkmark") } else { Text(label) }
    }
  }
  if every != nil {
    Divider()
    Button("No es un pago periódico", systemImage: "xmark", role: .destructive) { mark(.null) }
  }
  if said != nil {
    Button("Como lo detecta la app", systemImage: "arrow.uturn.backward") { mark(.string("auto")) }
  }
}

/// What leaves each account a month in recurring payments (each one's `account`: its last charge's, or the one the user
/// said for one they added), most first, those with none last; a tap opens the account.
private struct RecurringByAccount: View {
  let items: [JSONValue]
  @Environment(AppModel.self) private var model

  var body: some View {
    let known = Set(model.store.accounts.map(\.id))
    let sums = Dictionary(grouping: items) { i in i["account"]?.string.flatMap { known.contains($0) ? $0 : nil } ?? "" }
      .map { (id: $0.key, monthly: $0.value.reduce(0) { $0 + cents($1["monthly"]) }, count: $0.value.count) }
      .sorted { ($0.id.isEmpty ? 1 : 0, -$0.monthly) < ($1.id.isEmpty ? 1 : 0, -$1.monthly) }
    let top = max(1, sums.map(\.monthly).max() ?? 1)
    if sums.contains(where: { !$0.id.isEmpty }) {
      VStack(alignment: .leading, spacing: 14) {
        SectionHeader(title: String(localized: "Por cuenta"), hint: String(localized: "Lo que sale de cada una al mes"))
        ForEach(sums, id: \.id) { s in
          let a = model.store.accounts.first { $0.id == s.id }
          Button { model.openAccount = a?.id } label: {
            HStack(spacing: 12) {
              IconBadge(lucide: a?.type.icon ?? "i-lucide-circle-help", tint: a == nil ? .secondary : .accentColor)
              VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                  Text(verbatim: a?.shownName ?? String(localized: "Sin cuenta")).font(.body.weight(.medium)).lineLimit(1)
                  Spacer(minLength: 8)
                  MoneyText(minor: s.monthly).font(.body.weight(.semibold))
                }
                ProgressView(value: Double(s.monthly), total: Double(top)).tint(a == nil ? .secondary : .accentColor)
                Text("\(s.count) pagos").font(.footnote).foregroundStyle(.secondary)
              }
            }
            .contentShape(.rect)
          }
          .buttonStyle(.plain)
          .disabled(a == nil)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .cardStyle()
    }
  }
}

private struct RecurringSummary: View {
  let r: JSONValue
  var body: some View {
    let monthly = cents(r["monthly"])
    let n = r["items"]?.array?.count ?? 0
    VStack(alignment: .leading, spacing: 6) {
      Text("Al mes").font(.subheadline).foregroundStyle(.secondary)
      MoneyText(minor: monthly).font(.largeTitle.weight(.bold)).contentTransition(.numericText())
      Text("\(fmtMoney(monthly * 12)) al año en \(n) pagos periódicos").font(.footnote).foregroundStyle(.secondary).privateAmount()
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .cardStyle()
  }
}

/// The next 90 days', soonest first, by month with what each month's add up to: each with its avatar, when (in orange
/// within two days), the account it comes out of and what it costs; a tap opens its payee's page, or the editor of one
/// the user added. 6 of them, or all.
private struct Upcoming: View {
  let list: [JSONValue]
  let items: [JSONValue]
  let edit: (String) -> Void
  @Environment(AppModel.self) private var model
  @State private var all = false
  var body: some View {
    if !list.isEmpty {
      let today = String(isoString(.now).prefix(10))
      let item = Dictionary(items.map { ($0["key"]?.string ?? "", $0) }) { a, _ in a }
      let totals = Dictionary(grouping: list) { String(($0["date"]?.string ?? "").prefix(7)) }.mapValues { $0.reduce(0) { $0 + cents($1["amount"]) } }
      let months = (all ? list : Array(list.prefix(6))).reduce(into: [(month: String, rows: [JSONValue])]()) { g, u in
        let m = String((u["date"]?.string ?? "").prefix(7))
        if g.last?.month == m { g[g.count - 1].rows.append(u) } else { g.append((m, [u])) }
      }
      VStack(alignment: .leading, spacing: 16) {
        SectionHeader(title: String(localized: "Próximos pagos"), hint: String(localized: "Los próximos 90 días"))
        ForEach(months, id: \.month) { g in
          VStack(alignment: .leading, spacing: 0) {
            HStack {
              Text(verbatim: monthTitle(g.month).capitalized)
              Spacer()
              MoneyText(minor: totals[g.month] ?? 0)
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.bottom, 4)
            ForEach(Array(g.rows.enumerated()), id: \.offset) { n, u in
              if n > 0 { Divider().padding(.leading, 46) }
              row(u, item[u["key"]?.string ?? ""], today: today)
            }
          }
        }
        if list.count > 6 {
          Button { withAnimation { all.toggle() } } label: {
            if all { Text("Ver menos") } else { Text("Ver los \(list.count - 6) siguientes") }
          }
          .font(.subheadline).buttonStyle(.borderless)
        }
      }
      .cardStyle()
    }
  }

  func row(_ u: JSONValue, _ i: JSONValue?, today: String) -> some View {
    let key = u["key"]?.string ?? "", day = u["date"]?.string ?? ""
    let days = (dayNumber(day) ?? 0) - (dayNumber(today) ?? 0), soon = days <= 2
    let account = i?["account"]?.string.flatMap { a in model.store.accounts.first { $0.id == a }?.shownName }
    return RecurringLink(key: key, edit: edit) {
      HStack(spacing: 12) {
        PayeeAvatar(key: key, icon: model.category(i?["category"]?.string)?.icon ?? "repeat", domain: i?["domain"]?.string)
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: model.payeeName(key: key, u["payee"]?.string ?? "")).font(.body.weight(.medium)).lineLimit(1)
          HStack(spacing: 4) {
            // Past a week, the weekday and day: the month is the group's.
            Text(verbatim: days > 7
              ? (parseISODate(day + "T12:00:00.000Z") ?? .now).formatted(.dateTime.weekday(.wide).day()).capitalized
              : when(day, today: today))
              .foregroundStyle(soon ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
              .fontWeight(soon ? .semibold : nil)
            if let account { Text(verbatim: "· \(account)").foregroundStyle(.secondary) }
          }
          .font(.footnote)
          .lineLimit(1)
        }
        Spacer(minLength: 8)
        MoneyText(minor: cents(u["amount"])).font(.body.weight(.semibold))
      }
      .padding(.vertical, 8)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
  }
}

/// What they cost: the last 24 months, or year by year.
private struct RecurringHistory: View {
  let months: [JSONValue]
  let years: [JSONValue]
  @State private var byYear = false
  @AppStorage("chart.recurring") private var kind = ChartKind.bar
  var body: some View {
    if months.contains(where: { cents($0["total"]) > 0 }) {
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          SectionHeader(title: String(localized: "Lo que te cuestan"), hint: byYear ? String(localized: "Año a año") : String(localized: "Mes a mes"))
          Spacer()
          Picker("Periodo", selection: $byYear) { Text("Meses").tag(false); Text("Años").tag(true) }
            .pickerStyle(.segmented).fixedSize().labelsHidden()
          ChartKindMenu($kind)
        }
        Group {
          if byYear {
            Chart(Array(years.enumerated()), id: \.offset) { _, y in
              KindMark(kind, x: .value("Año", y["year"]?.string ?? ""), y: .value("Importe", Double(cents(y["total"])) / 100))
                .foregroundStyle(Color.accentColor.gradient)
            }
            .chartValues(at: years.map { $0["year"]?.string ?? "" }) { year in
              years.first { $0["year"]?.string == year }.map { ChartValues(year, value: fmtMoney(cents($0["total"]))) }
            }
          } else {
            Chart(Array(months.enumerated()), id: \.offset) { _, m in
              KindMark(kind, x: .value("Mes", midMonth(m["month"]?.string ?? ""), unit: .month),
                       y: .value("Importe", Double(cents(m["total"])) / 100))
                .foregroundStyle(Color.accentColor.gradient)
            }
            .chartXAxis {
              AxisMarks(values: .stride(by: .month, count: 3)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.month(.abbreviated).year(.twoDigits), centered: true)
              }
            }
            .chartValues(at: months.map { midMonth($0["month"]?.string ?? "") }) { d in
              months.first { midMonth($0["month"]?.string ?? "") == d }.map { m in
                ChartValues(monthTitle(m["month"]?.string ?? "").capitalized, value: fmtMoney(cents(m["total"])))
              }
            }
          }
        }
        .frame(height: 200)
        .privateAmount()
      }
      .cardStyle()
    }
  }
}

/// Every one, the most a month first; a long press changes how often or takes it out.
private struct RecurringList: View {
  let r: JSONValue
  let mark: (String, JSONValue) -> Void
  let edit: (String) -> Void
  @Environment(AppModel.self) private var model
  var body: some View {
    let items = r["items"]?.array ?? []
    VStack(alignment: .leading, spacing: 12) {
      SectionHeader(title: String(localized: "Todos"), hint: String(localized: "Los que encuentra la app y los que marcas tú. Mantén pulsado para cambiarlos."))
      if items.isEmpty {
        Text("Aún no hay pagos periódicos: márcalos desde el calendario o añade uno con +.").font(.footnote).foregroundStyle(.secondary)
      }
      ForEach(Array(items.enumerated()), id: \.offset) { _, i in
        let key = i["key"]?.string ?? ""
        RecurringLink(key: key, edit: edit) {
          HStack(spacing: 12) {
            PayeeAvatar(key: key, icon: model.category(i["category"]?.string)?.icon ?? "repeat", domain: i["domain"]?.string)
            VStack(alignment: .leading, spacing: 2) {
              Text(verbatim: model.payeeName(key: key, i["payee"]?.string ?? "")).font(.body.weight(.medium)).lineLimit(1)
              Text("\(everyLabel(i["every"]?.string)) · próximo \(shortDay(i["next"]?.string ?? ""))").font(.footnote).foregroundStyle(.secondary)
              if let c = i["change"], c != .null {
                Text("Ha subido de \(fmtMoney(cents(c["from"]))) a \(fmtMoney(cents(c["to"])))").font(.footnote).foregroundStyle(.orange).privateAmount()
              }
              if i["source"]?.string == "user" {
                Text("Lo marcaste tú").font(.caption2.weight(.medium)).foregroundStyle(.tint)
              } else if i["source"]?.string == "manual" {
                Text("Lo añadiste tú").font(.caption2.weight(.medium)).foregroundStyle(.tint)
              }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
              MoneyText(minor: cents(i["amount"])).font(.body.weight(.semibold))
              if i["every"]?.string != "month" {
                Text("\(fmtMoney(cents(i["monthly"]))) al mes").font(.caption).foregroundStyle(.secondary).privateAmount()
              }
            }
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
          }
          .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
          if i["source"]?.string == "manual" {
            Button("Editar…", systemImage: "pencil") { edit(key) }
          } else {
            recurringItems(every: i["every"]?.string, said: r["rules"]?[key]) { mark(key, $0) }
          }
          ReminderToggle(key: key, r: r)
        }
      }
    }
    .cardStyle()
  }
}

/// A recurring payment of the calendar's month: one due, one of the user's own charged (no movement), or a movement to a
/// recurring payee.
private struct Charge: Identifiable {
  let id: String
  let date: String, key: String, payee: String
  /// What it cost or will cost, positive: in euro cents (for the totals), and as charged.
  let eur: Int
  var amount: Int, currency = "EUR"
  let due: Bool
}

/// A month's days, each with what its recurring payments add up to, shaded the more it is, and a grey dot where only
/// something else went out; the month's total under its name. A day lists what's due and what went out, and any of those
/// can be marked as recurring; under it, every recurring payment of the month.
private struct RecurringCalendar: View {
  let r: JSONValue
  let mark: (String, JSONValue) -> Void
  let edit: (String) -> Void
  let add: (String) -> Void
  @Environment(AppModel.self) private var model
  @State private var month = String(isoString(.now).prefix(7))
  @State private var day = String(isoString(.now).prefix(10))

  var body: some View {
    let items = r["items"]?.array ?? []
    let every = Dictionary(items.map { ($0["key"]?.string ?? "", $0["every"]?.string ?? "") }) { a, _ in a }
    let item = Dictionary(items.map { ($0["key"]?.string ?? "", $0) }) { a, _ in a }
    let due = Dictionary(grouping: r["upcoming"]?.array ?? []) { $0["date"]?.string ?? "" }
    // The user's own ones charged before today: they have no movement to show.
    let done = Dictionary(grouping: (r["past"]?.array ?? []).filter { $0["key"]?.string?.hasPrefix("sub:") == true }) { $0["date"]?.string ?? "" }
    let hidden = Set(model.store.accounts.filter(\.hidden).map(\.id))
    let paid = Dictionary(grouping: model.store.transactions.filter { $0.amount < 0 && $0.bookingDate.hasPrefix(month) && !hidden.contains($0.account) }, by: \.bookingDate)
    let today = String(isoString(.now).prefix(10))
    let cal = Calendar.current
    let first = parseISODate("\(month)-01T12:00:00.000Z") ?? .now
    let days = cal.range(of: .day, in: .month, for: first)?.count ?? 30
    let lead = (cal.component(.weekday, from: first) - cal.firstWeekday + 7) % 7
    let symbols = cal.veryShortStandaloneWeekdaySymbols
    let weekdays = Array(symbols[(cal.firstWeekday - 1)...] + symbols[..<(cal.firstWeekday - 1)])
    let rates: DayRates = model.rates.mapValues { [(day: "", rate: $0)] }
    let of = recurringKey(r["rules"])
    let charges = (due.filter { $0.key.hasPrefix(month) }.values.joined().map { charge($0, due: true) }
      + done.filter { $0.key.hasPrefix(month) }.values.joined().map { charge($0, due: false) }
      + paid.values.joined().compactMap { t -> Charge? in
        let eur = -(inEuros(t, rates) ?? t.eur ?? 0), key = of(t, eur)
        return every[key] == nil ? nil : Charge(id: t.id, date: t.bookingDate, key: key, payee: model.payeeName(t), eur: eur, amount: -t.amount, currency: t.currency, due: false)
      })
      .sorted { ($0.date, $1.eur) < ($1.date, $0.eur) }
    let byDay = Dictionary(charges.map { (String($0.date.prefix(10)), $0.eur) }, uniquingKeysWith: +)
    let top = max(1, byDay.values.max() ?? 1)
    let total = charges.reduce(0) { $0 + $1.eur }
    let title = monthTitle(month)

    VStack(spacing: 16) {
      HStack {
        Button { month = shiftMonth(month, -1) } label: { Image(systemName: "chevron.left").frame(width: 20, height: 20) }
          .buttonStyle(.glass).buttonBorderShape(.circle).accessibilityLabel("Mes anterior")
        Spacer()
        VStack(spacing: 2) {
          Text(verbatim: title.prefix(1).uppercased() + title.dropFirst()).font(.headline)
          Text("Total: \(fmtMoney(total))").font(.caption).foregroundStyle(.secondary).privateAmount()
        }
        Spacer()
        Button { month = shiftMonth(month, 1) } label: { Image(systemName: "chevron.right").frame(width: 20, height: 20) }
          .buttonStyle(.glass).buttonBorderShape(.circle).accessibilityLabel("Mes siguiente")
      }
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
        // Negative ids, apart from the days' 1…31: a LazyVGrid keeps one cell per id, and the repeats hid days 1 to 6.
        ForEach(-7 ..< 0, id: \.self) { i in
          Text(weekdays[i + 7]).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
        }
        ForEach(-7 - lead ..< -7, id: \.self) { _ in Color.clear.frame(height: 50) }
        ForEach(1...days, id: \.self) { n in
          let d = "\(month)-\(n < 10 ? "0" : "")\(n)"
          let s = byDay[d] ?? 0
          Button { day = d } label: {
            VStack(spacing: 2) {
              Text(verbatim: "\(n)").font(.callout.weight(d == today ? .bold : .medium))
                .foregroundStyle(d == today ? Color.accentColor : Color.primary)
              if s > 0 {
                Text(verbatim: "\(esNumber(max(1, (Double(s) / 100).rounded()), min: 0, max: 0))\u{00A0}€")
                  .font(.caption2.weight(.medium)).monospacedDigit().foregroundStyle(.secondary)
                  .lineLimit(1).minimumScaleFactor(0.6).privateAmount()
              } else {
                // Something else went out: tap the day to mark it.
                Circle().frame(width: 5, height: 5).foregroundStyle(paid[d] == nil ? Color.clear : Color.secondary.opacity(0.5))
                  .frame(height: 13)
              }
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            // ponytail: shaded by the square root of its share of the month's top day, as Movimientos' calendar, so
            // the rent day doesn't wash the rest out.
            .background(Color.accentColor.opacity(s > 0 ? 0.08 + 0.34 * (Double(s) / Double(top)).squareRoot() : 0), in: .rect(cornerRadius: 10))
            .overlay { if d == day { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 2) } }
            .contentShape(.rect)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(s > 0 ? "\(shortDay(d)): \(fmtMoney(s))" : shortDay(d))
          .accessibilityAddTraits(d == day ? .isSelected : [])
        }
      }
    }
    .cardStyle()
    .onChange(of: month) { _, m in if !day.hasPrefix(m) { day = "\(m)-01" } }

    VStack(alignment: .leading, spacing: 12) {
      SectionHeader(title: (parseISODate(day + "T12:00:00.000Z") ?? .now).formatted(.dateTime.weekday(.wide).day().month(.wide)).capitalized,
                    hint: String(localized: "Toca «Periódico» para marcar un pago que se repite"))
      let dueToday = due[day] ?? []
      let doneToday = done[day] ?? []
      let ts = (day.hasPrefix(month) ? paid[day] : nil) ?? []
      if dueToday.isEmpty && doneToday.isEmpty && ts.isEmpty {
        Text("Ningún pago este día.").font(.footnote).foregroundStyle(.secondary)
      }
      ForEach(Array((dueToday + doneToday).enumerated()), id: \.offset) { n, u in
        let key = u["key"]?.string ?? ""
        let line = everyLabel(every[key, default: ""])
        RecurringLink(key: key, edit: edit) {
          HStack(spacing: 12) {
            PayeeAvatar(key: key, icon: model.category(item[key]?["category"]?.string)?.icon ?? "repeat", domain: item[key]?["domain"]?.string)
            VStack(alignment: .leading, spacing: 2) {
              Text(verbatim: model.payeeName(key: key, u["payee"]?.string ?? "")).font(.body.weight(.medium)).lineLimit(1)
              Text(n < dueToday.count ? "Previsto · \(line)" : "Pagado · \(line)").font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            MoneyText(minor: cents(u["amount"])).font(.body.weight(.semibold))
          }
          .contentShape(.rect)
        }
      }
      // A payment that went out: its payee's page (every payment to it, and whether it repeats); the button marks it.
      ForEach(ts) { t in
        let key = merchantKey(t)
        let cat = model.category(t.category)
        HStack(spacing: 12) {
          NavigationLink { PayeeView(key: payeeKey(t)) } label: {
            HStack(spacing: 12) {
              PayeeAvatar(key: payeeKey(t), icon: cat?.icon ?? "circle-dashed", tint: cat == nil ? .secondary : .accentColor)
              VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: model.payeeName(t)).font(.body.weight(.medium)).lineLimit(1)
                Text(model.categoryName(t.category)).font(.footnote).foregroundStyle(.secondary)
              }
              Spacer(minLength: 8)
              MoneyText(minor: t.amount, currency: t.currency).font(.body.weight(.semibold))
            }
            .contentShape(.rect)
          }
          .buttonStyle(.plain)
          if !key.isEmpty {
            Menu {
              recurringItems(every: every[key], said: r["rules"]?[key]) { mark(key, $0) }
            } label: {
              Label(every[key].map(everyLabel) ?? String(localized: "Periódico"), systemImage: every[key] == nil ? "repeat" : "repeat.circle.fill")
                .labelStyle(.iconOnly).font(.title3)
            }
            .menuStyle(.button).buttonStyle(.borderless)
            .accessibilityLabel(every[key] == nil ? "Marcar como periódico" : "Pago periódico: \(everyLabel(every[key]))")
          }
        }
      }
      Button("Añadir un pago periódico este día", systemImage: "plus.circle") { add(day) }
        .font(.subheadline).buttonStyle(.borderless).padding(.top, 2)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .cardStyle()

    // Every recurring payment of the month, by day, and what they add up to: what went out and what's still due.
    VStack(alignment: .leading, spacing: 12) {
      let paidTotal = charges.filter { !$0.due }.reduce(0) { $0 + $1.eur }
      HStack(alignment: .firstTextBaseline) {
        SectionHeader(title: String(localized: "Todos los del mes"),
                      hint: [paidTotal > 0 ? String(localized: "Pagado: \(fmtMoney(paidTotal))") : nil,
                             total > paidTotal ? String(localized: "Previsto: \(fmtMoney(total - paidTotal))") : nil].compactMap(\.self).joined(separator: " · "))
        MoneyText(minor: total).font(.headline)
      }
      if charges.isEmpty {
        Text("Ningún pago periódico este mes.").font(.footnote).foregroundStyle(.secondary)
      }
      ForEach(charges) { c in
        RecurringLink(key: c.key, edit: edit) {
          HStack(spacing: 12) {
            PayeeAvatar(key: c.key, icon: model.category(item[c.key]?["category"]?.string)?.icon ?? "repeat", domain: item[c.key]?["domain"]?.string)
            VStack(alignment: .leading, spacing: 2) {
              Text(verbatim: model.payeeName(key: c.key, c.payee)).font(.body.weight(.medium)).lineLimit(1)
              Text(verbatim: [shortDay(c.date), c.due ? String(localized: "Previsto") : String(localized: "Pagado"), everyLabel(every[c.key])]
                .joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            MoneyText(minor: c.amount, currency: c.currency).font(.body.weight(.semibold))
          }
          .contentShape(.rect)
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .cardStyle()
  }

  /// One due, or one of the user's own charged, from the server's list (euro cents, positive).
  func charge(_ u: JSONValue, due: Bool) -> Charge {
    let date = u["date"]?.string ?? "", key = u["key"]?.string ?? ""
    return Charge(id: "\(due ? "due" : "done")\(date)\(key)", date: date, key: key, payee: u["payee"]?.string ?? "", eur: cents(u["amount"]), amount: cents(u["amount"]), due: due)
  }
}

/// A recurring payment's row: its payee's page (with its payments and whether it repeats), or the editor of one the
/// user added (`sub:` keys, no movements).
struct RecurringLink<Label: View>: View {
  let key: String
  let edit: (String) -> Void
  @ViewBuilder let label: Label
  var body: some View {
    if key.hasPrefix("sub:") {
      Button { edit(key) } label: { label }.buttonStyle(.plain)
    } else {
      NavigationLink { PayeeView(key: key) } label: { label }.buttonStyle(.plain)
    }
  }
}

/// A recurring payment the user adds or changes by hand (shared/utils/analysis.ts Subscription).
struct SubscriptionDraft: Identifiable {
  let id = UUID()
  var sub: String?
  var name = ""
  var amount: Double?
  var every = "month"
  var start = Date.now
  var category = ""
  var domain = ""
  /// The account it comes out of ("" none).
  var account = ""

  init(start: String) { self.start = parseISODate(start + "T12:00:00.000Z") ?? .now }
  init(_ i: JSONValue) {
    sub = i["id"]?.string
    name = i["payee"]?.string ?? ""
    amount = i["amount"]?.number.map { $0 / 100 }
    every = i["every"]?.string ?? "month"
    start = parseISODate((i["first"]?.string ?? "") + "T12:00:00.000Z") ?? .now
    category = i["category"]?.string ?? ""
    domain = i["domain"]?.string ?? ""
    account = i["account"]?.string ?? ""
  }
}

/// Like a subscription app: its name, what it costs, how often, its first charge, its category and website (its
/// logo). PUT /api/recurring/own. A new one can instead be one of the user's movements (RecurringFromMove).
struct SubscriptionEditor: View {
  @State var d: SubscriptionDraft
  /// The user's say on recurring payments so far (`rules` of GET /api/recurring), for one made from a movement.
  var rules: JSONValue?
  let saved: () async -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var saving = false
  @State private var picking = false
  @State private var move: Txn?

  var body: some View {
    let cents = Int(((d.amount ?? 0) * 100).rounded())
    let domain = d.domain.trimmingCharacters(in: .whitespaces).lowercased()
    NavigationStack {
      if let move {
        RecurringFromMove(t: move, rules: rules) { self.move = nil }
      } else {
        Form {
          if d.sub == nil {
            Section {
              Button("Elegir uno de tus movimientos", systemImage: "magnifyingglass") { picking = true }
            } footer: {
              Text("De cualquier cuenta o tarjeta, y con sus pagos anteriores.")
            }
          }
          Section {
            TextField("Nombre, p. ej. Spotify", text: $d.name)
            LabeledContent("Importe") {
              TextField("Importe", value: $d.amount, format: .number.precision(.fractionLength(0...2)), prompt: Text(verbatim: "9,99"))
                .multilineTextAlignment(.trailing)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
              Text(verbatim: "€").foregroundStyle(.secondary)
            }
            Picker("Cada cuánto", selection: $d.every) {
              ForEach(EVERY_LABELS, id: \.0) { Text($0.1).tag($0.0) }
            }
            DatePicker("Primer cargo", selection: $d.start, displayedComponents: .date)
            Picker("Categoría", selection: $d.category) {
              Text("Sin categoría").tag("")
              ForEach(model.allCategories) { Text(model.categoryName($0.id)).tag($0.id) }
            }
            // The one it comes out of: Pagos periódicos adds them up by account.
            Picker("Cuenta", selection: $d.account) {
              Text("Ninguna").tag("")
              ForEach(model.store.accounts.filter { (!$0.hidden && $0.type != .brokerage && $0.type != .loan) || $0.id == d.account }) {
                Text(verbatim: $0.shownName).tag($0.id)
              }
            }
          } footer: {
            Text("Para uno que aún no está en tus movimientos: de una cuenta que no está en la app, o que todavía no ha empezado.")
          }
          Section {
            HStack(spacing: 12) {
              PayeeAvatar(key: "", icon: "repeat", domain: domain.isEmpty ? nil : domain)
              TextField("Su web, p. ej. spotify.com", text: $d.domain)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never).keyboardType(.URL)
                #endif
            }
          } header: {
            Text("Logo")
          }
          if let id = d.sub {
            Section {
              Button("Borrar este pago periódico", role: .destructive) { Task { await send(["id": .string(id), "remove": .bool(true)]) } }
            }
          }
        }
        .formStyle(.grouped)
        .navigationTitle(d.sub == nil ? "Nuevo pago periódico" : "Pago periódico")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
          ToolbarItem(placement: .confirmationAction) {
            Button("Guardar") {
              let body = JSONObject([("id", d.sub.map(JSONValue.string)), ("name", .string(d.name.trimmingCharacters(in: .whitespaces))), ("amount", .number(Double(cents))),
                                     ("every", .string(d.every)), ("start", .string(localDay(d.start))), ("category", .string(d.category)), ("domain", .string(domain)),
                                     ("account", .string(d.account))])
              Task { await send(.object(body)) }
            }
            .disabled(saving || d.name.trimmingCharacters(in: .whitespaces).isEmpty || cents <= 0)
          }
        }
        .navigationDestination(isPresented: $picking) { MovePicker { move = $0; picking = false } }
      }
    }
    .frame(minWidth: 380, minHeight: 520)
  }

  func send(_ body: JSONValue) async {
    guard let s = model.store as? ServerStore else { return }
    saving = true
    defer { saving = false }
    do {
      _ = try await s.web("PUT", "/api/recurring/own", json: body)
      await saved()
      dismiss()
    } catch {
      model.toast = Toast(text: error.localizedDescription, isError: true)
    }
  }
}

/// The day of a date where the user is (a DatePicker's), as YYYY-MM-DD.
func localDay(_ date: Date) -> String {
  let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
  return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
}
