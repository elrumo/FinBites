import FinanceCore
import FinanceServer
import Foundation
import Testing
@testable import FinanceData

/// Answers every request with whatever `handler` says, and records what was asked.
final class StubProtocol: URLProtocol, @unchecked Sendable {
  nonisolated(unsafe) static var handler: @Sendable (URLRequest) -> (Int, JSONValue) = { _ in (500, .null) }
  nonisolated(unsafe) static var requests: [URLRequest] = []
  /// Each request's JSON body, in order (nil for none).
  nonisolated(unsafe) static var bodies: [JSONValue?] = []
  /// No network: every request fails as if offline.
  nonisolated(unsafe) static var offline = false

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    if Self.offline { return client!.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    Self.requests.append(request)
    var data = request.httpBody ?? Data()
    if let stream = request.httpBodyStream {
      stream.open()
      var buffer = [UInt8](repeating: 0, count: 4096)
      while case let n = stream.read(&buffer, maxLength: buffer.count), n > 0 { data.append(buffer, count: n) }
      stream.close()
    }
    Self.bodies.append(try? JSONValue.parse(data))
    let (status, body) = Self.handler(request)
    let res = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
    client?.urlProtocol(self, didReceive: res, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(body.stringify().utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}

@MainActor @Suite(.serialized) struct ServerStoreTests {
  let store: ServerStore
  let slips: [Payslip] = Array(fixturePayslips.prefix(2)).enumerated().map { i, p in
    var p = p
    p.id = "srv\(i)"; p.updatedAt = "2026-12-01T10:00:00.000Z"; p.hasPdf = i == 0; p.fileName = i == 0 ? "enero.pdf" : nil
    return p
  }

  init() {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubProtocol.self]
    StubProtocol.requests = []
    StubProtocol.bodies = []
    StubProtocol.offline = false
    let client = APIClient(base: URL(string: "https://nominas.test")!, token: "r:abc", session: URLSession(configuration: config))
    store = ServerStore(client: client, user: ServerUser(["objectId": "u1", "email": "ana@example.es"]), cache: nil)
  }

  func syncAnswer(changed: [Payslip], ids: [String], time: String) -> JSONValue {
    ["serverTime": .string(time), "full": false, "user": ["objectId": "u1", "email": "ana@example.es", "username": "ana@example.es", "name": "Ana"],
     "payslips": ["changed": .array(changed.map(\.json)), "ids": .array(ids.map(JSONValue.string))],
     "dashboards": ["changed": [], "ids": []], "chats": [],
     "renta": .array(fixtureProfiles.prefix(1).map(\.json)), "cards": .null,
     "memories": [["id": "m1", "text": "Descuento ESPP del 15 %", "key": "esppDiscount", "value": 15, "updatedAt": "2026-12-01T10:00:00.000Z"]]]
  }

  @Test func syncFromEmpty() async {
    let a1 = syncAnswer(changed: slips, ids: slips.map(\.id), time: "2026-12-15T10:00:00.000Z"); StubProtocol.handler = { _ in (200, a1) }
    await store.refresh()
    #expect(store.status == .idle && store.lastSync != nil)
    #expect(store.payslips.map(\.id).sorted() == ["srv0", "srv1"])
    #expect(store.payslips.first { $0.id == "srv0" }?.hasPdf == true && store.payslips.first { $0.id == "srv0" }?.fileName == "enero.pdf")
    #expect(store.payslips.first { $0.id == "srv1" }?.hasPdf == nil)
    #expect(store.profiles == Array(fixtureProfiles.prefix(1)) && store.cards == nil)
    #expect(memoryValue(store.memories, .esppDiscount) == 15 && store.user.name == "Ana")
    #expect(StubProtocol.requests.last?.url?.absoluteString == "https://nominas.test/api/native/v1/sync")
    #expect(StubProtocol.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer r:abc")
  }

  @Test func incrementalSyncDropsWhatTheServerDeleted() async {
    let a1 = syncAnswer(changed: slips, ids: slips.map(\.id), time: "2026-12-15T10:00:00.000Z"); StubProtocol.handler = { _ in (200, a1) }
    await store.refresh()
    let a2 = syncAnswer(changed: [], ids: ["srv1"], time: "2026-12-15T11:00:00.000Z"); StubProtocol.handler = { _ in (200, a2) }
    await store.refresh()
    #expect(StubProtocol.requests.last?.url?.query() == "since=2026%2D12%2D15T10%3A00%3A00%2E000Z")
    #expect(store.payslips.map(\.id) == ["srv1"])
  }

  @Test func unauthorizedSignsOutAndKeepsTheCache() async {
    let a1 = syncAnswer(changed: slips, ids: slips.map(\.id), time: "2026-12-15T10:00:00.000Z"); StubProtocol.handler = { _ in (200, a1) }
    await store.refresh()
    var told = false
    store.onUnauthorized = { told = true }
    StubProtocol.handler = { _ in (401, ["statusCode": 401, "statusMessage": "Unauthorized"]) }
    await store.refresh()
    #expect(told && store.status == .signedOut && store.payslips.count == 2)
  }

  @Test func deleteGoesToTheServer() async throws {
    let a1 = syncAnswer(changed: slips, ids: slips.map(\.id), time: "2026-12-15T10:00:00.000Z"); StubProtocol.handler = { _ in (200, a1) }
    await store.refresh()
    StubProtocol.handler = { _ in (200, ["ok": true]) }
    try await store.delete(payslip: "srv0")
    #expect(StubProtocol.requests.last?.httpMethod == "DELETE" && StubProtocol.requests.last?.url?.path() == "/api/native/v1/payslips/srv0")
    #expect(store.payslips.map(\.id) == ["srv1"])
    // Already deleted elsewhere: a 404 still drops it here.
    StubProtocol.handler = { _ in (404, ["statusCode": 404, "statusMessage": "No encontrada"]) }
    try await store.delete(payslip: "srv1")
    #expect(store.payslips.isEmpty)
  }

  @Test func offlineKeepsTheCache() async {
    let a1 = syncAnswer(changed: slips, ids: slips.map(\.id), time: "2026-12-15T10:00:00.000Z"); StubProtocol.handler = { _ in (200, a1) }
    await store.refresh()
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 1
    let offline = ServerStore(client: APIClient(base: URL(string: "http://127.0.0.1:9")!, token: "r:x", session: URLSession(configuration: config)),
                              user: ServerUser(["objectId": "u1"]), cache: nil)
    await offline.refresh()
    #expect(offline.status == .offline(pending: 0))
  }

  @Test func cacheSurvivesReopening() async throws {
    let url = URL.temporaryDirectory.appending(path: "fb-server-\(UUID().uuidString)/s.store")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubProtocol.self]
    let client = APIClient(base: URL(string: "https://nominas.test")!, token: "r:abc", session: URLSession(configuration: config))
    let a1 = syncAnswer(changed: slips, ids: slips.map(\.id), time: "2026-12-15T10:00:00.000Z"); StubProtocol.handler = { _ in (200, a1) }
    do {
      let s = ServerStore(client: client, user: ServerUser(["objectId": "u1"]), cache: url)
      await s.refresh()
    }
    let again = ServerStore(client: client, user: ServerUser(["objectId": "u1"]), cache: url)
    #expect(again.payslips.count == 2 && memoryValue(again.memories, .esppDiscount) == 15 && again.lastSync != nil)
    let a2 = syncAnswer(changed: [], ids: slips.map(\.id), time: "2026-12-15T12:00:00.000Z"); StubProtocol.handler = { _ in (200, a2) }
    await again.refresh()
    #expect(StubProtocol.requests.last?.url?.query()?.hasPrefix("since=") == true)
    #expect(ServerStore.cacheURL(base: URL(string: "https://a.es")!, userId: "u1").lastPathComponent.count == 64 + 6)
  }

  // MARK: The outbox

  func sent() -> [String] { StubProtocol.requests.map { "\($0.httpMethod!) \($0.url!.path())" } }

  @Test func offlineEditIsSentLater() async throws {
    let a1 = syncAnswer(changed: slips, ids: slips.map(\.id), time: "2026-12-15T10:00:00.000Z"); StubProtocol.handler = { _ in (200, a1) }
    await store.refresh()
    var p = store.payslips.first { $0.id == "srv0" }!
    p.kind = "Paga extra"
    StubProtocol.offline = true
    try await store.update(p)
    #expect(store.status == .offline(pending: 1))
    #expect(store.payslips.first { $0.id == "srv0" }?.kind == "Paga extra")

    StubProtocol.offline = false
    var saved = p
    saved.updatedAt = "2026-12-15T12:00:00.000Z"
    let a2 = syncAnswer(changed: [saved], ids: slips.map(\.id), time: "2026-12-15T12:00:00.000Z")
    let answer = saved.json
    StubProtocol.handler = { r in r.httpMethod == "PUT" ? (200, answer) : (200, a2) }
    StubProtocol.requests = []
    StubProtocol.bodies = []
    await store.refresh()
    #expect(store.pending == 0 && store.status == .idle)
    #expect(sent() == ["PUT /api/native/v1/payslips/srv0", "GET /api/native/v1/sync"])
    #expect(StubProtocol.bodies.first??["baseUpdatedAt"]?.string == "2026-12-01T10:00:00.000Z")
    #expect(store.payslips.first { $0.id == "srv0" }?.updatedAt == "2026-12-15T12:00:00.000Z")
  }

  @Test func conflictKeepsBothCopies() async throws {
    let a1 = syncAnswer(changed: slips, ids: slips.map(\.id), time: "2026-12-15T10:00:00.000Z"); StubProtocol.handler = { _ in (200, a1) }
    await store.refresh()
    var mine = store.payslips.first { $0.id == "srv0" }!
    mine.kind = "Mía"
    var theirs = mine
    theirs.kind = "Suya"
    theirs.updatedAt = "2026-12-14T09:00:00.000Z"
    let current = theirs.json
    StubProtocol.handler = { _ in (409, ["statusCode": 409, "statusMessage": "Cambiada en otro dispositivo", "data": ["current": current]]) }
    try await store.update(mine)
    #expect(store.conflicts["srv0"]?.kind == "Suya")
    #expect(store.payslips.first { $0.id == "srv0" }?.kind == "Mía" && store.pending == 0)

    var kept = mine
    kept.updatedAt = "2026-12-15T13:00:00.000Z"
    let answer = kept.json
    StubProtocol.handler = { _ in (200, answer) }
    StubProtocol.bodies = []
    try await store.resolve(conflict: "srv0", keepMine: true)
    #expect(store.conflicts.isEmpty && store.pending == 0)
    #expect(StubProtocol.bodies.first??["baseUpdatedAt"]?.string == "2026-12-14T09:00:00.000Z")
    #expect(store.payslips.first { $0.id == "srv0" }?.kind == "Mía")
  }

  @Test func chatMadeOfflineGetsItsServerId() async throws {
    StubProtocol.offline = true
    let c = try await store.save(chat: Chat(messages: [ChatTurn(role: "user", content: "Hola")]))
    #expect(c.id.hasPrefix("local-") && store.chats.first?.id == c.id && store.pending == 1)
    #expect(try await store.chat(c.id).messages.map(\.content) == ["Hola"])

    StubProtocol.offline = false
    StubProtocol.handler = { r in
      r.httpMethod == "POST" ? (200, ["id": "c1", "updatedAt": "2026-12-15T10:00:00.000Z"]) : (200, ["id": "c1", "updatedAt": "2026-12-15T11:00:00.000Z"])
    }
    var next = c
    next.messages.append(ChatTurn(role: "assistant", content: "¿Qué tal?"))
    let saved = try await store.save(chat: next)
    #expect(saved.id == "c1" && store.chats.map(\.id) == ["c1"] && store.pending == 0)
    #expect(sent() == ["POST /api/native/v1/chats", "PUT /api/native/v1/chats/c1"])
    #expect(StubProtocol.bodies.last??["baseUpdatedAt"]?.string == "2026-12-15T10:00:00.000Z")
  }

  @Test func refusedEditThrowsAndIsDropped() async throws {
    let a1 = syncAnswer(changed: slips, ids: slips.map(\.id), time: "2026-12-15T10:00:00.000Z")
    StubProtocol.handler = { r in r.httpMethod == "PUT" ? (422, ["statusCode": 422, "statusMessage": "El mes no es válido"]) : (200, a1) }
    await store.refresh()
    var p = store.payslips.first { $0.id == "srv0" }!
    p.kind = "Rara"
    await #expect(throws: APIError.self) { try await store.update(p) }
    #expect(store.pending == 0)
    #expect(store.payslips.first { $0.id == "srv0" }?.kind == slips[0].kind) // the server's copy is back
  }

  @Test func mergeKeepsBothSidesTurns() {
    let t = { (r: String, c: String) -> JSONValue in ["role": .string(r), "content": .string(c)] }
    let merged = mergeTurns(server: [t("user", "a"), t("assistant", "b"), t("user", "s")],
                            local: [t("user", "a"), t("assistant", "b"), t("user", "l"), t("assistant", "m")])
    #expect(merged.map { $0["content"]?.string } == ["a", "b", "s", "l", "m"])
  }

  // MARK: Files to upload

  @Test func sharedWorkDocWaitsOfflineAndIsSentLater() async throws {
    let url = URL.temporaryDirectory.appending(path: "fb-server-\(UUID().uuidString)/s.store")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubProtocol.self]
    let client = APIClient(base: URL(string: "https://nominas.test")!, token: "r:abc", session: URLSession(configuration: config))
    let body: JSONValue = ["kind": "convenio", "name": "Convenio", "text": "Artículo 1"]
    StubProtocol.offline = true
    do {
      let s = ServerStore(client: client, user: ServerUser(["objectId": "u1"]), cache: url)
      try await s.queue(.workdoc, fileName: "convenio.pdf", data: Data(body.stringify().utf8), fields: [])
      for _ in 0..<200 where s.uploads.first?.attempts == 0 { try await Task.sleep(for: .milliseconds(10)) }
      // Tried at once (and maybe again by the network monitor), kept.
      #expect(s.uploads.map(\.kind) == [.workdoc] && (s.uploads.first?.attempts ?? 0) >= 1)
    }
    // The app opened again: it's still there, and goes with the next sync.
    let again = ServerStore(client: client, user: ServerUser(["objectId": "u1"]), cache: url)
    #expect(again.uploads.map(\.fileName) == ["convenio.pdf"] && again.uploads.first?.kind == .workdoc)
    StubProtocol.offline = false
    let a1 = syncAnswer(changed: [], ids: [], time: "2026-12-15T10:00:00.000Z")
    StubProtocol.handler = { r in r.url!.path().hasSuffix("/workdocs") ? (200, ["id": "d1"]) : (200, a1) }
    var said: [String] = []
    again.onUploaded = { text, failed in if !failed { said.append(text) } }
    await again.refresh()
    #expect(again.uploads.isEmpty && said.count == 1)
    #expect(sent().contains("POST /api/native/v1/workdocs"))
    #expect(StubProtocol.bodies.compactMap { $0?["kind"]?.string } == ["convenio"])
  }
}
