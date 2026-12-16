import Foundation
import Testing
@testable import FinanceAI

@Test func promptsAreBundled() throws {
  #expect(try JSONSerialization.jsonObject(with: AIResources.prompts) is [String: Any])
}
