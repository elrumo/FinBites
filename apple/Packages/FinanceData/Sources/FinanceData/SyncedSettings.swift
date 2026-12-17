import Foundation
import Observation

/// Small settings synced through iCloud's key-value store (never sensitive data): the company's ticker and the
/// metrics Evolución shows.
@MainActor @Observable
public final class SyncedSettings {
  public var ticker: String? {
    didSet { if ticker != oldValue { store.set(ticker, forKey: "ticker") } }
  }
  public var trendMetrics: [String]? {
    didSet { if trendMetrics != oldValue { store.set(trendMetrics, forKey: "trend.metrics") } }
  }
  /// The user's own categories on the device, as JSON (money.ts cleanCategories): `[{ id, label, icon }]`.
  public var categories: String? {
    didSet { if categories != oldValue { store.set(categories, forKey: "categories") } }
  }

  @ObservationIgnored private let store: NSUbiquitousKeyValueStore
  @ObservationIgnored nonisolated(unsafe) private var observer: (any NSObjectProtocol)?

  public init(store: NSUbiquitousKeyValueStore = .default) {
    self.store = store
    store.synchronize()
    ticker = store.string(forKey: "ticker")
    trendMetrics = store.array(forKey: "trend.metrics") as? [String]
    categories = store.string(forKey: "categories")
    observer = NotificationCenter.default.addObserver(
      forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.load() }
      }
  }

  deinit { observer.map(NotificationCenter.default.removeObserver) }

  private func load() {
    ticker = store.string(forKey: "ticker")
    trendMetrics = store.array(forKey: "trend.metrics") as? [String]
    categories = store.string(forKey: "categories")
  }
}
