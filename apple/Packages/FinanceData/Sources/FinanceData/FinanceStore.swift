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

  /// The web's two JSON shapes: a `Payslip` array, or `{ years: { "2025": [...] } }`. Duplicates (same year, month,
  /// gross and net) are skipped.
  func importJSON(_ data: Data) async throws -> (imported: Int, skipped: Int)
  func update(_ p: Payslip) async throws
  func delete(payslip id: String) async throws
  /// The payslip's PDF as a local file, nil when it has none.
  func pdf(for id: String) async throws -> URL?
  func save(profile: TaxProfile) async throws
  func save(cards: [Card]?) async throws
  func refresh() async
  func eraseAll() async throws
}
