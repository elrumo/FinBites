import Foundation

/// What the Share extension needs from the app to ask the right questions: the accounts a statement can go into, and
/// whether there's a server (a PDF statement, a broker's PDF and the server's AI need one). The app writes it to the
/// App Group whenever they change (`share.json`, next to snapshot.json).
struct ShareContext: Codable, Equatable {
  struct Account: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    /// AccountType's raw value: checking, savings, card, brokerage, wallet, loan, cash.
    var type: String
    var institution: String?
    var currency: String
  }
  var server: Bool
  var accounts: [Account]

  static var url: URL? { Snapshot.folder?.appending(path: "share.json") }

  static func load() -> ShareContext? {
    url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(ShareContext.self, from: $0) }
  }

  static func save(_ c: ShareContext) {
    guard let url, let data = try? JSONEncoder().encode(c) else { return }
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }
}

/// What a shared file is and where it goes, chosen in the Share extension. In the inbox each file is
/// `<id>_<name>` and this is `<id>.share.json`, written first; a file without one is a payslip (as before).
struct ShareManifest: Codable, Equatable {
  enum Kind: String, Codable, CaseIterable, Identifiable {
    case payslip, statement, broker, workdoc
    var id: String { rawValue }
    var label: String {
      switch self {
      case .payslip: String(localized: "Nómina")
      case .statement: String(localized: "Extracto del banco o de la tarjeta")
      case .broker: String(localized: "Extracto de bróker o plan de acciones")
      case .workdoc: String(localized: "Documento de trabajo")
      }
    }
    var icon: String {
      switch self {
      case .payslip: "doc.text"
      case .statement: "building.columns"
      case .broker: "chart.line.uptrend.xyaxis"
      case .workdoc: "briefcase"
      }
    }
  }
  var kind: Kind
  /// Statement: an account's id or "new"; broker: a brokerage account's id or "new".
  var account: String?
  /// A new account's name, AccountType raw value, currency and bank.
  var name: String?
  var type: String?
  var currency: String?
  var institution: String?
  /// Work document: DocKind's raw value (contrato, retribucion, convenio, otro).
  var docKind: String?

  /// DocKind's cases and labels (FinanceAI isn't in the extension).
  static let docKinds: [(String, String)] = [
    ("contrato", String(localized: "Contrato de trabajo")), ("retribucion", String(localized: "Retribución y beneficios")),
    ("convenio", String(localized: "Convenio colectivo")), ("otro", String(localized: "Otro documento")),
  ]

  /// AccountType's cases and labels, but investment (a broker's PDF has its own kind).
  static let accountTypes: [(String, String)] = [
    ("checking", String(localized: "Cuenta corriente")), ("savings", String(localized: "Ahorro")), ("card", String(localized: "Tarjeta de crédito")),
    ("wallet", String(localized: "Monedero")), ("loan", String(localized: "Préstamo")), ("cash", String(localized: "Efectivo")),
  ]

  /// The manifest's file for the inbox file `<id>_<name>`.
  static func url(for file: URL) -> URL {
    let id = file.lastPathComponent.prefix { $0 != "_" }
    return file.deletingLastPathComponent().appending(path: "\(id).share.json")
  }
}
