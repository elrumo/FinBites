import FinanceCore
import Foundation

/// The user's own AI: an OpenAI-compatible API (OpenAI, OpenRouter, Ollama, LM Studio, LiteLLM) or Anthropic's
/// Messages API. Its key lives in the Keychain (the app's); this only gets it.
public struct CustomEndpointConfig: Codable, Sendable, Equatable {
  public enum Provider: String, Codable, Sendable { case openAI, anthropic }
  public var provider: Provider
  /// Empty for the provider's own.
  public var url: String
  public var model: String
  public init(provider: Provider, url: String = "", model: String = "") {
    self.provider = provider; self.url = url; self.model = model
  }

  /// The URL without trailing slashes, or the provider's (server/utils/lite.ts DEFAULT_URL).
  var base: String {
    var u = url.trimmingCharacters(in: .whitespacesAndNewlines)
    while u.hasSuffix("/") { u.removeLast() }
    return u.isEmpty ? (provider == .anthropic ? "https://api.anthropic.com/v1" : "https://api.openai.com/v1") : u
  }
}

/// server/utils/litellm.ts with `ai`: `complete` is llmChat, `models` is llmModels.
public struct CustomEndpoint: AIEngine {
  public let config: CustomEndpointConfig
  let key: String
  let session: URLSession

  public init(config: CustomEndpointConfig, key: String, session: URLSession = .shared) {
    self.config = config; self.key = key; self.session = session
  }

  public var id: EngineID { .custom }
  public var displayName: String {
    if config.provider == .anthropic { return "Claude (Anthropic)" }
    let host = URL(string: config.base)?.host() ?? ""
    return host == "api.openai.com" ? "OpenAI" : host.isEmpty ? String(localized: "Tu IA") : host
  }
  public func availability() async -> EngineAvailability {
    config.model.isEmpty ? .unavailable(String(localized: "Elige un modelo en Ajustes")) : .ready
  }
  /// ponytail: the model's real context is unknown; a context error moves the router on.
  public var contextTokens: Int { get async { 128_000 } }
  public func tokenCount(_ text: String) async -> Int { estimateTokens(text) }

  public func complete(_ request: AIRequest) async throws -> AIAnswer {
    let model = request.model ?? config.model
    guard !model.isEmpty else { throw AIError.failed(String(localized: "Elige un modelo en Ajustes")) }
    let messages = JSONValue.array(request.messages.map { ["role": .string($0.role), "content": .string($0.content)] })
    let data: JSONValue
    if config.provider == .anthropic {
      // Anthropic's newer models refuse temperature 0, so it goes without.
      data = try await call("/messages", ["model": .string(model), "system": request.system.isEmpty ? nil : .string(request.system),
                                          "messages": messages, "max_tokens": JSONValue(request.maxTokens), "stream": false])
    } else {
      let all = JSONValue.array((request.system.isEmpty ? [] : [["role": "system", "content": .string(request.system)]]) + messages.array!)
      var body: JSONValue = ["model": .string(model), "messages": all, "stream": false,
                             "temperature": request.temperatureZero ? 0 : nil, "max_tokens": JSONValue(request.maxTokens)]
      do {
        data = try await call("/chat/completions", body)
      } catch AIError.provider(400, let why) where why.contains("temperature") || why.contains("max_tokens") {
        // Reasoning models take neither: ask again with the defaults, like the web does for every model.
        body = ["model": .string(model), "messages": all, "stream": false]
        data = try await call("/chat/completions", body)
      }
    }
    // OpenAI's shape, else Anthropic's content blocks.
    let text = data["choices"]?[0]?["message"]?["content"]?.string
      ?? (data["content"]?.array ?? []).filter { $0["type"]?.string == "text" }.compactMap { $0["text"]?.string }.joined()
    return AIAnswer(text: text, model: data["model"]?.string ?? model)
  }

  /// "Probar conexión": the models this endpoint offers (which also says the key works), sorted, the chosen one first.
  public static func models(_ config: CustomEndpointConfig, key: String, session: URLSession = .shared) async throws -> [String] {
    let e = CustomEndpoint(config: config, key: key, session: session)
    let data = try await e.call(config.provider == .anthropic ? "/models?limit=1000" : "/models", nil)
    let ids = (data["data"]?.array ?? []).compactMap { $0["id"]?.string }.filter { !$0.isEmpty }.sorted()
    return ids.contains(config.model) ? [config.model] + ids.filter { $0 != config.model } : ids
  }

  /// One request (a GET without `body`), its JSON answer; errors as the web words them.
  func call(_ path: String, _ body: JSONValue?) async throws -> JSONValue {
    let (data, response): (Data, URLResponse)
    do {
      (data, response) = try await session.data(for: urlRequest(path, body))
    } catch let e as URLError where e.code == .cancelled {
      throw CancellationError()
    } catch {
      throw AIError.failed(String(localized: "No se pudo conectar con \(config.base)"))
    }
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    let text = String(decoding: data, as: UTF8.self)
    guard (200..<300).contains(status) else { throw Self.refused(status, text) }
    do { return try JSONValue.parse(text) } catch { throw AIError.failed(String(localized: "La respuesta de tu IA no es JSON")) }
  }

  /// A streamed POST: its server-sent event lines.
  func stream(_ path: String, _ body: JSONValue) async throws -> AsyncLineSequence<URLSession.AsyncBytes> {
    let (bytes, response): (URLSession.AsyncBytes, URLResponse)
    do {
      (bytes, response) = try await session.bytes(for: urlRequest(path, body))
    } catch let e as URLError where e.code == .cancelled {
      throw CancellationError()
    } catch {
      throw AIError.failed(String(localized: "No se pudo conectar con \(config.base)"))
    }
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard (200..<300).contains(status) else {
      var data = Data()
      for try await b in bytes { data.append(b); if data.count >= 500 { break } }
      throw Self.refused(status, String(decoding: data, as: UTF8.self))
    }
    return bytes.lines
  }

  func urlRequest(_ path: String, _ body: JSONValue?) throws -> URLRequest {
    guard let url = URL(string: config.base + path) else { throw AIError.failed(String(localized: "No se pudo conectar con \(config.base)")) }
    var r = URLRequest(url: url, timeoutInterval: 300)
    r.httpMethod = body == nil ? "GET" : "POST"
    r.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if config.provider == .anthropic {
      r.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
      if !key.isEmpty { r.setValue(key, forHTTPHeaderField: "x-api-key") }
    } else if !key.isEmpty {
      r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
    }
    r.httpBody = body.map { Data($0.stringify().utf8) }
    return r
  }

  /// Why it refused (bad key, unknown model…), from its JSON error only.
  static func refused(_ status: Int, _ text: String) -> AIError {
    let j = try? JSONValue.parse(String(text.prefix(500)))
    let e = j?["error"]
    let why = e?["message"]?.string ?? e?["code"]?.string ?? e?.string ?? j?["detail"]?.string ?? ""
    return AIError.provider(status: status, message: String(why.prefix(200)))
  }
}
