import Foundation

/// Files generated from the TypeScript by `bun apple/fixtures/generate.ts`. Never edit them by hand.
public enum CoreResources {
  /// `LAWS` from `shared/utils/rentaLaw.ts`, each with its `lawText` as `text`.
  public static let laws = try! Data(contentsOf: Bundle.module.url(forResource: "laws", withExtension: "json")!)
}
