import FinanceCore
import Foundation

/// One server-sent event: `event: <type>` and its JSON `data`.
public struct SSEEvent: Sendable, Equatable {
  public var type: String
  public var data: JSONValue
  public init(type: String, data: JSONValue) { self.type = type; self.data = data }
}

/// `text/event-stream` → events: blocks split on blank lines, `:` heartbeats ignored (useLlmStream.ts's `sseEvents`).
public enum SSEReader {
  public static func events<Lines: AsyncSequence & Sendable>(_ lines: Lines) -> AsyncThrowingStream<SSEEvent, Error> where Lines.Element == String {
    AsyncThrowingStream { continuation in
      let task = Task {
        var type = "message", data: [String] = []
        func flush() {
          if !data.isEmpty {
            let text = data.joined(separator: "\n")
            continuation.yield(SSEEvent(type: type, data: (try? JSONValue.parse(text)) ?? .string(text)))
          }
          type = "message"; data = []
        }
        do {
          for try await line in lines {
            if line.isEmpty { flush(); continue }
            if line.hasPrefix(":") { continue }
            let (field, value) = split(line)
            if field == "event" { if !data.isEmpty { flush() }; type = value } else if field == "data" { data.append(value) }
          }
          flush()
          continuation.finish()
        } catch {
          continuation.finish(throwing: error is CancellationError ? CancellationError() : APIError.offline)
        }
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }

  /// "field: value" (one optional space after the colon).
  static func split(_ line: String) -> (String, String) {
    guard let i = line.firstIndex(of: ":") else { return (line, "") }
    var v = line[line.index(after: i)...]
    if v.hasPrefix(" ") { v = v.dropFirst() }
    return (String(line[..<i]), String(v))
  }
}
