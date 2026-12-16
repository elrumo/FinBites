import FinanceCore
import Foundation
import Synchronization
import Testing
@testable import FinanceAI

/// Answers requests from a script and keeps what was asked.
final class Stub: URLProtocol, @unchecked Sendable {
  struct Call { var request: URLRequest; var body: JSONValue? }
  static let calls = Mutex<[Call]>([])
  static let replies = Mutex<[(Int, String)]>([])
  static var session: URLSession {
    let c = URLSessionConfiguration.ephemeral
    c.protocolClasses = [Stub.self]
    return URLSession(configuration: c)
  }
  static func reset(_ replies: [(Int, String)]) {
    calls.withLock { $0 = [] }
    self.replies.withLock { $0 = replies }
  }

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    var data = request.httpBody
    if data == nil, let s = request.httpBodyStream {
      s.open()
      var d = Data(), buffer = [UInt8](repeating: 0, count: 4096)
      while s.hasBytesAvailable { let n = s.read(&buffer, maxLength: buffer.count); if n <= 0 { break }; d.append(buffer, count: n) }
      s.close()
      data = d
    }
    let body = data.flatMap { try? JSONValue.parse(String(decoding: $0, as: UTF8.self)) }
    Stub.calls.withLock { $0.append(Call(request: request, body: body)) }
    let (status, text) = Stub.replies.withLock { $0.isEmpty ? (200, "{}") : $0.removeFirst() }
    client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!,
                        cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(text.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
}

@Suite(.serialized) struct CustomEndpointTests {
  let request = AIRequest(system: "S", messages: [AIMessage(role: "user", content: "U")], maxTokens: 16_000, temperatureZero: true)

  @Test func openAI() async throws {
    Stub.reset([(200, #"{"model":"llama-3","choices":[{"message":{"content":"hola"}}]}"#)])
    let e = CustomEndpoint(config: CustomEndpointConfig(provider: .openAI, url: "http://localhost:11434/v1/", model: "llama"), key: "sk-test", session: Stub.session)
    let a = try await e.complete(request)
    #expect(a.text == "hola" && a.model == "llama-3")
    let c = try #require(Stub.calls.withLock { $0.first })
    #expect(c.request.url?.absoluteString == "http://localhost:11434/v1/chat/completions")
    #expect(c.request.httpMethod == "POST")
    #expect(c.request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test")
    #expect(c.request.value(forHTTPHeaderField: "x-api-key") == nil)
    #expect(c.body?.stringify() == #"{"model":"llama","messages":[{"role":"system","content":"S"},{"role":"user","content":"U"}],"stream":false,"temperature":0,"max_tokens":16000}"#)
    #expect(e.displayName == "localhost")
  }

  /// A reasoning model refuses temperature 0 and max_tokens: asked again with the defaults.
  @Test func openAIDefaults() async throws {
    Stub.reset([(400, #"{"error":{"message":"Unsupported value: 'temperature' does not support 0 with this model."}}"#),
                (200, #"{"model":"o9","choices":[{"message":{"content":"ok"}}]}"#)])
    let e = CustomEndpoint(config: CustomEndpointConfig(provider: .openAI, model: "o9"), key: "k", session: Stub.session)
    #expect(try await e.complete(request).text == "ok")
    let calls = Stub.calls.withLock { $0 }
    #expect(calls.count == 2)
    #expect(calls[0].request.url?.absoluteString == "https://api.openai.com/v1/chat/completions")
    #expect(calls[1].body?.stringify() == #"{"model":"o9","messages":[{"role":"system","content":"S"},{"role":"user","content":"U"}],"stream":false}"#)
  }

  @Test func anthropic() async throws {
    Stub.reset([(200, #"{"model":"claude-x-1","content":[{"type":"thinking","thinking":"…"},{"type":"text","text":"ho"},{"type":"text","text":"la"}]}"#)])
    let e = CustomEndpoint(config: CustomEndpointConfig(provider: .anthropic, model: "claude-x"), key: "sk-ant", session: Stub.session)
    let a = try await e.complete(request)
    #expect(a.text == "hola" && a.model == "claude-x-1")
    let c = try #require(Stub.calls.withLock { $0.first })
    #expect(c.request.url?.absoluteString == "https://api.anthropic.com/v1/messages")
    #expect(c.request.value(forHTTPHeaderField: "x-api-key") == "sk-ant")
    #expect(c.request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
    #expect(c.request.value(forHTTPHeaderField: "Authorization") == nil)
    // No temperature: Anthropic's models refuse 0.
    #expect(c.body?.stringify() == #"{"model":"claude-x","system":"S","messages":[{"role":"user","content":"U"}],"max_tokens":16000,"stream":false}"#)
    #expect(e.displayName == "Claude (Anthropic)")
  }

  @Test func errors() async throws {
    Stub.reset([(401, #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#)])
    let e = CustomEndpoint(config: CustomEndpointConfig(provider: .anthropic, model: "claude-x"), key: "bad", session: Stub.session)
    await #expect(throws: AIError.provider(status: 401, message: "invalid x-api-key")) { try await e.complete(request) }
    #expect(AIError.provider(status: 401, message: "invalid x-api-key").localizedDescription == "Tu IA respondió 401: invalid x-api-key")
    #expect(await CustomEndpoint(config: CustomEndpointConfig(provider: .openAI), key: "").availability() == .unavailable("Elige un modelo en Ajustes"))
  }

  /// "Probar conexión": the models, sorted, the chosen one first.
  @Test func models() async throws {
    Stub.reset([(200, #"{"data":[{"id":"b"},{"id":"a"},{"id":"chosen"}]}"#), (200, #"{"data":[{"id":"claude-b"},{"id":"claude-a"}]}"#)])
    let openAI = try await CustomEndpoint.models(CustomEndpointConfig(provider: .openAI, url: "https://openrouter.ai/api/v1", model: "chosen"), key: "k", session: Stub.session)
    #expect(openAI == ["chosen", "a", "b"])
    let anthropic = try await CustomEndpoint.models(CustomEndpointConfig(provider: .anthropic), key: "sk-ant", session: Stub.session)
    #expect(anthropic == ["claude-a", "claude-b"])
    let calls = Stub.calls.withLock { $0 }
    #expect(calls.map { $0.request.url!.absoluteString } == ["https://openrouter.ai/api/v1/models", "https://api.anthropic.com/v1/models?limit=1000"])
    #expect(calls.map(\.request.httpMethod) == ["GET", "GET"])
    #expect(calls[0].request.value(forHTTPHeaderField: "Authorization") == "Bearer k")
    #expect(calls[1].request.value(forHTTPHeaderField: "x-api-key") == "sk-ant")
    #expect(calls[1].request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
  }
}

/// An engine that only says whether it's ready and how much it holds.
struct Fake: AIEngine {
  let id: EngineID
  var state = EngineAvailability.ready
  var context = 4_096
  var displayName: String { id.rawValue }
  func availability() async -> EngineAvailability { state }
  var contextTokens: Int { get async { context } }
  func tokenCount(_ text: String) async -> Int { estimateTokens(text) }
  func complete(_ request: AIRequest) async throws -> AIAnswer { AIAnswer(text: "", model: id.rawValue) }
}

@Suite struct RouterTests {
  let custom = CustomEndpointConfig(provider: .anthropic, model: "claude-x")
  func router(_ p: AIPreferences, pcc: EngineAvailability = .ready, device: EngineAvailability = .ready) -> AIRouter {
    AIRouter(preferences: p, engines: [.appleOnDevice: Fake(id: .appleOnDevice, state: device), .applePrivateCloud: Fake(id: .applePrivateCloud, state: pcc, context: 32_000),
                                      .custom: Fake(id: .custom, context: 128_000), .server: Fake(id: .server, context: 128_000)])
  }
  func ids(_ r: AIRouter, _ task: AITask = .payslip) async -> [EngineID] { await r.engines(for: task).map(\.id) }

  /// PCC first with its switch, then the primary, then the custom endpoint only with its switch; not ready is skipped.
  @Test func order() async {
    #expect(await ids(router(AIPreferences())) == [])
    #expect(await ids(router(AIPreferences(primary: .appleOnDevice, custom: custom))) == [.applePrivateCloud, .appleOnDevice])
    #expect(await ids(router(AIPreferences(primary: .appleOnDevice, usePCC: false, custom: custom))) == [.appleOnDevice])
    #expect(await ids(router(AIPreferences(primary: .appleOnDevice, fallbackToCustom: true, custom: custom))) == [.applePrivateCloud, .appleOnDevice, .custom])
    #expect(await ids(router(AIPreferences(primary: .appleOnDevice, fallbackToCustom: true)), .ask) == [.applePrivateCloud, .appleOnDevice])
    #expect(await ids(router(AIPreferences(primary: .appleOnDevice, fallbackToCustom: true, custom: custom), pcc: .hidden)) == [.appleOnDevice, .custom])
    #expect(await ids(router(AIPreferences(primary: .appleOnDevice, custom: custom), device: .downloading)) == [.applePrivateCloud])
    #expect(await ids(router(AIPreferences(primary: .custom, usePCC: true, fallbackToCustom: true, custom: custom))) == [.custom])
    #expect(await ids(router(AIPreferences(primary: .server))) == [.server])
  }

  /// The first that holds the size and the answer's reserve; payslips fall back to the device's chunked reading.
  @Test func size() async throws {
    let apple = router(AIPreferences(primary: .appleOnDevice, custom: custom))
    #expect(try await apple.engine(for: .card, size: 100).id == .applePrivateCloud)        // PCC first, when it's ready
    #expect(try await apple.engine(for: .payslip, size: 40_000).id == .appleOnDevice)      // past PCC's 32K: read in chunks
    let noPCC = router(AIPreferences(primary: .appleOnDevice, custom: custom), pcc: .hidden)
    #expect(try await noPCC.engine(for: .card, size: 3_000).id == .appleOnDevice)          // 3,000 + 400 fits 4,096
    let alone = router(AIPreferences(primary: .appleOnDevice, usePCC: false, custom: custom))
    #expect(try await alone.engine(for: .payslip, size: 50_000).id == .appleOnDevice)
    #expect(try await alone.engine(for: .split, size: 50_000).id == .appleOnDevice)
    // The Asistente too: the device answers with its compact prompt and retrieval tools.
    #expect(try await alone.engine(for: .ask, size: 50_000).id == .appleOnDevice)
    #expect(try await alone.engine(for: .dashboard, size: 50_000).id == .appleOnDevice)
    await #expect { try await alone.engine(for: .card, size: 50_000) } throws: { e in
      guard case AIError.tooBig(let s) = e else { return false }
      return s.hasPrefix("Esto necesita más contexto del que tiene el modelo de tu Mac") && s.hasSuffix("elige tu propia IA en Ajustes.")
    }
    // Never the custom endpoint without its switch.
    await #expect(throws: AIError.self) { try await alone.engine(for: .renta, size: 50_000) }
    #expect(try await router(AIPreferences(primary: .appleOnDevice, usePCC: false, fallbackToCustom: true, custom: custom)).engine(for: .renta, size: 50_000).id == .custom)
  }

  /// PCC failing (no network, quota) falls back to the device; the device failing or a bad reading doesn't move on.
  @Test func fallback() async {
    let r = router(AIPreferences(primary: .appleOnDevice, fallbackToCustom: true, custom: custom))
    let pcc = Fake(id: .applePrivateCloud), device = Fake(id: .appleOnDevice)
    #expect(await r.fallback(after: pcc, for: .ask, AIError.unavailable("Sin conexión"))?.id == .appleOnDevice)
    #expect(await r.fallback(after: pcc, for: .ask, AIError.badAnswer(problems: [], answer: "")) == nil)
    #expect(await r.fallback(after: pcc, for: .ask, CancellationError()) == nil)
    #expect(await r.fallback(after: device, for: .ask, AIError.busy) == nil)
    #expect(await r.fallback(after: device, for: .renta, AIError.tooBig(suggestion: ""))?.id == .custom)
    // PCC's quota ran out during the call: it isn't ready any more, the device still is.
    let spent = router(AIPreferences(primary: .appleOnDevice), pcc: .unavailable("límite"))
    #expect(await spent.fallback(after: pcc, for: .payslip, AIError.unavailable("límite"))?.id == .appleOnDevice)
  }

  @Test func unavailable() async {
    await #expect(throws: AIError.noEngine) { try await router(AIPreferences()).engine(for: .payslip, size: 10) }
    let off = router(AIPreferences(primary: .appleOnDevice, usePCC: false), device: .unavailable("Activa Apple Intelligence en Ajustes"))
    await #expect(throws: AIError.unavailable("Activa Apple Intelligence en Ajustes")) { try await off.engine(for: .payslip, size: 10) }
    let downloading = router(AIPreferences(primary: .appleOnDevice, usePCC: false), device: .downloading)
    await #expect(throws: AIError.unavailable("El modelo se está descargando")) { try await downloading.engine(for: .card, size: 10) }
  }

  @Test func preferences() throws {
    let d = try #require(UserDefaults(suiteName: "FinanceAITests.\(UUID())"))
    #expect(AIPreferences.load(d) == AIPreferences())
    let p = AIPreferences(primary: .appleOnDevice, usePCC: false, fallbackToCustom: true, custom: custom)
    p.save(d)
    #expect(AIPreferences.load(d) == p)
    #expect(sha256Hex(Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
  }
}
