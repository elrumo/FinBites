import Foundation
import Testing
@testable import FinanceCore

/// `apple/fixtures`, read in place (5 levels up from this file), so it works for `swift test` on macOS and Linux and
/// for `xcodebuild test`, with no copy to keep in step.
let fixtures = URL(fileURLWithPath: #filePath)
  .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  .deletingLastPathComponent().deletingLastPathComponent()
  .appending(path: "fixtures")

func fixture(_ name: String) throws -> Data {
  try Data(contentsOf: fixtures.appending(path: "\(name).json"))
}

@Test func lawsAreBundled() throws {
  let laws = try JSONSerialization.jsonObject(with: CoreResources.laws) as? [[String: Any]]
  #expect(laws?.first?["year"] as? Int == 2025)
}

@Test func fixturesAreReachable() throws {
  #expect(try JSONSerialization.jsonObject(with: fixture("payroll")) is [String: Any])
}
