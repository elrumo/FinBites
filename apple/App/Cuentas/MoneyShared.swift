import FinanceCore
import FinanceData
import FinanceUI
import SwiftUI

// What Cuentas, Movimientos, Análisis and Inversiones share.

/// FinanceCore's Spanish labels (account types, kinds, categories) in the person's language: the catalog has them as keys.
func loc(_ spanish: String) -> String { String(localized: String.LocalizationValue(spanish)) }

/// An amount in minor units of any currency, as the web writes it (`fmtMoney`), blurred by "Ocultar cifras".
struct MoneyText: View {
  let minor: Int
  var currency = "EUR"
  var signed = false
  var body: some View {
    AmountText(Double(minor), format: { fmtMoney(Int($0), currency, signed: signed) },
               spoken: "\(esNumber(fromMinor(minor, currency), min: 0, max: exponent(currency))) \(currency)")
  }
}

/// Money in green, money out in the primary colour (the web's `text-success` for income).
extension View {
  func moneyTone(_ minor: Int) -> some View { foregroundStyle(minor > 0 ? AnyShapeStyle(.green) : AnyShapeStyle(.primary)) }
}

/// A Lucide icon name → a tinted SF Symbol in a rounded square.
struct IconBadge: View {
  let lucide: String
  var tint: Color = .accentColor
  var body: some View {
    Image(systemName: LucideSymbols.symbol(lucide))
      .font(.body)
      .foregroundStyle(tint)
      .frame(width: 34, height: 34)
      .background(tint.opacity(0.12), in: .rect(cornerRadius: 9))
      .accessibilityHidden(true)
  }
}

func category(_ id: String?) -> TxnCategory? { TXN_CATEGORIES.first { $0.id == id } }

/// The order Cuentas lists account types in (cuentas.vue).
let ACCOUNT_ORDER: [AccountType] = [.checking, .savings, .wallet, .cash, .brokerage, .card, .loan]

/// "3 nov 2026" from YYYY-MM-DD.
func shortDay(_ day: String) -> String {
  guard let d = parseISODate(day + "T12:00:00.000Z") else { return day }
  return d.formatted(.dateTime.day().month(.abbreviated).year())
}

/// "noviembre de 2026" from YYYY-MM.
func monthTitle(_ ym: String) -> String {
  guard let d = parseISODate(ym + "-15T12:00:00.000Z") else { return ym }
  return d.formatted(.dateTime.month(.wide).year())
}

/// Análisis, Inversiones, bank connections and Trade Republic need the user's FinBites server: on the device there
/// is none, so the screen says so instead.
struct NeedsServerView: View {
  let what: String
  var body: some View {
    ContentUnavailableView {
      Label(what, systemImage: "server.rack")
    } description: {
      Text("Esto lo hace tu servidor de FinBites: conéctate a uno en Ajustes › Datos para verlo aquí.")
    }
  }
}

/// A screen whose data the server works out each time (`GET` one of the web's routes): loading, the error, then it.
struct LiveJSON<Content: View>: View {
  let path: String
  @ViewBuilder let content: (JSONValue, @escaping () async -> Void) -> Content
  @Environment(AppModel.self) private var model
  @State private var value: JSONValue?
  @State private var error: String?

  var body: some View {
    Group {
      if let value {
        content(value, load)
      } else if let error {
        ContentUnavailableView {
          Label("No se pudo cargar", systemImage: "exclamationmark.triangle")
        } description: {
          Text(error)
        } actions: {
          Button("Reintentar") { Task { await load() } }
        }
      } else {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .task(id: path) { await load() }
  }

  func load() async {
    guard let server = model.store as? ServerStore else { return }
    do {
      value = try await server.web("GET", path)
      error = nil
    } catch {
      self.error = error.localizedDescription
    }
  }
}

extension AppModel {
  /// For `#Preview`s: the demo's made-up data. Not `#if DEBUG`: `#Preview` bodies compile in Release too.
  static func preview() -> AppModel {
    let m = AppModel()
    m.startDemo()
    return m
  }
}

/// iPhone's way to the money screens (its tab bar keeps the web's five): rows in Resumen, as the web's "Más".
struct MoneyLinks: View {
  static let pages: [(String, LocalizedStringKey, LocalizedStringKey, String)] = [
    ("cuentas", "Cuentas", "Tus bancos, tarjetas e inversiones", "wallet.bifold"),
    ("movimientos", "Movimientos", "Todo lo que entra y sale", "arrow.left.arrow.right"),
    ("analisis", "Análisis", "A dónde va tu dinero, mes a mes", "chart.bar"),
    ("inversiones", "Inversiones", "Tus carteras, lo que valen y lo que han dado", "chart.xyaxis.line"),
  ]

  var body: some View {
    VStack(spacing: 0) {
      ForEach(Self.pages, id: \.0) { page in
        NavigationLink(value: page.0) {
          HStack(spacing: 12) {
            Image(systemName: page.3).foregroundStyle(.tint).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
              Text(page.1).font(.body.weight(.medium))
              Text(page.2).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
          }
          .padding(.vertical, 10)
          .contentShape(.rect)
        }
        .buttonStyle(.plain)
        if page.0 != "inversiones" { Divider() }
      }
    }
    .cardStyle()
  }
}
