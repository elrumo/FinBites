import FinanceAI
import FinanceServer
import Foundation

/// "La IA de tu servidor" (AI.md): the server reads PDFs itself (ServerStore.upload) and answers on its own routes.
/// The other tasks arrive with their milestones.
struct ServerAI: AIEngine {
  let client: APIClient
  var id: EngineID { .server }
  var displayName: String { String(localized: "IA de tu servidor") }
  func availability() async -> EngineAvailability { .ready }
  var contextTokens: Int { get async { 128_000 } }
  func tokenCount(_ text: String) async -> Int { Int(Double(text.utf8.count) / 3.2) + 1 }
  func complete(_ request: AIRequest) async throws -> AIAnswer {
    throw APIError(status: 501, message: String(localized: "La IA de tu servidor aún no hace esto desde la app"))
  }
  func stream(_ request: AIRequest) -> AsyncThrowingStream<AIEvent, Error> {
    AsyncThrowingStream { $0.finish(throwing: APIError(status: 501, message: String(localized: "La IA de tu servidor aún no hace esto desde la app"))) }
  }
}
