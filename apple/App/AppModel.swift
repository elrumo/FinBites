import FinanceCore
import FinanceData
import FinanceServer
import Foundation
import Observation
import SwiftUI

enum AppTab: Hashable {
  case resumen, nominas, renta, asistente, tableros, desglose, buscar
}

enum Theme: String, CaseIterable, Identifiable {
  case system, light, dark
  var id: Self { self }
  var label: String { switch self { case .system: "Sistema"; case .light: "Claro"; case .dark: "Oscuro" } }
  var scheme: ColorScheme? { switch self { case .system: nil; case .light: .light; case .dark: .dark } }
}

/// The app's state (AGENTS.md): the store in use, the selected year and tab, and the device's preferences.
@MainActor @Observable
final class AppModel {
  /// Where the data lives now; the demo swaps it for a while (`previous` keeps the real one).
  private(set) var store: any FinanceStore
  private var previous: (any FinanceStore)?
  var isDemo: Bool { previous != nil }

  var tab: AppTab = .resumen
  /// The payslip open in Nóminas.
  var openPayslip: String?
  var showSettings = false
  var toast: Toast?

  /// Device-only preferences (UserDefaults).
  var hideAmounts = UserDefaults.standard.bool(forKey: "hideAmounts") { didSet { UserDefaults.standard.set(hideAmounts, forKey: "hideAmounts") } }
  var theme = Theme(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .system {
    didSet { UserDefaults.standard.set(theme.rawValue, forKey: "theme") }
  }
  private var pickedYear: Int? = UserDefaults.standard.object(forKey: "year") as? Int {
    didSet { UserDefaults.standard.set(pickedYear, forKey: "year") }
  }

  /// Synced through iCloud's key-value store: the company's ticker.
  let settings = SyncedSettings()
  /// The ticker's quote, when there's a ticker and Yahoo answered.
  private(set) var quote: Quote?
  private(set) var quoteError: String?
  private(set) var quoteLoading = false

  init() {
    store = DeviceStore()
  }

  // MARK: The year

  var grouped: [(year: Int, payslips: [Payslip])] { byYear(store.payslips) }
  /// Newest first.
  var years: [Int] { grouped.map(\.year).sorted(by: >) }
  /// The chosen year if it has payslips, else the newest.
  var year: Int? {
    get { pickedYear.flatMap { y in years.contains(y) ? y : nil } ?? years.first }
    set { pickedYear = newValue }
  }
  /// The selected year's payslips, by period.
  var list: [Payslip] { year.flatMap { y in grouped.first { $0.year == y }?.payslips } ?? [] }

  func profile(_ y: Int) -> TaxProfile? { store.profiles.first { $0.year == y } }

  /// A year's figures, with its renta estimate counting the profile's items (usePayslips's `summary`).
  func summary(_ y: Int) -> Annual? {
    let g = grouped
    guard let list = g.first(where: { $0.year == y })?.payslips else { return nil }
    var a = annual(y, list, g.first { $0.year == y + 1 }?.payslips ?? [])
    a.estimate = taxcalc(withProfile(a.taxIn, profile(y)), lawFor(y))
    return a
  }
  var current: Annual? { year.flatMap(summary) }
  /// Every year, oldest first.
  var all: [Annual] { grouped.map(\.year).sorted().compactMap(summary) }

  func step(year by: Int) {
    guard let y = year, let i = years.firstIndex(of: y) else { return }
    let j = i - by
    if years.indices.contains(j) { year = years[j] }
  }

  /// Opens a payslip in Nóminas, on its year.
  func open(_ p: Payslip) {
    year = p.year
    tab = .nominas
    openPayslip = p.id
  }

  // MARK: Demo

  func startDemo() {
    guard !isDemo else { return }
    previous = store
    store = DemoStore()
    openPayslip = nil
  }

  func stopDemo() {
    guard let previous else { return }
    store = previous
    self.previous = nil
    openPayslip = nil
  }

  // MARK: Actions

  /// Runs a store action and reports how it went in a banner.
  func run(_ done: String? = nil, _ action: () async throws -> Void) async {
    do {
      try await action()
      if let done { toast = Toast(text: done) }
    } catch {
      toast = Toast(text: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription, isError: true)
    }
  }

  func importJSON(_ url: URL) async {
    await run {
      let ok = url.startAccessingSecurityScopedResource()
      defer { if ok { url.stopAccessingSecurityScopedResource() } }
      let (imported, skipped) = try await store.importJSON(Data(contentsOf: url))
      toast = Toast(text: skipped > 0 ? "\(imported) nóminas importadas, \(skipped) ya estaban" : "\(imported) nóminas importadas")
    }
  }

  // MARK: Shares

  func loadQuote() async {
    let ticker = settings.ticker ?? ""
    guard !ticker.isEmpty else { quote = nil; quoteError = nil; return }
    quoteLoading = true
    defer { quoteLoading = false }
    do {
      quote = try await MarketClient.shared.quote(ticker)
      quoteError = nil
    } catch {
      quote = nil
      quoteError = (error as? MarketClient.Failure)?.message ?? "No se pudo consultar la cotización"
    }
  }
}

struct Toast: Equatable, Identifiable {
  let id = UUID()
  var text: String
  var isError = false
}
