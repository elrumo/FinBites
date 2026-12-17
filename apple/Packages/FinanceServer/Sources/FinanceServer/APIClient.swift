import FinanceCore
import Foundation

/// A failed call to the server (SERVER_API.md, "Errors"): its status, the message to show and `data`. The server's own
/// messages come as it wrote them; the app's are in the person's language (the app's catalog has the keys, by hand).
public struct APIError: Error, LocalizedError, Sendable, Equatable {
  public let status: Int
  public let message: String
  public let data: JSONValue?
  public init(status: Int, message: String, data: JSONValue? = nil) { self.status = status; self.message = message; self.data = data }
  public var errorDescription: String? { message }
  /// Token missing, expired or revoked: sign in again.
  public var isUnauthorized: Bool { status == 401 }
  /// Not reachable at all.
  public static let offline = APIError(status: 0, message: String(localized: "No se pudo conectar con el servidor"))
  /// Reachable, but no answer in time (a PDF the server's AI takes long to read): not "offline", trying again won't help soon.
  public static let timedOut = APIError(status: 504, message: String(localized: "El servidor tardó demasiado en responder: prueba otra vez en un rato"))
}

/// `GET /api/native/info`.
public struct ServerInfo: Sendable, Equatable {
  public enum Signup: String, Sendable { case open, invite, closed }
  public var app, mode, version: String
  public var api: [Int]
  public var minimumBuild: Int
  public var setupNeeded: Bool
  public var signup: Signup
  public var serverAI: Bool
  public var serverTime: Date?

  public init(_ j: JSONValue) {
    app = j["app"]?.string ?? ""; mode = j["mode"]?.string ?? ""; version = j["version"]?.string ?? ""
    api = (j["api"]?.array ?? []).compactMap { $0.number.map { Int($0) } }
    minimumBuild = Int(j["minimumBuild"]?.number ?? 0)
    setupNeeded = j["setupNeeded"]?.bool ?? false
    signup = Signup(rawValue: j["signup"]?.string ?? "") ?? .closed
    serverAI = j["ai"]?["server"]?.bool ?? false
    serverTime = j["serverTime"]?.string.flatMap(parseISODate)
  }

  /// Why the app can't use this server, in onboarding's words; nil when it can.
  public func problem(base: URL, build: Int) -> String? {
    if app != "financeBites" { return String(localized: "No encuentro un servidor de FinBites en esa dirección.") }
    if mode == "lite" { return String(localized: "Ese servidor es FinBites Lite: guarda las nóminas en el navegador y no tiene cuentas. Elige «En este dispositivo».") }
    if setupNeeded { return String(localized: "Ese servidor aún no está configurado. Termina la configuración en la web: \(base.absoluteString)/setup") }
    if !api.contains(1) {
      return (api.max() ?? 0) > 1 ? String(localized: "Actualiza la app para conectarte a ese servidor.")
        : String(localized: "Ese servidor es de una versión anterior: actualízalo para usar la app.")
    }
    if minimumBuild > build { return String(localized: "Actualiza la app para conectarte a ese servidor.") }
    return nil
  }
}

/// `user` in the account routes.
public struct ServerUser: Sendable, Equatable, Codable {
  public var objectId, email, username, name: String
  public init(_ j: JSONValue?) {
    objectId = j?["objectId"]?.string ?? ""; email = j?["email"]?.string ?? ""
    username = j?["username"]?.string ?? ""; name = j?["name"]?.string ?? ""
  }
}

/// The native API (SERVER_API.md) for one server. The token lives in the Keychain; this keeps a copy.
public actor APIClient {
  public nonisolated let base: URL
  public private(set) var token: String?
  private let session: URLSession

  public init(base: URL, token: String? = nil, session: URLSession = .shared) {
    self.base = base; self.token = token; self.session = session
  }

  public func setToken(_ t: String?) { token = t }

  /// What the user typed → the base URL: `https://` added, trailing `/` dropped. Plain http only for local hosts.
  public static func normalize(_ typed: String) throws(APIError) -> URL {
    var s = typed.trimmingCharacters(in: .whitespacesAndNewlines)
    if !s.contains("://") { s = "https://" + s }
    while s.hasSuffix("/") { s.removeLast() }
    guard let url = URL(string: s), let host = url.host(), !host.isEmpty, ["http", "https"].contains(url.scheme) else {
      throw APIError(status: 400, message: String(localized: "Esa dirección no es válida."))
    }
    if url.scheme == "http" && !(host == "localhost" || host == "127.0.0.1" || host.hasSuffix(".local") || isPrivateIP(host)) {
      throw APIError(status: 400, message: String(localized: "Usa una dirección https."))
    }
    return url
  }

  static func isPrivateIP(_ h: String) -> Bool {
    let p = h.split(separator: ".").compactMap { Int($0) }
    guard p.count == 4 else { return false }
    return p[0] == 10 || (p[0] == 192 && p[1] == 168) || (p[0] == 172 && (16...31).contains(p[1]))
  }

  /// `GET /api/native/info`: any answer that isn't this JSON means it isn't a FinBites server.
  public static func info(_ base: URL, session: URLSession = .shared) async throws -> ServerInfo {
    var req = URLRequest(url: base.appending(path: "api/native/info"), timeoutInterval: 15)
    req.setValue("application/json", forHTTPHeaderField: "Accept")
    guard let (data, _) = try? await session.data(for: req), let j = try? JSONValue.parse(data), j["app"] != nil else {
      throw APIError(status: 0, message: String(localized: "No encuentro un servidor de FinBites en esa dirección."))
    }
    return ServerInfo(j)
  }

  // MARK: Calls

  /// `path` is under `/api/native/v1`, e.g. "sync?since=…", or absolute ("/api/accounts"). Answers the JSON body; throws `APIError` otherwise.
  @discardableResult
  public func send(_ method: String, _ path: String, json: JSONValue? = nil) async throws -> JSONValue {
    var req = request(method, path)
    if let json {
      req.httpBody = Data(json.stringify().utf8)
      req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    let (data, res) = try await perform(req)
    try check(res, data)
    return data.isEmpty ? .null : ((try? JSONValue.parse(data)) ?? .null)
  }

  /// A multipart body (uploads): fields in order, files as (name, filename, type, data).
  @discardableResult
  public func upload(_ method: String, _ path: String, fields: [(String, String)], files: [(String, String, String, Data)]) async throws -> JSONValue {
    var req = request(method, path)
    let boundary = "fb-\(UUID().uuidString)"
    req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
    req.httpBody = Self.multipart(boundary: boundary, fields: fields, files: files)
    // A PDF read by the server's AI (and read again when it doesn't add up) takes minutes, not 60 s.
    req.timeoutInterval = 600
    let (data, res) = try await perform(req)
    try check(res, data)
    return (try? JSONValue.parse(data)) ?? .null
  }

  /// The raw body and headers (PDF download). `ifNoneMatch` skips a download whose ETag matches: answers nil data.
  public func download(_ path: String, ifNoneMatch etag: String? = nil) async throws -> (data: Data?, etag: String?) {
    var req = request("GET", path)
    if let etag { req.setValue(etag, forHTTPHeaderField: "If-None-Match") }
    let (data, res) = try await perform(req)
    let http = res as? HTTPURLResponse
    if http?.statusCode == 304 { return (nil, etag) }
    try check(res, data)
    return (data, http?.value(forHTTPHeaderField: "ETag"))
  }

  /// An SSE route (`Accept: text/event-stream`): events as they arrive. Cancelling the task stops the request.
  public func stream(_ method: String, _ path: String, json: JSONValue? = nil,
                     multipart: (fields: [(String, String)], files: [(String, String, String, Data)])? = nil) async throws -> AsyncThrowingStream<SSEEvent, Error> {
    var req = request(method, path)
    req.timeoutInterval = 600
    req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
    if let json {
      req.httpBody = Data(json.stringify().utf8)
      req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    } else if let multipart {
      let boundary = "fb-\(UUID().uuidString)"
      req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
      req.httpBody = Self.multipart(boundary: boundary, fields: multipart.fields, files: multipart.files)
    }
    let bytes: URLSession.AsyncBytes, res: URLResponse
    do { (bytes, res) = try await session.bytes(for: req) } catch { throw APIError.offline }
    if let http = res as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
      var data = Data()
      for try await b in bytes { data.append(b) }
      try check(res, data)
    }
    return SSEReader.events(bytes.lines)
  }

  // MARK: Account

  public func login(email: String, password: String) async throws -> ServerUser {
    try await signedIn(send("POST", "auth/login", json: ["email": .string(email), "password": .string(password)]))
  }

  public func signup(name: String, email: String, password: String) async throws -> ServerUser {
    try await signedIn(send("POST", "auth/signup", json: ["email": .string(email), "password": .string(password), "name": name.isEmpty ? nil : .string(name)]))
  }

  private func signedIn(_ j: JSONValue) throws -> ServerUser {
    guard let t = j["token"]?.string else { throw APIError(status: 502, message: String(localized: "El servidor no devolvió una sesión")) }
    token = t
    return ServerUser(j["user"])
  }

  /// Always succeeds on the server; the token is dropped either way.
  public func logout() async {
    _ = try? await send("POST", "auth/logout")
    token = nil
  }

  /// Answers the new token; other devices are signed out.
  public func changePassword(current: String, next: String) async throws -> String {
    let j = try await send("POST", "auth/password", json: ["current": .string(current), "next": .string(next)])
    guard let t = j["token"]?.string else { throw APIError(status: 502, message: String(localized: "El servidor no devolvió una sesión")) }
    token = t
    return t
  }

  public func me() async throws -> ServerUser { ServerUser(try await send("GET", "me")["user"]) }

  public func deleteAccount(password: String) async throws {
    try await send("DELETE", "account", json: ["password": .string(password)])
    token = nil
  }

  /// `GET sync`, whole or since the last `serverTime`.
  public func sync(since: String?) async throws -> JSONValue {
    try await send("GET", "sync" + (since.map { "?since=" + ($0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? $0) } ?? ""))
  }

  // MARK: Plumbing

  private func request(_ method: String, _ path: String) -> URLRequest {
    // "/api/…": one of the web's own routes (they take the same bearer token).
    let url = URL(string: base.absoluteString + (path.hasPrefix("/") ? path : "/api/native/v1/" + path))!
    var req = URLRequest(url: url, timeoutInterval: 60)
    req.httpMethod = method
    req.setValue("application/json", forHTTPHeaderField: "Accept")
    // The app's language, so the server's AI writes in it (docs/I18N.md).
    req.setValue(Bundle.main.preferredLocalizations.first ?? "es", forHTTPHeaderField: "Accept-Language")
    if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
    return req
  }

  private func perform(_ req: URLRequest) async throws -> (Data, URLResponse) {
    do { return try await session.data(for: req) } catch let e as URLError where e.code == .cancelled { throw CancellationError() }
    catch let e as URLError where e.code == .timedOut { throw APIError.timedOut } catch { throw APIError.offline }
  }

  private func check(_ res: URLResponse, _ data: Data) throws {
    let status = (res as? HTTPURLResponse)?.statusCode ?? 0
    guard !(200..<300).contains(status) else { return }
    let body = try? JSONValue.parse(data)
    throw APIError(status: status, message: Self.spanish(body?["statusMessage"]?.string ?? body?["message"]?.string, status), data: body?["data"])
  }

  /// The few auth messages the server still writes in English, in the app's words; any other as the server wrote it.
  static func spanish(_ m: String?, _ status: Int) -> String {
    switch m {
    case "Invalid email or password": String(localized: "El email o la contraseña no son correctos")
    case "An account with this email already exists": String(localized: "Ya hay una cuenta con ese email")
    case "Sign-ups are closed": String(localized: "Este servidor no admite cuentas nuevas")
    case "Sign-ups are invite only": String(localized: "Este servidor solo admite cuentas con invitación")
    case "Enter a valid email address": String(localized: "Escribe un email válido")
    case "Password must be 8 to 200 characters": String(localized: "La contraseña debe tener entre 8 y 200 caracteres")
    case let m? where !m.isEmpty: m
    default:
      switch status {
      case 401: String(localized: "Tu sesión ha caducado: vuelve a entrar")
      case 413: String(localized: "El PDF ocupa más de 10 MB")
      case 429: String(localized: "Demasiados intentos: espera un poco")
      case 502, 503: String(localized: "El servidor no está disponible ahora")
      default: String(localized: "El servidor respondió \(status)")
      }
    }
  }

  static func multipart(boundary: String, fields: [(String, String)], files: [(String, String, String, Data)]) -> Data {
    var d = Data()
    func line(_ s: String) { d.append(Data((s + "\r\n").utf8)) }
    for (name, filename, type, data) in files {
      line("--\(boundary)")
      line("Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename.replacingOccurrences(of: "\"", with: ""))\"")
      line("Content-Type: \(type)")
      line("")
      d.append(data); line("")
    }
    for (name, value) in fields {
      line("--\(boundary)")
      line("Content-Disposition: form-data; name=\"\(name)\"")
      line("")
      line(value)
    }
    line("--\(boundary)--")
    return d
  }
}
