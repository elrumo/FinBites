import FinanceAI
import FinanceCore
import FinanceServer
import Foundation

/// The AI tasks beyond reading payslips: one card (cardAi) and one renta wizard step (rentaStep), on this device's
/// engine or, with the server's AI chosen, on the server's own routes.
extension AppModel {
  private var serverRuns: Bool { ai.primary == .server && server != nil }

  /// A card from `prompt` (a change to `current`) on `year`'s data; one more go when a formula fails. Not stored.
  func askCard(prompt: String, current: Card?, year: Int) async throws -> Card {
    if serverRuns, let s = server {
      let j = try await s.client.send("POST", "cards/ai", json: ["prompt": .string(prompt), "card": current?.json, "year": JSONValue(year)])
      guard let c = cleanCards(.array([j])).first else { throw APIError(status: 502, message: String(localized: "La IA no devolvió una tarjeta válida")) }
      return c
    }
    let data = cardData(store.payslips, store.profiles, year, discount ?? 0)
    guard data.a != nil else { throw APIError(status: 400, message: String(localized: "No hay nóminas de \(String(year))")) }
    var messages = [AIMessage(role: "user", content: CardPrompts.request(data, prompt: prompt, current: current))]
    for attempt in 0..<2 {
      let answer = try await router(preferring: nil).answer(.card, AIRequest(system: CardPrompts.system + AppLanguage.rule, messages: messages, maxTokens: 8000))
      var problem = ""
      do {
        guard var c = cleanCards(.array([try JSONValue.parse(Self.jsonObject(answer.text))])).first else { throw FinanceError("le faltan label o value") }
        c.id = current?.id ?? ""
        for t in [c.label, c.value, c.hint, c.tone] { _ = try fill(t, data) }
        return c
      } catch let e as FinanceError {
        problem = e.message
      } catch {
        problem = "\(error)"
      }
      if attempt == 1 { throw APIError(status: 502, message: String(localized: "La IA no devolvió una tarjeta válida (\(problem)): prueba otra vez o con otro modelo")) }
      messages += [AIMessage(role: "assistant", content: answer.text), AIMessage(role: "user", content: CardPrompts.retry(problem))]
    }
    throw CancellationError()
  }

  /// The renta wizard's next step for `year`: the answer joins the facts, the model returns the items and the next
  /// question. Stored.
  func rentaStep(year: Int, answer: String?) async throws {
    if serverRuns, let s = server {
      _ = try await s.client.send("POST", "renta/wizard", json: ["year": JSONValue(year), "answer": answer.map(JSONValue.string)])
      await s.refresh()
      return
    }
    guard store.payslips.contains(where: { $0.year == year }) else { throw APIError(status: 400, message: String(localized: "No hay nóminas de \(String(year))")) }
    var p = store.profiles.first { $0.year == year } ?? emptyProfile(year)
    if let answer = answer.map({ String($0.prefix(500)) }), !answer.isEmpty {
      p.facts.append(p.next.map { "\($0.text) → \(answer)" } ?? answer)
    }
    let context = RentaPrompts.context(store.payslips, profiles: store.profiles, profile: p, year: year, memories: store.memories)
    let reply = try await router(preferring: nil).answer(.renta, AIRequest(system: RentaPrompts.wizard(year: year) + AppLanguage.rule, messages: [AIMessage(role: "user", content: context)], maxTokens: 16_000))
    guard let out = try? JSONValue.parse(Self.jsonObject(reply.text)) else {
      throw APIError(status: 502, message: String(localized: "La IA no devolvió una respuesta válida: prueba otra vez o con otro modelo"))
    }
    var next = p.json
    if case .object(var o) = next {
      if out["items"]?.array != nil { o["items"] = out["items"] }
      o["next"] = p.facts.count >= RentaPrompts.maxFacts ? .null : (out["question"] ?? .null)
      if let s = out["summary"] { o["summary"] = s }
      next = .object(o)
    }
    try await store.save(profile: try cleanProfile(next))
  }

  /// The `{…}` in a model's answer, as the web's `text.slice(indexOf('{'), lastIndexOf('}') + 1)`.
  static func jsonObject(_ text: String) -> String {
    guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a <= b else { return "" }
    return String(text[a...b])
  }
}

extension AIRouter {
  /// One complete answer from the first allowed engine whose context holds the request; the next one when PCC can't.
  func answer(_ task: AITask, _ r: AIRequest) async throws -> AIAnswer {
    let e = try await engine(for: task, size: estimateTokens(r.system + r.messages.map(\.content).joined()))
    do { return try await e.complete(r) } catch {
      guard let next = await fallback(after: e, for: task, error) else { throw error }
      return try await next.complete(r)
    }
  }
}
