import Charts
import FinanceCore
import FinanceData
import FinanceUI
import SwiftUI

/// On a payment out's page: the recurring payment its payee is (GET /api/recurring), with what each of its payments
/// cost, this one marked, and what they add up to; or, when it's none, «Marcar como periódico» (RecurringFromMove: how
/// often, and its payee's earlier payments of the same price). Only with a server, as recurring payments are.
struct TxnRecurringCard: View {
  let t: Txn
  /// GET /api/recurring.
  let r: JSONValue
  @Environment(AppModel.self) private var model
  @State private var making = false

  /// A payment out, not between the user's accounts, to someone.
  static func shows(_ t: Txn) -> Bool { t.amount < 0 && bucketOf(t, t.category) != .transfer && !merchantKey(t).isEmpty }

  var body: some View {
    let own = merchantKey(t)
    // Its payee's, or the one its payee is another name of.
    let item = (r["items"]?.array ?? []).first { i in
      let k = i["key"]?.string ?? ""
      return k == own || (r["rules"]?[k]?["keys"]?.array ?? []).compactMap(\.string).contains(own)
    }
    let key = item?["key"]?.string ?? own
    let every = item?["every"]?.string
    let charges = (item?["charges"]?.array ?? []).map { (date: $0["date"]?.string ?? "", amount: Int($0["amount"]?.number ?? 0)) }
    return VStack(alignment: .leading, spacing: 16) {
      HStack(spacing: 12) {
        IconBadge(lucide: "repeat", tint: item == nil ? .secondary : .accentColor)
        VStack(alignment: .leading, spacing: 2) {
          Text("Pago periódico").font(.headline)
          if let every {
            Text("\(everyLabel(every)) · próximo \(shortDay(item?["next"]?.string ?? ""))").font(.subheadline).foregroundStyle(.secondary)
          } else {
            Text("No es un pago periódico").font(.subheadline).foregroundStyle(.secondary)
          }
        }
        Spacer(minLength: 8)
        if item != nil {
          Menu {
            recurringItems(every: every, said: r["rules"]?[key]) { e in Task { await model.markRecurring(key, e) } }
          } label: {
            Text("Cambiar")
          }
          .menuStyle(.button).buttonStyle(.bordered).controlSize(.small).fixedSize()
        }
      }
      if item == nil {
        Button { making = true } label: { Label("Marcar como periódico", systemImage: "repeat").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
      }
      if !charges.isEmpty { RecurringCharges(charges: charges, day: t.bookingDate, every: every) }
    }
    .cardStyle()
    .sheet(isPresented: $making) {
      NavigationStack { RecurringFromMove(t: t, rules: r["rules"]) }
    }
  }
}

/// A recurring payment's charges, a bar a week, month, quarter or year as it comes (the movement shown, `day`, in full
/// colour), and what they add up to.
private struct RecurringCharges: View {
  let charges: [(date: String, amount: Int)]
  let day: String
  let every: String?

  var body: some View {
    let pts = charges.compactMap { c in parseISODate(c.date + "T12:00:00.000Z").map { (day: $0, date: c.date, amount: c.amount) } }
    let counts = charges.contains { $0.date == day }
    let unit: Calendar.Component = switch every { case "week": .weekOfYear; case "quarter": .quarter; case "year": .year; default: .month }
    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text("Total pagado").font(.subheadline).foregroundStyle(.secondary)
        MoneyText(minor: charges.reduce(0) { $0 + $1.amount }).font(.title2.bold())
        Text("\(charges.count) pagos · \(shortDay(charges.first?.date ?? "")) – \(shortDay(charges.last?.date ?? ""))")
          .font(.footnote).foregroundStyle(.secondary)
      }
      Chart(Array(pts.enumerated()), id: \.offset) { _, p in
        BarMark(x: .value("Día", p.day, unit: unit), y: .value("Importe", Double(p.amount) / 100))
          .foregroundStyle(p.date == day ? Color.accentColor : Color.accentColor.opacity(0.35))
          .cornerRadius(3)
      }
      .chartValues(at: pts.map(\.day)) { d in
        pts.first { $0.day == d }.map { ChartValues(shortDay($0.date), value: fmtMoney($0.amount)) }
      }
      .frame(height: 140)
      .privateAmount()
      if !counts { Text("Este pago no cuenta como uno de ellos.").font(.footnote).foregroundStyle(.secondary) }
    }
  }
}
