import FinanceCore
import Foundation
import Observation

/// How the store's data stands against where it lives (iCloud or the server).
public enum SyncStatus: Sendable, Equatable {
  case idle
  case syncing
  /// Edits waiting for the network (server mode).
  case offline(pending: Int)
  case error(String)
  /// The server's session ended: sign in again.
  case signedOut
  /// Saved on this device only, with why (no iCloud account, iCloud unavailable, an unsigned build).
  case localOnly(String)
}

/// Where the data lives. Every screen talks to this, never to SwiftData or the API (DATA_AND_SYNC.md).
/// Chats, dashboards and reading PDFs join it in M4–M7.
@MainActor
public protocol FinanceStore: AnyObject, Observable {
  /// Sorted with `byPeriod`.
  var payslips: [Payslip] { get }
  var profiles: [TaxProfile] { get }
  /// The Resumen cards; nil = `DEFAULT_CARDS`.
  var cards: [Card]? { get }
  var status: SyncStatus { get }
  /// The last change seen from iCloud or the server.
  var lastSync: Date? { get }
  /// Server mode: payslips changed here and on another device, with the server's copy (the cache has this device's).
  var conflicts: [String: Payslip] { get }
  /// "Usar esta" on one of them.
  func resolve(conflict id: String, keepMine: Bool) async throws

  /// The web's two JSON shapes: a `Payslip` array, or `{ years: { "2025": [...] } }`. Duplicates (same year, month,
  /// gross and net) are skipped.
  func importJSON(_ data: Data) async throws -> (imported: Int, skipped: Int)
  func update(_ p: Payslip) async throws
  func delete(payslip id: String) async throws
  /// The payslip's PDF as a local file, nil when it has none.
  func pdf(for id: String) async throws -> URL?
  func save(profile: TaxProfile) async throws
  func save(cards: [Card]?) async throws
  /// What the user told the assistant or the app (shared/utils/memories.ts), oldest first. esppDiscount values the shares.
  var memories: [Memory] { get }
  /// One change (`mergeMemory`) saved → every memory.
  func change(memory: MemoryChange) async throws -> [Memory]
  func refresh() async
  func eraseAll() async throws
  /// Whether this exact file (SHA-256) is stored already. Server mode can't tell before uploading: the server's 409 says.
  func hasPDF(sha256: String) -> Bool
  /// A PDF read on this device, stored with its readings like the server's `saveReadings`: each reading goes on the
  /// payslip of its period that has no PDF yet, else becomes a new one. 409 when every payslip in it has a PDF.
  func add(pdf: Data, fileName: String, readings: [Reading]) async throws -> [Payslip]
  /// "Reemplazar PDF" / "Añadir PDF": this payslip takes the new file and its reading for its period (422 when the
  /// PDF has another period). Server mode with no readings lets the server's AI read it.
  func replacePDF(of id: String, pdf: Data, fileName: String, readings: [Reading]) async throws -> Payslip

  /// The Asistente's conversations, newest first, without their turns.
  var chats: [ChatSummary] { get }
  func chat(_ id: String) async throws -> Chat
  /// Creates it when `id` is empty. → the conversation as stored (its id and `updatedAt`).
  func save(chat: Chat) async throws -> Chat
  func delete(chat id: String) async throws
  /// The Tableros, newest first.
  var dashboards: [Dashboard] { get }
  func save(dashboard: Dashboard) async throws -> Dashboard
  func delete(dashboard id: String) async throws

  /// Cuentas, in the order they were made.
  var accounts: [Account] { get }
  /// Movimientos, newest first (`newestFirst`).
  var transactions: [Txn] { get }
  /// A new manual account (`id` nil) or an edit: `cleanAccount`'s fields, and `cashAccount` for a portfolio.
  func save(account body: JSONValue, id: String?) async throws -> Account
  /// The account and its movements. A bank's account is let go from its connection on the web instead (409).
  func delete(account id: String) async throws
  /// Category (as the user's: a sync never changes it again), secondary categories, note, tags or kind of some movements
  /// → `PUT /api/transactions`'s answer: `updated` (how many), and from a server `similar` and `suggestions`.
  func edit(transactions ids: [String], _ body: JSONValue) async throws -> JSONValue
  /// "Importar extracto": the file read and shown first, then stored by sending it again.
  func previewImport(_ request: ImportRequest) async throws -> ImportPreview
  func commitImport(_ request: ImportRequest) async throws -> ImportResult
  /// Statements stored in a card the wrong way round, purchases as money in (`GET /api/imports/backwards`).
  func backwardsImports() async throws -> [BackwardsImport]
  /// Movements stored the wrong way round turned round (`POST /api/transactions/flip`, turnedRound) → how many.
  func flip(transactions ids: [String]) async throws -> Int
}

public extension FinanceStore {
  func hasPDF(sha256: String) -> Bool { false }
  var conflicts: [String: Payslip] { [:] }
  func resolve(conflict id: String, keepMine: Bool) async throws {}
}
