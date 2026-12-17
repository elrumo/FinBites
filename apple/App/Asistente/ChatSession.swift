import FinanceAI
import FinanceCore
import FinanceServer
import Foundation
import Observation

/// The open conversation: its turns, the answer streaming in, and its steps (context, reasoning, tool calls).
@MainActor @Observable
final class ChatSession {
  var chat = Chat()
  var streaming = false
  var error: String?
  var model = ""
  /// This conversation's AI, picked under the question box (nil: the one chosen in Ajustes), and the server's model.
  var engine: EngineID?
  var serverModel: String?
  @ObservationIgnored private var task: Task<Void, Never>?
  @ObservationIgnored weak var app: AppModel?

  init(app: AppModel) { self.app = app }

  var messages: [ChatTurn] { chat.messages }

  func open(_ id: String) async {
    stop()
    guard let app else { return }
    do { chat = try await app.store.chat(id); error = nil } catch { app.toast = Toast(text: (error as? APIError)?.message ?? error.localizedDescription, isError: true) }
  }

  func new() { stop(); chat = Chat(); error = nil; engine = nil; serverModel = nil }

  func send(_ text: String, files: [ChatFile] = []) {
    guard !streaming, !(text.isEmpty && files.isEmpty) else { return }
    chat.messages.append(ChatTurn(role: "user", content: text, files: files))
    answer()
  }

  /// Volver a generar: drop the last answer and ask again.
  func regenerate() {
    guard !streaming else { return }
    if chat.messages.last?.role == "assistant" { chat.messages.removeLast() }
    answer()
  }

  func stop() {
    task?.cancel()
    task = nil
  }

  private func answer() {
    guard let app else { return }
    error = nil
    streaming = true
    let ps = stableSorted(app.store.payslips, by: byPeriod)
    var context: JSONValue = ["type": "context", "payslips": .array(ps.map { ["id": .string($0.id), "label": .string(periodLabel($0)), "file": $0.fileName.map(JSONValue.string)] })]
    if let q = app.quote, case .object(var o) = context {
      o["company"] = ["symbol": .string(q.symbol), "name": .string(q.name), "price": .number(q.price), "currency": .string(q.currency), "eur": .number(q.eur), "time": .string(q.time)]
      context = .object(o)
    }
    chat.messages.append(ChatTurn(role: "assistant", content: "", steps: [context]))
    let i = chat.messages.count - 1
    let turns = Array(chat.messages.dropLast())
    task = Task {
      do {
        for try await e in app.ask(turns, engine: engine, model: serverModel) {
          switch e {
          case .token(let t): chat.messages[i].content += t
          case .reasoning(let t): appendReasoning(i, t)
          case .tool(let id, let name, let args, let result): upsertTool(i, id: id, name: name, args: args, result: result)
          case .renta: if let s = app.server { await s.refresh() }
          case .memories: if let s = app.server { await s.refresh() }
          case .done(let m): model = m
          }
        }
      } catch is CancellationError {
      } catch {
        if !Task.isCancelled { self.error = (error as? LocalizedError)?.errorDescription ?? (error as? APIError)?.message ?? "\(error)" }
      }
      finishSteps(i)
      streaming = false
      await save()
    }
  }

  private func steps(_ i: Int) -> [JSONValue] { chat.messages[i].steps?.array ?? [] }

  private func appendReasoning(_ i: Int, _ t: String) {
    var s = steps(i)
    if let last = s.last, last["type"]?.string == "reasoning", case .object(var o) = last {
      o["text"] = .string((last["text"]?.string ?? "") + t)
      s[s.count - 1] = .object(o)
    } else {
      s.append(["type": "reasoning", "text": .string(t)])
    }
    chat.messages[i].steps = .array(s)
  }

  private func upsertTool(_ i: Int, id: String, name: String, args: JSONValue, result: JSONValue?) {
    var s = steps(i)
    let step: JSONValue = ["type": "tool", "id": .string(id), "name": .string(name), "args": args, "result": result]
    if let k = s.firstIndex(where: { $0["type"]?.string == "tool" && $0["id"]?.string == id }) { s[k] = step } else { s.append(step) }
    chat.messages[i].steps = .array(s)
  }

  /// Unfinished tool calls (stopped, failed) become "Interrumpida", in the person's language as on the web.
  private func finishSteps(_ i: Int) {
    let s = steps(i).map { st -> JSONValue in
      guard st["type"]?.string == "tool", st["result"] == nil || st["result"]?.isNull == true, case .object(var o) = st else { return st }
      o["result"] = ["error": .string(String(localized: "Interrumpida"))]
      return .object(o)
    }
    chat.messages[i].steps = .array(s)
  }

  private func save() async {
    guard let app else { return }
    // An empty answer (stopped before the first word) isn't worth a turn.
    if chat.messages.last?.role == "assistant", chat.messages.last?.content.isEmpty == true { chat.messages.removeLast() }
    guard !chat.messages.isEmpty else { return }
    do { chat = try await app.store.save(chat: chat) } catch { self.error = (error as? APIError)?.message ?? error.localizedDescription }
  }
}
