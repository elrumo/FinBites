import AppIntents
import CoreSpotlight
import FinanceAI
import FinanceCore
import FinanceData
import Foundation
import SwiftUI
import WidgetKit

extension AppModel {
  /// The widgets' figures (nil for the demo or no payslips).
  var snapshot: Snapshot? {
    guard !isDemo, let last = store.payslips.max(by: { ($0.year, $0.month) < ($1.year, $1.month) }) else { return nil }
    let before = store.payslips.filter { ($0.year, $0.month) < (last.year, last.month) }.max { ($0.year, $0.month) < ($1.year, $1.month) }
    return Snapshot(period: periodName(last), lastID: last.id, net: last.net, previousNet: before?.net,
                    years: all.reversed().map { .init(year: $0.year, count: $0.count, gross: $0.gross, net: $0.net, refund: $0.estimate.refund) })
  }

  func publish(_ s: Snapshot?) {
    Snapshot.save(s)
    WidgetCenter.shared.reloadAllTimelines()
  }

  /// What the Share extension may offer (ShareContext): the accounts, and whether there's a server.
  var shareContext: ShareContext {
    ShareContext(server: store is ServerStore, accounts: isDemo ? [] : store.accounts.filter { !$0.archived }.map {
      .init(id: $0.id, name: $0.shownName, type: $0.type.rawValue, institution: $0.institution?.name, currency: $0.currency)
    })
  }

  /// Files the Share extension left in the inbox, each where its manifest says (ShareManifest; none: a payslip).
  /// Payslips go to the upload queue; with a server, statements, broker PDFs and work documents go to its upload queue
  /// (UploadQueue.swift: sent now, or when it answers again). On the device a statement opens Importar extracto, one at
  /// a time (the next waits in the inbox for the next visit), and a work document is kept here.
  func takeInbox() {
    guard let inbox = Snapshot.inbox, let urls = try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil) else { return }
    var payslips: [(name: String, data: Data)] = []
    var queued = 0
    let server = store as? ServerStore
    for u in urls.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where !u.lastPathComponent.hasSuffix(".share.json") {
      let manifest = ShareManifest.url(for: u)
      let m = (try? Data(contentsOf: manifest)).flatMap { try? JSONDecoder().decode(ShareManifest.self, from: $0) }
      guard let data = try? Data(contentsOf: u) else { continue }
      let name = String(u.lastPathComponent.drop { $0 != "_" }.dropFirst())
      let pdf = data.starts(with: Data("%PDF-".utf8))
      func taken() { try? FileManager.default.removeItem(at: u); try? FileManager.default.removeItem(at: manifest) }
      func send(_ kind: PendingUpload.Kind, _ body: Data, _ fields: [(String, String)]) {
        guard let server else { return }
        queued += 1
        Task {
          do { try await server.queue(kind, fileName: name, data: body, fields: fields) } catch {
            toast = Toast(text: String(localized: "No se pudo guardar «\(name)»: \(error.localizedDescription)"), isError: true)
          }
        }
      }
      switch m?.kind ?? .payslip {
      case .payslip:
        payslips.append((name, data))
      case .statement:
        var r = ImportRequest(data: data, fileName: name)
        r.account = m?.account ?? "new"
        r.name = m?.name ?? ""
        r.type = m?.type.flatMap { AccountType(rawValue: $0) } ?? .checking
        r.currency = m?.currency ?? ""
        r.institution = m?.institution ?? ""
        if server != nil {
          send(.statement, data, r.fields)
        } else if adding == nil {
          adding = .statement(account: nil, preset: r)
        } else {
          continue
        }
      case .broker:
        guard server != nil else {
          toast = Toast(text: String(localized: "Para leer «\(name)» hace falta un servidor de FinBites"), isError: true)
          break
        }
        send(.broker, data, [("account", m?.account ?? "new"), ("name", m?.name ?? "")])
      case .workdoc:
        let kind = m?.docKind.flatMap { DocKind(rawValue: $0) } ?? .otro
        let title = String((name as NSString).deletingPathExtension.prefix(120))
        if server != nil {
          guard let text = Self.workDocText(data, pdf: pdf) else { toast = Toast(text: Self.noDocText, isError: true); break }
          let body: JSONValue = ["kind": .string(kind.rawValue), "name": .string(title), "text": .string(text)]
          send(.workdoc, Data(body.stringify().utf8), [])
        } else {
          Task { await addWorkDoc(name: title, data: data, pdf: pdf, kind: kind) }
        }
      }
      taken()
    }
    if queued > 0 {
      toast = Toast(text: String(localized: "\(queued) archivos recibidos: se suben ahora o en cuanto tu servidor responda"))
    }
    if !payslips.isEmpty {
      uploads.add(payslips)
      uploads.showSheet = true
    }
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
func nominas(_ n: Int) -> String { String(localized: "\(n) nóminas") }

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
    period = periodName(p)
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
