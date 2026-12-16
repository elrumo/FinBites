import FinanceCore
import Foundation
import SwiftData

/// Two devices can save the same payslip before either has synced, and nothing is unique in CloudKit. After every
/// remote change and at launch, this folds the copies together. Every rule depends only on synced fields, so every
/// device reaches the same result (DATA_AND_SYNC.md, "Duplicates"). Returns whether it changed anything.
@discardableResult
public func deduplicate(_ context: ModelContext) throws -> Bool {
  var changed = false

  // The same file twice: keep the smallest sha256 + id, move the payslips to it.
  for group in Dictionary(grouping: try context.fetch(FetchDescriptor<StoredPDF>()), by: \.sha256).values where group.count > 1 {
    let sorted = group.sorted { $0.sha256 + $0.id < $1.sha256 + $1.id }
    for other in sorted.dropFirst() {
      for p in Array(other.payslips ?? []) { p.pdf = sorted[0] }
      context.delete(other)
      changed = true
    }
  }

  // The same payslip twice (period, kind, gross and net within 0,05 €): keep the earliest, with a PDF if any has one.
  // ponytail: a PDF left without payslips stays (it may be one whose payslips haven't synced yet); sweep orphans
  // once there's a way to know nothing is pending.
  func kind(_ k: String?) -> String { ((k?.isEmpty ?? true) ? "Ordinaria" : k!).lowercased() }
  func same(_ a: PayslipRecord, _ b: PayslipRecord) -> Bool {
    a.year == b.year && a.month == b.month && kind(a.kind) == kind(b.kind) && abs(a.gross - b.gross) < 0.05
      && abs(a.net - b.net) < 0.05
  }
  var kept: [PayslipRecord] = []
  for r in try context.fetch(FetchDescriptor<PayslipRecord>()).sorted(by: { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }) {
    guard let keeper = kept.first(where: { same($0, r) }) else { kept.append(r); continue }
    if keeper.pdf == nil, let pdf = r.pdf { keeper.pdf = pdf }
    context.delete(r)
    changed = true
  }

  // One year's profile twice: merged into the earliest. Facts: all of them, in order of first appearance; items,
  // the next question and the summary: the newest.
  for group in Dictionary(grouping: try context.fetch(FetchDescriptor<TaxProfileRecord>()), by: \.year).values where group.count > 1 {
    let byAge = group.sorted { ($0.updatedAt, $0.id) < ($1.updatedAt, $1.id) }
    let profiles = byAge.compactMap(TaxProfile.init)
    var merged = profiles.last ?? emptyProfile(byAge[0].year)
    var seen = Set<String>()
    merged.facts = profiles.flatMap(\.facts).filter { seen.insert($0).inserted }
    let keeper = byAge[0]
    keeper.json = Data(((try? cleanProfile(merged.json)) ?? merged).json.stringify().utf8)
    keeper.updatedAt = byAge.last!.updatedAt
    for other in byAge.dropFirst() { context.delete(other) }
    changed = true
  }

  // One movement twice in an account (a statement imported on two devices before either synced): keep the smallest id.
  for group in Dictionary(grouping: try context.fetch(FetchDescriptor<TransactionRecord>()).filter { !$0.externalId.isEmpty },
                          by: { $0.account + "|" + $0.externalId }).values where group.count > 1 {
    for other in group.sorted(by: { $0.id < $1.id }).dropFirst() { context.delete(other) }
    changed = true
  }

  if changed { try context.save() }
  return changed
}
