import Charts
import FinanceCore
import FinanceData
import FinanceUI
import SwiftUI

/// Pagos periódicos (GET /api/recurring, shared/utils/analysis.ts recurringView): those found by their rhythm and those
/// the user marked, what they cost a month and a year, the next ones, month by month and year by year, and a calendar
/// where any payment of a day can be marked as recurring (PUT /api/recurring). Needs the server, like Análisis.
struct RecurringView: View {
  @Environment(AppModel.self) private var model
  @State private var calendar = false

  var body: some View {
    LiveJSON(path: "/api/recurring") { r, reload in
      let mark = { (key: String, every: JSONValue) in Task { await set(key, every, reload) } }
      ScrollView {
        VStack(spacing: 20) {
          Picker("Vista", selection: $calendar) {
            Label("Lista", systemImage: "list.bullet").tag(false)
            Label("Calendario", systemImage: "calendar").tag(true)
          }
          .pickerStyle(.segmented)
          .labelsHidden()
          if calendar {
            RecurringCalendar(r: r, mark: { mark($0, $1) })
          } else {
            RecurringSummary(r: r)
            Upcoming(list: r["upcoming"]?.array ?? [])
            RecurringHistory(months: r["months"]?.array ?? [], years: r["years"]?.array ?? [])
            RecurringList(r: r, mark: { mark($0, $1) })
          }
        }
        .padding()
        .frame(maxWidth: 900)
        .frame(maxWidth: .infinity)
      }
      .background(Color.canvas)
      .refreshable { await reload() }
    }
    .navigationTitle("Pagos periódicos")
  }

  func set(_ key: String, _ every: JSONValue, _ reload: () async -> Void) async {
    guard let s = model.store as? ServerStore else { return }
    do {
      _ = try await s.web("PUT", "/api/recurring", json: ["key": .string(key), "every": every])
      await reload()
    } catch {
      model.toast = Toast(text: error.localizedDescription, isError: true)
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

/// The next 90 days', soonest first: 6, or all of them.
private struct Upcoming: View {
  let list: [JSONValue]
  @Environment(AppModel.self) private var model
  @State private var all = false
  var body: some View {
    if !list.isEmpty {
      let today = String(isoString(.now).prefix(10))
      VStack(alignment: .leading, spacing: 10) {
        SectionHeader(title: String(localized: "Próximos pagos"), hint: String(localized: "Los próximos 90 días"))
        ForEach(Array((all ? list : Array(list.prefix(6))).enumerated()), id: \.offset) { _, u in
          NavigationLink { PayeeView(key: u["key"]?.string ?? "") } label: {
            HStack {
              VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: model.payeeName(key: u["key"]?.string ?? "", u["payee"]?.string ?? "")).font(.body.weight(.medium)).lineLimit(1)
                Text(when(u["date"]?.string ?? "", today: today)).font(.footnote).foregroundStyle(.secondary)
              }
              Spacer(minLength: 8)
              MoneyText(minor: cents(u["amount"])).font(.body.weight(.semibold))
            }
            .contentShape(.rect)
          }
          .buttonStyle(.plain)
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
}

/// What they cost: the last 24 months, or year by year.
private struct RecurringHistory: View {
  let months: [JSONValue]
  let years: [JSONValue]
  @State private var byYear = false
  var body: some View {
    if months.contains(where: { cents($0["total"]) > 0 }) {
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          SectionHeader(title: String(localized: "Lo que te cuestan"), hint: byYear ? String(localized: "Año a año") : String(localized: "Mes a mes"))
          Spacer()
          Picker("Periodo", selection: $byYear) { Text("Meses").tag(false); Text("Años").tag(true) }
            .pickerStyle(.segmented).fixedSize().labelsHidden()
        }
        Group {
          if byYear {
            Chart(Array(years.enumerated()), id: \.offset) { _, y in
              BarMark(x: .value("Año", y["year"]?.string ?? ""), y: .value("Importe", Double(cents(y["total"])) / 100))
                .foregroundStyle(Color.accentColor.gradient)
            }
          } else {
            Chart(Array(months.enumerated()), id: \.offset) { _, m in
              BarMark(x: .value("Mes", parseISODate("\(m["month"]?.string ?? "")-15T12:00:00.000Z") ?? .now, unit: .month),
                      y: .value("Importe", Double(cents(m["total"])) / 100))
                .foregroundStyle(Color.accentColor.gradient)
            }
            .chartXAxis {
              AxisMarks(values: .stride(by: .month, count: 3)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.month(.abbreviated).year(.twoDigits), centered: true)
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
  @Environment(AppModel.self) private var model
  var body: some View {
    let items = r["items"]?.array ?? []
    VStack(alignment: .leading, spacing: 12) {
      SectionHeader(title: String(localized: "Todos"), hint: String(localized: "Los que encuentra la app y los que marcas tú. Mantén pulsado para cambiarlos."))
      if items.isEmpty {
        Text("Aún no hay pagos periódicos: márcalos desde el calendario.").font(.footnote).foregroundStyle(.secondary)
      }
      ForEach(Array(items.enumerated()), id: \.offset) { _, i in
        let key = i["key"]?.string ?? ""
        NavigationLink { PayeeView(key: key) } label: {
          HStack {
            VStack(alignment: .leading, spacing: 2) {
              Text(verbatim: model.payeeName(key: key, i["payee"]?.string ?? "")).font(.body.weight(.medium)).lineLimit(1)
              Text("\(everyLabel(i["every"]?.string)) · próximo \(shortDay(i["next"]?.string ?? ""))").font(.footnote).foregroundStyle(.secondary)
              if let c = i["change"], c != .null {
                Text("Ha subido de \(fmtMoney(cents(c["from"]))) a \(fmtMoney(cents(c["to"])))").font(.footnote).foregroundStyle(.orange).privateAmount()
              }
              if i["source"]?.string == "user" {
                Text("Lo marcaste tú").font(.caption2.weight(.medium)).foregroundStyle(.tint)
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
        .contextMenu { recurringItems(every: i["every"]?.string, said: r["rules"]?[key]) { mark(key, $0) } }
      }
    }
    .cardStyle()
  }
}

/// A month's days: a dot where a recurring payment went out or is due, a grey one where something else did. A day
/// lists what's due and what went out, and any of those can be marked as recurring.
private struct RecurringCalendar: View {
  let r: JSONValue
  let mark: (String, JSONValue) -> Void
  @Environment(AppModel.self) private var model
  @State private var month = String(isoString(.now).prefix(7))
  @State private var day = String(isoString(.now).prefix(10))

  var body: some View {
    let items = r["items"]?.array ?? []
    let every = Dictionary(items.map { ($0["key"]?.string ?? "", $0["every"]?.string ?? "") }) { a, _ in a }
    let due = Dictionary(grouping: r["upcoming"]?.array ?? []) { $0["date"]?.string ?? "" }
    let hidden = Set(model.store.accounts.filter(\.hidden).map(\.id))
    let paid = Dictionary(grouping: model.store.transactions.filter { $0.amount < 0 && $0.bookingDate.hasPrefix(month) && !hidden.contains($0.account) }, by: \.bookingDate)
    let today = String(isoString(.now).prefix(10))
    let cal = Calendar.current
    let first = parseISODate("\(month)-01T12:00:00.000Z") ?? .now
    let days = cal.range(of: .day, in: .month, for: first)?.count ?? 30
    let lead = (cal.component(.weekday, from: first) - cal.firstWeekday + 7) % 7
    let symbols = cal.veryShortStandaloneWeekdaySymbols
    let weekdays = Array(symbols[(cal.firstWeekday - 1)...] + symbols[..<(cal.firstWeekday - 1)])

    VStack(spacing: 12) {
      HStack {
        Button { month = shiftMonth(month, -1) } label: { Image(systemName: "chevron.left") }.accessibilityLabel("Mes anterior")
        Spacer()
        Text(monthTitle(month).capitalized).font(.headline)
        Spacer()
        Button { month = shiftMonth(month, 1) } label: { Image(systemName: "chevron.right") }.accessibilityLabel("Mes siguiente")
      }
      .buttonStyle(.borderless)
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 6) {
        ForEach(Array(weekdays.enumerated()), id: \.offset) { _, s in
          Text(s).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
        }
        ForEach(0..<lead, id: \.self) { _ in Color.clear.frame(height: 40) }
        ForEach(1...days, id: \.self) { n in
          let d = "\(month)-\(n < 10 ? "0" : "")\(n)"
          let ts = paid[d] ?? []
          let recurring = due[d] != nil || ts.contains { every[merchantKey($0)] != nil }
          Button { day = d } label: {
            VStack(spacing: 3) {
              Text(verbatim: "\(n)").font(.callout.weight(d == today ? .bold : .regular))
                .foregroundStyle(d == day ? Color.white : d == today ? Color.accentColor : Color.primary)
              Circle().frame(width: 5, height: 5)
                .foregroundStyle(recurring ? AnyShapeStyle(d == day ? Color.white : Color.accentColor) : AnyShapeStyle(ts.isEmpty ? Color.clear : Color.secondary.opacity(0.5)))
            }
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(d == day ? Color.accentColor : Color.clear, in: .rect(cornerRadius: 10))
            .contentShape(.rect)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(shortDay(d))
        }
      }
    }
    .cardStyle()
    .onChange(of: month) { _, m in if !day.hasPrefix(m) { day = "\(m)-01" } }

    VStack(alignment: .leading, spacing: 12) {
      SectionHeader(title: (parseISODate(day + "T12:00:00.000Z") ?? .now).formatted(.dateTime.weekday(.wide).day().month(.wide)).capitalized,
                    hint: String(localized: "Toca «Periódico» para marcar un pago que se repite"))
      let dueToday = due[day] ?? []
      let ts = (day.hasPrefix(month) ? paid[day] : nil) ?? []
      if dueToday.isEmpty && ts.isEmpty {
        Text("Ningún pago este día.").font(.footnote).foregroundStyle(.secondary)
      }
      ForEach(Array(dueToday.enumerated()), id: \.offset) { _, u in
        HStack {
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: model.payeeName(key: u["key"]?.string ?? "", u["payee"]?.string ?? "")).font(.body.weight(.medium)).lineLimit(1)
            Text("Previsto · \(everyLabel(every[u["key"]?.string ?? "", default: ""]))").font(.footnote).foregroundStyle(.secondary)
          }
          Spacer(minLength: 8)
          MoneyText(minor: cents(u["amount"])).font(.body.weight(.semibold))
        }
      }
      ForEach(ts) { t in
        let key = merchantKey(t)
        HStack {
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: payeeOf(t)).font(.body.weight(.medium)).lineLimit(1)
            Text(model.categoryName(t.category)).font(.footnote).foregroundStyle(.secondary)
          }
          Spacer(minLength: 8)
          MoneyText(minor: t.amount, currency: t.currency).font(.body.weight(.semibold))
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
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .cardStyle()
  }
}
