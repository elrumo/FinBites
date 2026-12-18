import FinanceCore
import SwiftUI

/// A card's statement stored the wrong way round, purchases as money in (a CSV the app imported up to build 16, or one
/// imported before card files were read right; FinanceStore.backwardsImports finds them): one notice per import, to
/// turn it all round at once. On a server everything is then filed again, and the card's payment pairs with the bank's
/// charge for it. BackwardsImports.vue.
struct BackwardsImports: View {
  @Environment(AppModel.self) private var model
  @State private var busy = ""

  var body: some View {
    ForEach(model.backwards, id: \.importId) { b in
      Section {
        VStack(alignment: .leading, spacing: 10) {
          Label("\(b.ids.count) movimientos de \(name(b)) tienen el signo al revés", systemImage: "arrow.up.arrow.down")
            .font(.headline)
            .foregroundStyle(.orange)
          Text("Los del \(shortDay(b.from)) al \(shortDay(b.to)) se importaron con las compras como entradas. Al darles la vuelta cuentan como gastos, y el pago de la tarjeta deja de contar dos veces.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
          Button { Task { await turn(b) } } label: {
            if busy == b.importId { ProgressView() } else { Text("Darles la vuelta") }
          }
          .buttonStyle(.borderedProminent)
          .tint(.orange)
          .disabled(!busy.isEmpty)
        }
        .padding(.vertical, 4)
      }
    }
  }

  func name(_ b: BackwardsImport) -> String { model.store.accounts.first { $0.id == b.account }?.shownName ?? "" }

  func turn(_ b: BackwardsImport) async {
    busy = b.importId
    defer { busy = "" }
    do {
      let n = try await model.store.flip(transactions: b.ids)
      model.toast = Toast(text: String(localized: "\(n) movimientos con el signo cambiado"))
      await model.loadBackwards()
    } catch {
      model.toast = Toast(text: error.localizedDescription, isError: true)
    }
  }
}
