import FinanceCore
import FinanceData
import FinanceServer
import Foundation

/// Moving between modes (DATA_AND_SYNC.md): a guided copy, never a silent switch. The source stays as it was.
extension AppModel {
  /// Device → server: each file with its payslips as readings (no AI), the rest as an import, then renta and cards.
  /// 409 "ya está subido" counts as done.
  func moveToServer(_ client: APIClient, user: ServerUser) async throws {
    let from = device()
    let token = await client.token
    Keychain.set(token, Keychain.server, client.base.absoluteString)
    let a = ServerAccount(base: client.base, user: user)
    let to = serverStore(a, token: token)
    await to.refresh()
    let groups = try from.files()
    let filed = Set(groups.flatMap(\.ids))
    let loose = from.payslips.filter { !filed.contains($0.id) }
    move = Move(done: 0, total: from.payslips.count)
    defer { move = nil }
    for g in groups {
      let readings = try g.ids.compactMap { id in from.payslips.first { $0.id == id } }.map { try clean($0.json) }
      do { _ = try await to.add(pdf: g.data, fileName: g.fileName, readings: readings) } catch let e as APIError where e.status == 409 {}
      move?.done += g.ids.count
    }
    if !loose.isEmpty { _ = try await to.importJSON(exportJSON(loose)) }
    move?.done = from.payslips.count
    for p in from.profiles { try await to.save(profile: p) }
    if let cards = from.cards { try await to.save(cards: cards) }
    // ponytail: chats and dashboards join the move with M6 and M7.
    account = a
    store = to
    previous = nil
    storage = .server
    needsSignIn = false
  }

  /// Server → device: a full sync, every PDF downloaded, all written into the iCloud store (sameSlip skips what's
  /// there). The server account stays.
  func moveToDevice() async throws {
    guard let from = server else { return }
    let to = device()
    await from.refresh()
    let ps = from.payslips
    move = Move(done: 0, total: ps.count)
    defer { move = nil }
    var order: [String] = [], files: [String: (data: Data, name: String, ps: [Payslip])] = [:], loose: [Payslip] = []
    for p in ps {
      guard p.hasPdf == true, let url = try await from.pdf(for: p.id) else { loose.append(p); continue }
      let key = url.lastPathComponent
      if files[key] == nil {
        order.append(key)
        files[key] = (try Data(contentsOf: url), p.fileName ?? "nomina.pdf", [])
      }
      files[key]!.ps.append(p)
    }
    for key in order {
      let f = files[key]!
      do { _ = try await to.add(pdf: f.data, fileName: f.name, readings: try f.ps.map { try clean($0.json) }) } catch let e as APIError where e.status == 409 {}
      move?.done += f.ps.count
    }
    if !loose.isEmpty { _ = try await to.importJSON(exportJSON(loose)) }
    move?.done = ps.count
    for p in from.profiles { try await to.save(profile: p) }
    if let cards = from.cards { try await to.save(cards: cards) }
    store = to
    previous = nil
    storage = .device
  }
}
