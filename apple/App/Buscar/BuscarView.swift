import FinanceCore
import FinanceUI
import SwiftUI

/// Buscar (DESIGN.md): one field over payslips (month, type, concept) and concepts across all years.
/// Conversations join in M6.
struct BuscarView: View {
  @Environment(AppModel.self) private var model
  @State private var text = ""

  var body: some View {
    NavigationStack {
      let q = text.trimmingCharacters(in: .whitespaces).lowercased()
      let ps = stableSorted(model.store.payslips, by: byPeriod).reversed()
      let slips = q.isEmpty ? [] : ps.filter { p in
        periodName(p).lowercased().contains(q) || kindName(p.kind ?? "").lowercased().contains(q)
          || p.items.contains { $0.concept.lowercased().contains(q) }
      }
      let concepts = q.isEmpty ? [] : conceptTotals(model.store.payslips).filter { $0.concept.lowercased().contains(q) }
      List {
        if !slips.isEmpty {
          Section("Nóminas") {
            ForEach(slips.prefix(50)) { p in
              Button { model.open(p) } label: {
                HStack {
                  VStack(alignment: .leading, spacing: 2) {
                    Text(periodName(p)).fontWeight(.medium)
                    if let k = p.kind, k != "Ordinaria" { Text(kindName(k)).font(.caption).foregroundStyle(.secondary) }
                  }
                  Spacer()
                  AmountText(p.net)
                }
                .contentShape(.rect)
              }
              .buttonStyle(.plain)
            }
          }
        }
        if !concepts.isEmpty {
          Section("Conceptos") {
            ForEach(concepts.prefix(50), id: \.concept) { c in
              HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                  Text(c.concept).fontWeight(.medium)
                  Text(verbatim: String(localized: "\(c.months) nóminas") + " · " + c.years).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                  if c.earning != 0 { AmountText(c.earning, format: { "+" + eur($0) }) }
                  if c.deduction != 0 { AmountText(c.deduction, format: { "−" + eur($0) }).foregroundStyle(.secondary) }
                }
              }
              .accessibilityElement(children: .combine)
            }
          }
        }
      }
      .overlay {
        if model.store.payslips.isEmpty {
          ContentUnavailableView("Aún no hay nóminas", systemImage: "magnifyingglass", description: Text("Sube tus nóminas para buscar en ellas."))
        } else if q.isEmpty {
          ContentUnavailableView("Busca en tus nóminas", systemImage: "magnifyingglass", description: Text("Por mes, tipo o concepto."))
        } else if slips.isEmpty && concepts.isEmpty {
          ContentUnavailableView.search(text: text)
        }
      }
      .sectionTitle("Buscar")
      #if os(macOS)
      // In the page: the Mac's window keeps the same toolbar on every section.
      .safeAreaInset(edge: .top, spacing: 0) {
        SearchField(text: $text, prompt: String(localized: "Mes, tipo o concepto"))
          .frame(maxWidth: 520)
          .padding(.horizontal, 16)
          .padding(.vertical, 10)
          .frame(maxWidth: .infinity)
      }
      #else
      .searchable(text: $text, prompt: "Mes, tipo o concepto")
      #endif
    }
  }

  struct ConceptTotal { let concept: String; var earning = 0.0, deduction = 0.0, months = 0; var yearSet: [Int] = []
    var years: String { yearSet.sorted().map { String($0) }.joined(separator: ", ") }
  }

  func conceptTotals(_ ps: [Payslip]) -> [ConceptTotal] {
    var order: [String] = [], map: [String: ConceptTotal] = [:]
    for p in ps { for x in p.items {
      var c = map[x.concept] ?? { order.append(x.concept); return ConceptTotal(concept: x.concept) }()
      c.earning += x.earning; c.deduction += x.deduction; c.months += 1
      if !c.yearSet.contains(p.year) { c.yearSet.append(p.year) }
      map[x.concept] = c
    } }
    return order.map { map[$0]! }
  }
}
