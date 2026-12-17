import FinanceCore
import FinanceServer
import Foundation

/// One write waiting for the server (DATA_AND_SYNC.md, "The outbox"). Kept in the meta file, in order.
/// Files aren't ops: payslip PDFs go through the app's upload queue (Uploads.swift), and statements, broker PDFs and
/// work documents through PendingUpload (UploadQueue.swift).
struct OutboxOp: Equatable, Sendable {
  enum Kind: String, Sendable { case updatePayslip, deletePayslip, putRenta, putCards, putChat, deleteChat, putDashboard, deleteDashboard }
  var seq: Int
  var kind: Kind
  /// The payslip, chat or dashboard id (`local-…` until its POST answers), or the renta year.
  var target: String
  var body: JSONValue?
  var attempts = 0
  var lastError: String?

  var json: JSONValue {
    ["seq": JSONValue(Double(seq)), "kind": .string(kind.rawValue), "target": .string(target), "body": body,
     "attempts": JSONValue(Double(attempts)), "lastError": lastError.map(JSONValue.string)]
  }

  init(seq: Int, kind: Kind, target: String, body: JSONValue?) {
    self.seq = seq; self.kind = kind; self.target = target; self.body = body
  }

  init?(_ j: JSONValue) {
    guard let kind = j["kind"]?.string.flatMap(Kind.init), let target = j["target"]?.string else { return nil }
    self.init(seq: Int(j["seq"]?.number ?? 0), kind: kind, target: target, body: j["body"].flatMap { $0.isNull ? nil : $0 })
    attempts = Int(j["attempts"]?.number ?? 0)
    lastError = j["lastError"]?.string
  }

  /// The request it makes. Objects made offline are created with POST.
  var request: (method: String, path: String) {
    let local = target.hasPrefix("local-")
    switch kind {
    case .updatePayslip: return ("PUT", "payslips/\(target)")
    case .deletePayslip: return ("DELETE", "payslips/\(target)")
    case .putRenta: return ("PUT", "renta/\(target)")
    case .putCards: return ("PUT", "cards")
    case .putChat: return local ? ("POST", "chats") : ("PUT", "chats/\(target)")
    case .deleteChat: return ("DELETE", "chats/\(target)")
    case .putDashboard: return local ? ("POST", "dashboards") : ("PUT", "dashboards/\(target)")
    case .deleteDashboard: return ("DELETE", "dashboards/\(target)")
    }
  }
}

/// A conversation edited on two devices: the server's turns, then this device's turns after the part they share.
func mergeTurns(server: [JSONValue], local: [JSONValue]) -> [JSONValue] {
  let key = { (t: JSONValue) in "\(t["role"]?.string ?? "")\u{0}\(t["content"]?.string ?? "")" }
  var shared = 0
  while shared < server.count, shared < local.count, key(server[shared]) == key(local[shared]) { shared += 1 }
  return server + local.dropFirst(shared)
}

extension ServerStore {
  /// Queues a write and sends the queue. Offline it stays queued and this returns; a rejection of this op (4xx) throws.
  func enqueue(_ kind: OutboxOp.Kind, _ target: String, _ body: JSONValue?) async throws {
    let op = OutboxOp(seq: (outbox.map(\.seq).max() ?? 0) + 1, kind: kind, target: target, body: body)
    outbox.append(op)
    writeMeta()
    await flush()
    if let e = rejections.removeValue(forKey: op.seq) {
      await refresh()
      throw e
    }
  }

  /// Sends the queued writes in order, one at a time. Calls chain, so an op is never sent twice.
  public func flush() async {
    let previous = flushing
    let task = Task { await previous?.value; await drain() }
    flushing = task
    await task.value
  }

  private func drain() async {
    while let op = outbox.first {
      let (method, path) = op.request
      do {
        let j = try await call { try await client.send(method, path, json: op.body) }
        outbox.removeFirst()
        sent(op, j)
      } catch let e as APIError where e.status == 404 && method == "DELETE" {
        outbox.removeFirst() // already gone
      } catch let e as APIError where e.status == 409 {
        outbox.removeFirst()
        conflict(op, server: e.data?["current"])
      } catch let e as APIError where e == .offline || e.status >= 500 {
        // Kept, in order, for the next try (launch, coming back to the app, the network coming back, the next write).
        outbox[0].attempts += 1
        outbox[0].lastError = e.message
        status = e == .offline ? .offline(pending: outbox.count) : .error(e.message)
        break
      } catch let e as APIError where e.isUnauthorized {
        break // kept for after signing in
      } catch {
        // The server refused it: drop it, tell whoever made it, and get the server's copy back.
        outbox.removeFirst()
        rejections[op.seq] = error as? APIError ?? APIError(status: 0, message: error.localizedDescription)
        needsFullSync = true
      }
    }
    if outbox.isEmpty, case .offline = status { status = .idle }
    writeMeta()
  }

  /// A sent op's answer into the cache. Later ops on the same object now edit this version (`baseUpdatedAt`).
  private func sent(_ op: OutboxOp, _ j: JSONValue) {
    var id = op.target
    switch op.kind {
    case .updatePayslip:
      if let p = try? JSONDecoder().decode(Payslip.self, from: Data(j.stringify().utf8)) { upsert(p); try? context.save(); reload() }
    case .putRenta:
      if let p = try? cleanProfile(j) { store(profile: p) }
    case .putCards:
      cards = j["cards"].flatMap { $0.isNull ? nil : cleanCards($0) }
    case .putChat:
      id = j["id"]?.string ?? id
      let at = j["updatedAt"]?.string.flatMap(parseISODate) ?? .now
      if let i = chats.firstIndex(where: { $0.id == op.target }) { chats[i].id = id; chats[i].updatedAt = at }
    case .putDashboard:
      id = j["id"]?.string ?? id
      if let i = dashboards.firstIndex(where: { $0.id == op.target }) { dashboards[i].id = id; dashboards[i].updatedAt = j["updatedAt"]?.string }
    case .deletePayslip, .deleteChat, .deleteDashboard:
      return
    }
    if id != op.target { aliases[op.target] = id }
    for i in outbox.indices where outbox[i].target == op.target {
      outbox[i].target = id
      if outbox[i].kind == op.kind, case .object(var b) = outbox[i].body, let at = j["updatedAt"] { b["baseUpdatedAt"] = at; outbox[i].body = .object(b) }
    }
  }

  /// 409: the object changed on another device since this edit's version (DATA_AND_SYNC.md, "Conflicts").
  private func conflict(_ op: OutboxOp, server current: JSONValue?) {
    guard let current, case .object(var body) = op.body else { return }
    body["baseUpdatedAt"] = current["updatedAt"]
    switch op.kind {
    case .updatePayslip:
      // Both copies stay; the payslip's detail shows them side by side.
      if let theirs = try? JSONDecoder().decode(Payslip.self, from: Data(current.stringify().utf8)) { conflicts[op.target] = theirs }
    case .putChat:
      body["messages"] = .array(mergeTurns(server: current["messages"]?.array ?? [], local: body["messages"]?.array ?? []))
      requeue(op, body)
    case .putDashboard:
      // ponytail: this device's board wins whole; re-applying each widget change by id is DATA_AND_SYNC.md's ideal.
      requeue(op, body)
    default:
      return
    }
  }

  private func requeue(_ op: OutboxOp, _ body: JSONObject) {
    outbox.insert(OutboxOp(seq: op.seq, kind: op.kind, target: op.target, body: .object(body)), at: 0)
  }

  /// "Usar esta": keep this device's version (sent again on the server's) or take the server's.
  public func resolve(conflict id: String, keepMine: Bool) async throws {
    guard let theirs = conflicts.removeValue(forKey: id) else { return }
    writeMeta()
    if keepMine, var mine = payslips.first(where: { $0.id == id }) {
      mine.updatedAt = theirs.updatedAt
      try await update(mine)
    } else {
      upsert(theirs)
      try context.save()
      reload()
    }
  }
}
