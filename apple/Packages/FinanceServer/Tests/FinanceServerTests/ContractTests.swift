import FinanceCore
import FinanceServer
import Foundation
import Testing

// apple/contract/smoke.ts's flow, through APIClient, against a running server (AGENTS.md, "Running the server
// locally"): FB_SERVER_URL=http://localhost:3100 swift test --filter ContractTests. Each run signs up a new user and
// deletes it at the end.

let serverURL = ProcessInfo.processInfo.environment["FB_SERVER_URL"]

/// The status a call ends with: 200 on success, the server's otherwise.
func status(_ op: () async throws -> Void) async -> Int {
  do { try await op(); return 200 } catch let e as APIError { return e.status } catch { return -1 }
}

func reading(_ month: Int, net: Double = 2200) -> JSONValue {
  ["year": 2026, "month": .number(Double(month)), "kind": "Ordinaria",
   "items": [["Salario base", 3000, 0, "fixed"], ["IRPF", 0, 600, "tax"], ["Cotización", 0, 200, "ss"]],
   "employer": [["Contingencias comunes", 700]], "gross": 3000, "ded": 800, "net": .number(net), "rate": 20]
}

func pdf(_ text: String) -> (String, String, String, Data) { ("file", "\(text).pdf", "application/pdf", Data("%PDF-1.4\n% \(text)\n%%EOF".utf8)) }

@Test(.enabled(if: serverURL != nil, "FB_SERVER_URL is not set"))
func contract() async throws {
  let base = try APIClient.normalize(serverURL!)
  let email = "ana+\(UUID().uuidString.prefix(8).lowercased())@example.es"
  let session = URLSession(configuration: .ephemeral)

  let info = try await APIClient.info(base, session: session)
  #expect(info.app == "financeBites" && info.mode == "full" && info.api.contains(1) && info.signup == .open && !info.serverAI)
  // A fresh fake-parse server reports setupNeeded (no admin yet), which the app refuses: only the API is checked here.

  // Account
  let api = APIClient(base: base, session: session)
  let user = try await api.signup(name: "Ana", email: email.uppercased(), password: "correct-horse")
  #expect(user.email == email && user.name == "Ana")
  #expect(await api.token?.hasPrefix("r:") == true)
  #expect(await status { _ = try await APIClient(base: base, session: session).signup(name: "", email: email, password: "correct-horse") } == 409)
  let stranger = APIClient(base: base, session: session)
  var wrong: APIError?
  do { _ = try await stranger.login(email: email, password: "wrong") } catch let e as APIError { wrong = e }
  #expect(wrong?.status == 401 && wrong?.message == "El email o la contraseña no son correctos")
  _ = try await api.login(email: email, password: "correct-horse")
  #expect(await status { _ = try await stranger.me() } == 401)
  #expect(try await api.me().name == "Ana")

  // Sync from empty
  let first = try await api.sync(since: nil)
  #expect(first["full"] == true && first["payslips"]?["changed"]?.array?.isEmpty == true && first["cards"] == .null && first["chats"]?.array != nil)
  let firstTime = try #require(first["serverTime"]?.string)

  // Uploads with on-device readings: plain, again (409), without readings (503: no server AI), streamed.
  let up = try await api.upload("POST", "payslips", fields: [("readings", JSONValue.array([reading(1), reading(2, net: 2000)]).stringify())],
                                files: [pdf("enero-febrero")])
  let slips = try #require(up.array)
  #expect(slips.count == 2 && slips[0]["status"] == "ok" && slips[1]["status"] == "review" && slips[0]["hasPdf"] == true && slips[0]["updatedAt"] != nil)
  let jan = try #require(slips[0]["id"]?.string), feb = slips[1]
  #expect(await status { try await api.upload("POST", "payslips", fields: [("readings", JSONValue.array([reading(1)]).stringify())], files: [pdf("enero-febrero")]) } == 409)
  #expect(await status { try await api.upload("POST", "payslips", fields: [], files: [pdf("marzo")]) } == 503)
  var events: [SSEEvent] = []
  for try await e in try await api.stream("POST", "payslips", multipart: ([("readings", JSONValue.array([reading(3)]).stringify())], [pdf("marzo")])) {
    events.append(e)
  }
  #expect(events.first?.type == "step" && events.last?.type == "result" && events.last?.data.array?.count == 1, "\(events.map(\.type))")

  // The PDF, with its ETag
  let (file, etag) = try await api.download("payslips/\(jan)/pdf")
  #expect(file.map { String(decoding: $0, as: UTF8.self).contains("enero-febrero") } == true && etag != nil)

  // Edits: stale (409 with the current copy), then on its version
  let febId = try #require(feb["id"]?.string)
  var o = reading(2).object!
  o["baseUpdatedAt"] = "2020-01-01T00:00:00.000Z"
  var body = JSONValue.object(o)
  var conflict: APIError?
  do { try await api.send("PUT", "payslips/\(febId)", json: body) } catch let e as APIError { conflict = e }
  #expect(conflict?.status == 409 && conflict?.data?["current"]?["id"]?.string == febId)
  o["baseUpdatedAt"] = feb["updatedAt"]
  body = .object(o)
  let edited = try await api.send("PUT", "payslips/\(febId)", json: body)
  #expect(edited["status"] == "ok" && edited["net"] == 2200 && edited["updatedAt"] != feb["updatedAt"] && edited["hasPdf"] == true)

  // Sync since, and a deletion
  var since = try await api.sync(since: firstTime)
  #expect(since["full"] == false && since["payslips"]?["ids"]?.array?.count == 3 && since["payslips"]?["changed"]?.array?.count == 3)
  try await api.send("DELETE", "payslips/\(jan)")
  since = try await api.sync(since: firstTime)
  let ids = since["payslips"]?["ids"]?.array?.compactMap(\.string) ?? []
  #expect(!ids.contains(jan) && ids.count == 2)
  #expect(await status { _ = try await api.sync(since: "yesterday") } == 400)

  // Import is idempotent
  let imported = try await api.send("POST", "payslips/import", json: [reading(4), reading(4)])
  #expect(imported["imported"] == 1 && imported["skipped"] == 1)

  // Renta and cards come back in sync
  let profile = try await api.send("PUT", "renta/2026", json: ["facts": ["Vive de alquiler"], "items": [["kind": "extraDed", "label": "Alquiler", "amount": 400, "note": "Madrid"]], "next": .null, "summary": ""])
  #expect(profile["year"] == 2026 && profile["items"]?.array?.count == 1)
  #expect(await status { try await api.send("PUT", "renta/1800", json: [:]) } == 400)
  let cards = try await api.send("PUT", "cards", json: ["cards": [["id": "x", "label": "Neto", "icon": "i-lucide-wallet", "value": "{eur(a.net)}", "hint": "", "tone": ""]]])
  #expect(cards["cards"]?.array?.count == 1)
  let all = try await api.sync(since: nil)
  #expect(all["renta"]?.array?.count == 1 && all["cards"]?.array?.count == 1 && cleanProfiles(all["renta"]).count == 1)
  #expect(try JSONDecoder().decode([Payslip].self, from: Data((all["payslips"]?["changed"] ?? []).stringify().utf8)).count == 3)

  // No server AI
  #expect(try await api.send("GET", "models").array?.isEmpty == true)
  #expect(await status { try await api.send("POST", "ask", json: ["messages": [["role": "user", "content": "hola"]]]) } == 503)

  // Password change: a fresh token, the old one dead
  let old = try #require(await api.token)
  let fresh = try await api.changePassword(current: "correct-horse", next: "battery-staple")
  #expect(fresh != old && fresh.hasPrefix("r:"))
  #expect(await status { _ = try await APIClient(base: base, token: old, session: session).me() } == 401)
  #expect(try await api.me().email == email)

  // Account deletion
  #expect(await status { try await api.deleteAccount(password: "nope") } == 401)
  #expect(await api.token == fresh)
  try await api.deleteAccount(password: "battery-staple")
  #expect(await api.token == nil)
  #expect(await status { _ = try await APIClient(base: base, token: fresh, session: session).me() } == 401)
  #expect(await status { _ = try await APIClient(base: base, session: session).login(email: email, password: "battery-staple") } == 401)
  let dead = APIClient(base: base, token: fresh, session: session)
  await dead.logout()
  #expect(await dead.token == nil)
}
