import FinanceCore
import FinanceServer
import Foundation
import Testing
@testable import FinanceData

/// Answers every request with whatever `handler` says, and records what was asked.
final class StubProtocol: URLProtocol, @unchecked Sendable {
  nonisolated(unsafe) static var handler: @Sendable (URLRequest) -> (Int, JSONValue) = { _ in (500, .null) }
  nonisolated(unsafe) static var requests: [URLRequest] = []

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    Self.requests.append(request)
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
}
