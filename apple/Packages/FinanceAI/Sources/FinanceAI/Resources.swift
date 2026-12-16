import Foundation

/// Files generated from the TypeScript by `bun apple/fixtures/generate.ts`. Never edit them by hand.
public enum AIResources {
  /// The fixed parts of the server's prompts and the tool schemas (PARITY.md, "Prompt parity").
  public static let prompts = try! Data(contentsOf: Bundle.module.url(forResource: "prompts", withExtension: "json")!)
}
