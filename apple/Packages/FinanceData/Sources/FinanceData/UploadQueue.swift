import FinanceCore
import FinanceServer
import Foundation

/// A statement, a broker's PDF or a work document to send once the server is reachable: chosen offline or shared from
/// another app, it waits here, the file next to the cache (`<cache>.uploads/<id>`), and goes at once and with each
/// sync (launch, back in the app, network back).
public struct PendingUpload: Sendable, Identifiable, Equatable {
  public enum Kind: String, Sendable {
    /// `POST /api/imports/commit` with the import's fields (ImportRequest.fields).
    case statement
    /// `POST /api/investments/import/preview`, then its commit with `account` and `name`.
    case broker
    /// `POST /api/native/v1/workdocs`: the file is its JSON body `{ kind, name, text }`, the text already read here.
    case workdoc
  }
  public let id: String
  public let kind: Kind
  public let fileName: String
  public let fields: [(String, String)]
  public let createdAt: String
  public var attempts = 0
  public var lastError: String?

  public static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.attempts == b.attempts && a.lastError == b.lastError }

  var json: JSONValue {
    ["id": .string(id), "kind": .string(kind.rawValue), "fileName": .string(fileName), "createdAt": .string(createdAt),
     "fields": .array(fields.map { [.string($0.0), .string($0.1)] }), "attempts": JSONValue(attempts), "lastError": lastError.map(JSONValue.string)]
  }

  init(id: String, kind: Kind, fileName: String, fields: [(String, String)]) {
    self.id = id; self.kind = kind; self.fileName = fileName; self.fields = fields; createdAt = isoString(.now)
  }

  init?(_ j: JSONValue) {
    guard let id = j["id"]?.string, let kind = j["kind"]?.string.flatMap(Kind.init), let name = j["fileName"]?.string else { return nil }
    self.id = id; self.kind = kind; fileName = name
    fields = (j["fields"]?.array ?? []).compactMap { f in f[0]?.string.flatMap { k in f[1]?.string.map { (k, $0) } } }
    createdAt = j["createdAt"]?.string ?? ""
    attempts = Int(j["attempts"]?.number ?? 0)
    lastError = j["lastError"]?.string
  }
}

extension ServerStore {
  private var uploadsDir: URL? { meta.map { $0.deletingPathExtension().deletingPathExtension().appendingPathExtension("uploads") } }

  /// Keeps a file to import when the server answers again; tries at once.
  public func queue(_ kind: PendingUpload.Kind, fileName: String, data: Data, fields: [(String, String)]) async throws {
    guard let dir = uploadsDir else { throw APIError.offline }
    let u = PendingUpload(id: UUID().uuidString, kind: kind, fileName: fileName, fields: fields)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try data.write(to: dir.appending(path: u.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    uploads.append(u)
    writeMeta()
    Task { await sendUploads() }
  }

  /// Forget a queued file.
  public func drop(upload id: String) {
    uploads.removeAll { $0.id == id }
    if let dir = uploadsDir { try? FileManager.default.removeItem(at: dir.appending(path: id)) }
    writeMeta()
  }

  /// Sends the queued files in order; stops at the first that can't reach the server. One that the server refuses (or
  /// that failed 3 times on its side) is dropped and said.
  func sendUploads() async {
    guard !sendingUploads, let dir = uploadsDir else { return }
    sendingUploads = true
    defer { sendingUploads = false; writeMeta() }
    for u in uploads {
      guard let data = try? Data(contentsOf: dir.appending(path: u.id)) else { drop(upload: u.id); continue }
      do {
        let done: String
        switch u.kind {
        case .statement:
          let type = data.starts(with: Data("%PDF-".utf8)) ? "application/pdf" : "application/octet-stream"
          let inserted = Int(try await web(upload: "/api/imports/commit", fields: u.fields, files: [("file", u.fileName, type, data)])["inserted"]?.number ?? 0)
          done = String(localized: "«\(u.fileName)» importado: \(inserted) movimientos nuevos")
        case .broker:
          let p = try await web(upload: "/api/investments/import/preview", files: [("file", u.fileName, "application/pdf", data)])
          var body = JSONObject()
          body["token"] = p["token"]
          for (k, v) in u.fields { body[k] = .string(v) }
          let inserted = Int(try await web("POST", "/api/investments/import/commit", json: .object(body))["inserted"]?.number ?? 0)
          done = String(localized: "«\(u.fileName)» importado: \(inserted) movimientos nuevos")
        case .workdoc:
          _ = try await client.send("POST", "workdocs", json: try JSONValue.parse(data))
          done = String(localized: "«\(u.fileName)» añadido a tus documentos")
        }
        drop(upload: u.id)
        onUploaded?(done, false)
      } catch let e as APIError where e == .offline || e.isUnauthorized || (e.status >= 500 && u.attempts < 2) {
        if let i = uploads.firstIndex(where: { $0.id == u.id }) { uploads[i].attempts += 1; uploads[i].lastError = e.message }
        if e == .offline || e.isUnauthorized { return }
      } catch {
        drop(upload: u.id)
        onUploaded?(String(localized: "No se pudo importar «\(u.fileName)»: \(error.localizedDescription)"), true)
      }
    }
  }
}
