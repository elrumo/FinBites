import Foundation

public enum AITask: Sendable { case payslip, split, renta, card, ask, dashboard }

/// The user's AI choice (onboarding and Ajustes › Inteligencia). The custom endpoint's key is not here: it lives in the
/// Keychain.
public struct AIPreferences: Codable, Sendable, Equatable {
  /// nil: "Sin IA por ahora".
  public var primary: EngineID?
  /// "Usar Private Cloud Compute cuando haga falta" (with Apple Intelligence).
  public var usePCC: Bool
  /// "Usar tu IA cuando Apple no pueda": off by default, it sends data to a third party.
  public var fallbackToCustom: Bool
  public var custom: CustomEndpointConfig?

  public init(primary: EngineID? = nil, usePCC: Bool = true, fallbackToCustom: Bool = false, custom: CustomEndpointConfig? = nil) {
    self.primary = primary; self.usePCC = usePCC; self.fallbackToCustom = fallbackToCustom; self.custom = custom
  }

  static let key = "aiPreferences"
  public static func load(_ d: UserDefaults = .standard) -> AIPreferences {
    d.data(forKey: key).flatMap { try? JSONDecoder().decode(AIPreferences.self, from: $0) } ?? AIPreferences()
  }
  public func save(_ d: UserDefaults = .standard) { d.set(try? JSONEncoder().encode(self), forKey: Self.key) }
}

/// Which engine does a task (AI.md, "Per task: the router").
public struct AIRouter: Sendable {
  public let preferences: AIPreferences
  let all: [EngineID: any AIEngine]

  public init(preferences: AIPreferences, engines: [EngineID: any AIEngine]) {
    self.preferences = preferences; self.all = engines
  }

  /// The engines the user allowed, in order: PCC first when Apple is chosen with its switch on, then the primary (the
  /// device's model when PCC can't), then the custom endpoint (its switch on). Never a third party without its switch.
  var allowed: [EngineID] {
    guard let p = preferences.primary else { return [] }
    var ids = [p]
    if p == .appleOnDevice && preferences.usePCC { ids.insert(.applePrivateCloud, at: 0) }
    if p != .custom && preferences.fallbackToCustom && preferences.custom != nil { ids.append(.custom) }
    return ids
  }

  /// The answer's reserve (AI.md, "Token counts").
  static func reserve(_ task: AITask) -> Int {
    switch task {
    case .payslip, .split: 1_500
    case .renta: 1_200
    case .card: 400
    case .ask, .dashboard: 2_000
    }
  }

  /// The allowed engines that are ready, in order. Every engine can do every task (AI.md's table), each its own way.
  public func engines(for task: AITask) async -> [any AIEngine] {
    var out: [any AIEngine] = []
    for id in allowed {
      if let e = all[id], await e.availability() == .ready { out.append(e) }
    }
    return out
  }

  /// The engine to try once more after `engine` failed: the next allowed one that is ready, when PCC couldn't answer
  /// (no network, its daily quota, the service down) or the context overflowed. nil: the error stands.
  public func fallback(after engine: any AIEngine, for task: AITask, _ error: Error) async -> (any AIEngine)? {
    let tooBig = if case AIError.tooBig = error { true } else { false }
    let pccFailed = engine.id == .applePrivateCloud && !(error is CancellationError)
      && { if case AIError.badAnswer = error { false } else { true } }()
    guard tooBig || pccFailed else { return nil }
    for id in allowed.drop(while: { $0 != engine.id }).dropFirst() {
      if let e = all[id], await e.availability() == .ready { return e }
    }
    return nil
  }

  /// The first ready engine whose context holds `size` tokens and the answer. None: payslips go to the on-device model,
  /// which reads them in chunks, and the Asistente too, with its compact prompt and retrieval tools (`ask`); anything
  /// else is too big.
  public func engine(for task: AITask, size: Int) async throws -> any AIEngine {
    let list = await engines(for: task)
    guard !list.isEmpty else {
      guard let p = preferences.primary, let e = all[p] else { throw AIError.noEngine }
      switch await e.availability() {
      case .unavailable(let why): throw AIError.unavailable(why)
      case .downloading: throw AIError.unavailable(String(localized: "El modelo se está descargando"))
      default: throw AIError.unavailable(String(localized: "\(e.displayName) no está disponible"))
      }
    }
    for e in list where await e.contextTokens >= size + Self.reserve(task) { return e }
    if [.payslip, .split, .ask, .dashboard].contains(task), let device = list.first(where: { $0.id == .appleOnDevice }) { return device }
    guard list.contains(where: { $0.id == .appleOnDevice }) else {
      throw AIError.tooBig(suggestion: String(localized: "Es demasiado largo para \(list[0].displayName)."))
    }
    #if os(macOS)
    let why = String(localized: "Esto necesita más contexto del que tiene el modelo de tu Mac. Activa Private Cloud Compute o elige tu propia IA en Ajustes.")
    #else
    let why = String(localized: "Esto necesita más contexto del que tiene el modelo de tu iPhone. Activa Private Cloud Compute o elige tu propia IA en Ajustes.")
    #endif
    throw AIError.tooBig(suggestion: why)
  }
}
