import FinanceAI
import FinanceCore
import FinanceData
import FinanceServer
import Foundation

/// One answer as it arrives (SERVER_API.md, "ask" events).
enum AskEvent: Sendable {
  case reasoning(String)
  case tool(id: String, name: String, args: JSONValue, result: JSONValue?)
  case token(String)
  case renta(TaxProfile)
  case memories([Memory])
  case done(model: String)
}

extension AppModel {
  /// The conversation (the last 20 turns) → the answer: the server's `ask` with its AI chosen, else this device's
  /// engine with the full prompt. `mode`: "dashboard" or "widget" for Tableros.
  func ask(_ turns: [ChatTurn], mode: String? = nil) -> AsyncThrowingStream<AskEvent, Error> {
    let messages = Array(turns.suffix(20))
    if ai.primary == .server, let s = server {
      return serverAsk(s, messages, mode: mode)
    }
    let system = AskPrompts.system(who: account?.user.name ?? "", payslips: store.payslips, company: quote,
                                   profiles: store.profiles, memories: server?.memories ?? [], mode: mode)
    let request = AIRequest(system: system, messages: messages.map { AIMessage(role: $0.role, content: Self.withFiles($0)) }, maxTokens: 8192)
    let router = router(preferring: nil)
    return AsyncThrowingStream { c in
      let task = Task {
        do {
          let engine = try await router.engine(for: mode == nil ? .ask : .dashboard, size: estimateTokens(system + request.messages.map(\.content).joined()))
          for try await e in engine.stream(request) {
            switch e {
            case .token(let t): c.yield(.token(t))
            case .reasoning(let t): c.yield(.reasoning(t))
            case .done(let m): c.yield(.done(model: m))
            }
          }
          c.finish()
        } catch { c.finish(throwing: error) }
      }
      c.onTermination = { _ in task.cancel() }
    }
  }

  /// A turn's text with its documents after it (withFiles); images aren't sent this way.
  static func withFiles(_ t: ChatTurn) -> String {
    ([String(t.content.prefix(8000))] + t.files.compactMap { f in f.text.map { "[Adjunto: \(f.name)]\n\($0)" } })
      .filter { !$0.isEmpty }.joined(separator: "\n\n")
  }

  private func serverAsk(_ s: ServerStore, _ turns: [ChatTurn], mode: String?) -> AsyncThrowingStream<AskEvent, Error> {
    let body: JSONValue = ["messages": .array(turns.map(\.json)), "mode": mode.map(JSONValue.string),
                           "ticker": settings.ticker.map(JSONValue.string)]
    let client = s.client
    return AsyncThrowingStream { c in
      let task = Task {
        do {
          for try await e in try await client.stream("POST", "ask", json: body) {
            switch e.type {
            case "reasoning": c.yield(.reasoning(e.data["delta"]?.string ?? ""))
            case "token": c.yield(.token(e.data["delta"]?.string ?? ""))
            case "tool": c.yield(.tool(id: e.data["id"]?.string ?? "", name: e.data["name"]?.string ?? "", args: e.data["args"] ?? [:], result: e.data["result"]))
            case "renta": if let p = try? cleanProfile(e.data) { c.yield(.renta(p)) }
            case "memories": c.yield(.memories(cleanMemories(e.data)))
            case "done": c.yield(.done(model: e.data["model"]?.string ?? ""))
            case "error": throw APIError(status: Int(e.data["statusCode"]?.number ?? 502), message: e.data["message"]?.string ?? "La IA no respondió", data: e.data["data"])
            default: break
            }
          }
          c.finish()
        } catch { c.finish(throwing: error) }
      }
      c.onTermination = { _ in task.cancel() }
    }
  }
}
