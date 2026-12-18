import FinanceAI
import FinanceCore
import FinanceData
import FinanceServer
import Foundation

extension AppModel {
  /// The conversation (the last 20 turns) → the answer: the server's `ask` with its AI chosen, else this device's
  /// engine through `FinanceAI.ask`, which runs the web's tools for your own AI and the compact set on device and PCC,
  /// movimientos (the movements this device has) with both.
  /// `mode`: "dashboard" or "widget" for Tableros. `engine`, `model`: the conversation's own choice of AI (and of the
  /// server's model), else the one in Ajustes.
  func ask(_ turns: [ChatTurn], mode: String? = nil, engine: EngineID? = nil, model: String? = nil) -> AsyncThrowingStream<AskEvent, Error> {
    let messages = Array(turns.suffix(20))
    if (engine ?? ai.primary) == .server, let s = server {
      return serverAsk(s, messages, mode: mode, model: model)
    }
    let movements = countedTransactions
    let payees = Set(movements.map(payeeKey)).compactMap { k in profile(k).map { (k, $0.name) } }
    let input = AskInput(who: account?.user.name ?? "", messages: messages.map { AIMessage(role: $0.role, content: Self.withFiles($0)) },
                         payslips: store.payslips, profiles: store.profiles, memories: store.memories, company: quote, mode: mode,
                         docs: docsForDeviceAI, movements: movements,
                         accountNames: Dictionary(store.accounts.map { ($0.id, $0.shownName) }) { a, _ in a },
                         payeeNames: Dictionary(payees) { a, _ in a })
    let size = estimateTokens(AskPrompts.system(who: input.who, payslips: input.payslips, company: input.company, profiles: input.profiles,
                                                memories: input.memories, mode: mode).joined() + input.messages.map(\.content).joined())
    let router = router(preferring: engine)
    let tools = askTools
    return AsyncThrowingStream { c in
      let task = Task {
        do {
          let task: AITask = mode == nil ? .ask : .dashboard
          let engine = try await router.engine(for: task, size: size)
          var said = false
          do {
            for try await e in FinanceAI.ask(input, on: engine, tools: tools) { said = true; c.yield(e) }
          } catch {
            // PCC couldn't answer (no network, its quota): the device's model, if nothing was said yet.
            guard !said, let next = await router.fallback(after: engine, for: task, error) else { throw error }
            for try await e in FinanceAI.ask(input, on: next, tools: tools) { c.yield(e) }
          }
          c.finish()
        } catch { c.finish(throwing: error) }
      }
      c.onTermination = { _ in task.cancel() }
    }
  }

  /// What the assistant's tools reach on this device: Yahoo, and the store for renta profiles and memories.
  var askTools: AskTools {
    AskTools(
      quote: { symbol, interval, from, to in
        try await MarketClient.shared.quote(symbol, interval: .init(rawValue: interval) ?? .month, from: from, to: to)
      },
      search: { text in
        .array(try await MarketClient.shared.searchSymbols(text).map {
          ["symbol": .string($0.symbol), "name": .string($0.name), "exchange": .string($0.exchange), "type": .string($0.type)]
        })
      },
      saveProfile: { [weak self] p in try await self?.saveAsked(profile: p) },
      changeMemory: { [weak self] c in try await self?.changeAsked(memory: c) ?? [] }
    )
  }

  func saveAsked(profile p: TaxProfile) async throws { try await store.save(profile: p) }

  func changeAsked(memory c: MemoryChange) async throws -> [Memory] { try await store.change(memory: c) }

  /// A turn's text with its documents after it (withFiles); images aren't sent this way.
  static func withFiles(_ t: ChatTurn) -> String {
    ([String(t.content.prefix(8000))] + t.files.compactMap { f in f.text.map { "[Adjunto: \(f.name)]\n\($0)" } })
      .filter { !$0.isEmpty }.joined(separator: "\n\n")
  }

  private func serverAsk(_ s: ServerStore, _ turns: [ChatTurn], mode: String?, model: String?) -> AsyncThrowingStream<AskEvent, Error> {
    let body: JSONValue = ["messages": .array(turns.map(\.json)), "mode": mode.map(JSONValue.string), "model": model.map(JSONValue.string),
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
            case "error": throw APIError(status: Int(e.data["statusCode"]?.number ?? 502), message: e.data["message"]?.string.map(ServerMessages.localized) ?? String(localized: "La IA no respondió"), data: e.data["data"])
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
