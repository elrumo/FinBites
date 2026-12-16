import FinanceCore
import Foundation
import Observation

/// "Ver una demo": the demo payslips in memory. Every screen works on them; nothing is saved.
@MainActor @Observable
public final class DemoStore: FinanceStore {
  public private(set) var payslips = stableSorted(demoPayslips(), by: byPeriod)
  public private(set) var profiles: [TaxProfile] = []
  public private(set) var cards: [Card]?
  public let status = SyncStatus.idle
  public let lastSync: Date? = nil

  public init() {}

  public func importJSON(_ data: Data) async throws -> (imported: Int, skipped: Int) {
    let (new, skipped) = try importReadings(data, existing: payslips)
    let now = isoString(.now)
    payslips = stableSorted(payslips + new.map { $0.payslip(id: UUID().uuidString, createdAt: now) }, by: byPeriod)
    return (new.count, skipped)
  }

  public func update(_ p: Payslip) async throws {
    guard let i = payslips.firstIndex(where: { $0.id == p.id }) else { throw FinanceError("Nómina no encontrada") }
    payslips[i] = checked(p)
    payslips = stableSorted(payslips, by: byPeriod)
  }

  public func delete(payslip id: String) async throws { payslips.removeAll { $0.id == id } }
  public func pdf(for id: String) async throws -> URL? { nil }

  public func save(profile: TaxProfile) async throws {
    profiles = (profiles.filter { $0.year != profile.year } + [profile]).sorted { $0.year < $1.year }
  }

  public func save(cards: [Card]?) async throws { self.cards = cards }
  public func refresh() async {}

  public func eraseAll() async throws {
    payslips = []
    profiles = []
    cards = nil
  }
}
