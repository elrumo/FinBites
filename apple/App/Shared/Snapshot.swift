import Foundation

/// What the widgets, the Shortcuts and the Share extension share with the app, through the App Group. The app writes
/// it whenever the payslips change; without the App Group (an unsigned build) only the app itself can read it.
struct Snapshot: Codable, Equatable {
  struct Year: Codable, Equatable { var year, count: Int; var gross, net, refund: Double }
  /// The last payslip: its period ("Noviembre 2026"), id and net, and the one before's net.
  var period: String
  var lastID: String
  var net: Double
  var previousNet: Double?
  /// Newest first.
  var years: [Year]

  static let group = Bundle.main.object(forInfoDictionaryKey: "FBAppGroup") as? String
  static var folder: URL? {
    group.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
      ?? (Bundle.main.bundleURL.pathExtension == "app" ? URL.applicationSupportDirectory : nil)
  }
  static var url: URL? { folder?.appending(path: "snapshot.json") }
  /// PDFs shared from other apps, waiting for the app to read them.
  static var inbox: URL? { folder?.appending(path: "Inbox", directoryHint: .isDirectory) }

  static func load() -> Snapshot? {
    url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) }
  }

  /// Writes it, or removes it (nil: no payslips, or the demo).
  static func save(_ s: Snapshot?) {
    guard let url else { return }
    if let s, let data = try? JSONEncoder().encode(s) {
      try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    } else {
      try? FileManager.default.removeItem(at: url)
    }
  }
}
