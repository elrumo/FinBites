import FinanceCore
import Foundation
import Testing
@testable import FinanceData

/// The app's path on a build without the iCloud entitlement (this test process): a file on this device, said so.
@MainActor @Test func unsignedBuildStaysLocal() async throws {
  let dir = URL.temporaryDirectory.appending(path: "finbites-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: dir) }
  let url = dir.appending(path: "financeBites.store")
  do {
    let store = DeviceStore(url: url, sync: true, kvs: nil)
    guard case .localOnly = store.status else { Issue.record("status \(store.status)"); return }
    _ = try await store.importJSON(exportJSON(Array(fixturePayslips.prefix(3))))
  }
  #expect(DeviceStore(url: url, sync: true, kvs: nil).payslips.count == 3, "saved to the file")
}
