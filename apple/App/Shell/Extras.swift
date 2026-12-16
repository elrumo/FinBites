import AppIntents
import CoreSpotlight
import FinanceCore
import Foundation
import SwiftUI
import WidgetKit

extension AppModel {
  /// The widgets' figures (nil for the demo or no payslips).
  var snapshot: Snapshot? {
    guard !isDemo, let last = store.payslips.max(by: { ($0.year, $0.month) < ($1.year, $1.month) }) else { return nil }
    let before = store.payslips.filter { ($0.year, $0.month) < (last.year, last.month) }.max { ($0.year, $0.month) < ($1.year, $1.month) }
    return Snapshot(period: periodLabel(last), lastID: last.id, net: last.net, previousNet: before?.net,
                    years: all.reversed().map { .init(year: $0.year, count: $0.count, gross: $0.gross, net: $0.net, refund: $0.estimate.refund) })
  }

  func publish(_ s: Snapshot?) {
    Snapshot.save(s)
    WidgetCenter.shared.reloadAllTimelines()
  }

  /// PDFs the Share extension left in the inbox go to the upload queue.
  func takeInbox() {
    guard let inbox = Snapshot.inbox, let urls = try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil), !urls.isEmpty else { return }
    let files = urls.compactMap { u in (try? Data(contentsOf: u)).map { (name: String(u.lastPathComponent.drop { $0 != "_" }.dropFirst()), data: $0) } }
    urls.forEach { try? FileManager.default.removeItem(at: $0) }
    guard !files.isEmpty else { return }
    uploads.add(files)
    uploads.showSheet = true
  }
}

// MARK: App Intents

struct EarnedIntent: AppIntent {
  static let title: LocalizedStringResource = "¿Cuánto he cobrado?"
  static let description = IntentDescription("El líquido y el bruto de un año, según tus nóminas.")
  @Parameter(title: "Año", description: "Si no lo dices, el último año con nóminas.") var year: Int?

  func perform() async throws -> some IntentResult & ReturnsValue<Double> & ProvidesDialog {
    guard let s = Snapshot.load(), let y = s.years.first(where: { $0.year == (year ?? s.years.first?.year) }) else {
      return .result(value: 0, dialog: "No tengo nóminas de ese año en FinBites.")
    }
    return .result(value: y.net, dialog: "En \(String(y.year)) has cobrado \(eur(y.net)) netos, de \(eur(y.gross)) brutos (\(nominas(y.count))).")
  }
}

struct UploadIntent: AppIntent {
  static let title: LocalizedStringResource = "Subir nómina"
  static let description = IntentDescription("Abre FinBites para subir los PDF de tus nóminas.")
  static let openAppWhenRun = true
  @Dependency var model: AppModel

  @MainActor func perform() async throws -> some IntentResult {
    model.uploads.showSheet = true
    return .result()
  }
}

struct OpenLastPayslipIntent: AppIntent {
  static let title: LocalizedStringResource = "Abrir la última nómina"
  static let openAppWhenRun = true
  @Dependency var model: AppModel

  @MainActor func perform() async throws -> some IntentResult {
    model.tab = .nominas
    model.openPayslip = model.snapshot?.lastID
    return .result()
  }
}

struct FinBitesShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(intent: UploadIntent(), phrases: ["Subir nómina en \(.applicationName)", "Sube una nómina a \(.applicationName)"],
                shortTitle: "Subir nómina", systemImageName: "doc.badge.plus")
    AppShortcut(intent: EarnedIntent(), phrases: ["¿Cuánto he cobrado en \(.applicationName)?", "Mi sueldo en \(.applicationName)"],
                shortTitle: "Cuánto he cobrado", systemImageName: "eurosign.circle")
    AppShortcut(intent: OpenLastPayslipIntent(), phrases: ["Abrir la última nómina en \(.applicationName)"],
                shortTitle: "Última nómina", systemImageName: "doc.text")
  }
}


extension View {
  /// A sheet's size on the Mac; iOS sizes sheets itself (a min width there pushes it past a phone's screen).
  func macSheet(width: CGFloat, height: CGFloat) -> some View {
    #if os(macOS)
    frame(minWidth: width, minHeight: height)
    #else
    self
    #endif
  }
}

/// "1 nómina", "3 nóminas".
func nominas(_ n: Int) -> String { n == 1 ? "1 nómina" : "\(n) nóminas" }

// MARK: Spotlight


/// A payslip for Spotlight and Shortcuts: its period and kind only, never amounts (Spotlight shows them to anyone
/// holding the unlocked phone).
struct PayslipEntity: IndexedEntity {
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Nómina"
  static let defaultQuery = PayslipQuery()
  let id: String
  let period: String
  let kind: String

  init(_ p: Payslip) {
    id = p.id
    period = periodLabel(p)
    kind = p.kind ?? "Ordinaria"
  }

  var displayRepresentation: DisplayRepresentation {
    DisplayRepresentation(title: "Nómina de \(period)", subtitle: "\(kind)", image: .init(systemName: "doc.text"))
  }
}

struct PayslipQuery: EntityQuery {
  @Dependency var model: AppModel

  @MainActor func entities(for identifiers: [String]) async throws -> [PayslipEntity] {
    model.store.payslips.filter { identifiers.contains($0.id) }.map(PayslipEntity.init)
  }

  @MainActor func suggestedEntities() async throws -> [PayslipEntity] {
    stableSorted(model.store.payslips, by: byPeriod).suffix(12).reversed().map(PayslipEntity.init)
  }
}

struct OpenPayslipIntent: OpenIntent {
  static let title: LocalizedStringResource = "Abrir nómina"
  @Parameter(title: "Nómina") var target: PayslipEntity
  @Dependency var model: AppModel

  @MainActor func perform() async throws -> some IntentResult {
    model.tab = .nominas
    model.openPayslip = target.id
    return .result()
  }
}

extension AppModel {
  /// Spotlight holds this account's payslips: indexed again whenever they change, emptied for the demo.
  func indexPayslips() async {
    let index = CSSearchableIndex.default()
    try? await index.deleteAppEntities(ofType: PayslipEntity.self)
    guard !isDemo else { return }
    try? await index.indexAppEntities(store.payslips.map(PayslipEntity.init))
  }
}
