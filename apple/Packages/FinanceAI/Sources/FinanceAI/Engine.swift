import CryptoKit
import FinanceCore
import Foundation

// The engines (AI.md, "The engines"): one protocol for Apple Intelligence, Private Cloud Compute, the server's AI and
// the user's own endpoint.

public enum EngineID: String, Codable, Sendable, CaseIterable { case appleOnDevice, applePrivateCloud, server, custom }

/// Whether an engine can be used now. `hidden`: never on this device (don't offer it).
public enum EngineAvailability: Sendable, Equatable { case ready, downloading, unavailable(String), hidden }

public struct AIMessage: Sendable, Equatable {
  public var role: String
  public var content: String
  public init(role: String, content: String) { self.role = role; self.content = content }
}

public struct AIRequest: Sendable {
  public var system: String
  public var messages: [AIMessage]
  public var maxTokens: Int
  /// Temperature 0 where the provider takes it (not Anthropic's models, which refuse it).
  public var temperatureZero: Bool
  /// Overrides the engine's model (the custom endpoint's), nil for its own.
  public var model: String?
  public init(system: String, messages: [AIMessage], maxTokens: Int = 16_000, temperatureZero: Bool = false, model: String? = nil) {
    self.system = system; self.messages = messages; self.maxTokens = maxTokens; self.temperatureZero = temperatureZero
    self.model = model
  }
}

public struct AIAnswer: Sendable {
  public var text: String
  public var model: String
  public init(text: String, model: String) { self.text = text; self.model = model }
}

/// The same events as the server's ask stream (SERVER_API.md). M6 adds tools, renta and memories.
public enum AIEvent: Sendable { case token(String), reasoning(String), done(model: String) }

public protocol AIEngine: Sendable {
  var id: EngineID { get }
  /// "Apple Intelligence", "IA de tu servidor", "Claude (Anthropic)"…
  var displayName: String { get }
  func availability() async -> EngineAvailability
  /// The context the router budgets with.
  var contextTokens: Int { get async }
  /// Exact where the API gives it, else `estimateTokens`.
  func tokenCount(_ text: String) async -> Int
  /// One complete answer (payslip reading, renta step, card).
  func complete(_ request: AIRequest) async throws -> AIAnswer
  /// A streamed answer, cancelled with its Task.
  func stream(_ request: AIRequest) -> AsyncThrowingStream<AIEvent, Error>
}

extension AIEngine {
  /// `complete` as one token. ponytail: M6 streams for real (ToolRunner).
  public func stream(_ request: AIRequest) -> AsyncThrowingStream<AIEvent, Error> {
    AsyncThrowingStream { c in
      let task = Task {
        do {
          let a = try await complete(request)
          c.yield(.token(a.text))
          c.yield(.done(model: a.model))
          c.finish()
        } catch { c.finish(throwing: error) }
      }
      c.onTermination = { _ in task.cancel() }
    }
  }
}

/// Spanish text with JSON is about 3.2 bytes a token; over-estimating is safe (AI.md, "Token counts").
public func estimateTokens(_ text: String) -> Int { Int((Double(text.utf8.count) / 3.2).rounded(.up)) }

/// What goes wrong with an AI, in the words the UI shows (the person's language: the app's catalog has these keys, by
/// hand). Never carries payslip text.
public enum AIError: Error, LocalizedError, Sendable, Equatable {
  /// Over the context of every engine allowed; `suggestion` says what would work.
  case tooBig(suggestion: String)
  case unavailable(String)
  /// The provider answered with an error status; `message` is its JSON error's.
  case provider(status: Int, message: String)
  /// No reading in the answer, even after the retry: every problem and the start of the answer ("Ver la respuesta de
  /// la IA").
  case badAnswer(problems: [String], answer: String)
  case refused
  case busy
  case failed(String)
  case badPDF
  /// No AI chosen.
  case noEngine

  public var errorDescription: String? {
    switch self {
    case .tooBig(let s): s
    case .unavailable(let s): s
    case .provider(let status, let message):
      message.isEmpty ? String(localized: "Tu IA respondió \(status)") : String(localized: "Tu IA respondió \(status): \(message)")
    case .badAnswer(let problems, _): String(localized: "El modelo no devolvió una nómina válida (\(problems.first ?? ""))")
    case .refused: String(localized: "Apple Intelligence no ha querido responder a esto")
    case .busy: String(localized: "La IA está ocupada: vuelve a intentarlo en un momento")
    case .failed(let s): s
    case .badPDF: String(localized: "No se puede abrir: no es un PDF o está dañado")
    case .noEngine: String(localized: "Elige una IA en Ajustes")
    }
  }
}

/// A PDF's fingerprint, for "Este PDF ya está subido".
public func sha256Hex(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
