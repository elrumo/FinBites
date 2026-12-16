import Foundation

// The Asistente's conversations (server/utils/chats.ts).

/// An attachment: an image as a data: URL, or a document's text.
public struct ChatFile: Sendable, Hashable, Codable {
  public var name: String
  public var type: String
  public var url: String?
  public var text: String?
  public init(name: String, type: String, url: String? = nil, text: String? = nil) {
    self.name = name; self.type = type; self.url = url; self.text = text
  }
  public var json: JSONValue { ["name": .string(name), "type": .string(type), "url": url.map(JSONValue.string), "text": text.map(JSONValue.string)] }
}

/// One turn. `id` is local (the server stores turns inside the conversation); `steps` is the answer's context,
/// reasoning and tool calls, as the web keeps them.
public struct ChatTurn: Sendable, Equatable, Identifiable {
  public var id: String
  public var role: String
  public var content: String
  public var files: [ChatFile]
  public var steps: JSONValue?
  public init(id: String = newId(), role: String, content: String, files: [ChatFile] = [], steps: JSONValue? = nil) {
    self.id = id; self.role = role; self.content = content; self.files = files; self.steps = steps
  }
  public var json: JSONValue {
    ["role": .string(role), "content": .string(content), "files": files.isEmpty ? nil : .array(files.map(\.json)), "steps": steps]
  }
}

public struct ChatSummary: Sendable, Hashable, Identifiable {
  public var id: String
  public var title: String
  public var updatedAt: Date
  public init(id: String, title: String, updatedAt: Date) { self.id = id; self.title = title; self.updatedAt = updatedAt }
}

/// `id` empty = not stored yet.
public struct Chat: Sendable, Equatable, Identifiable {
  public var id: String
  public var title: String
  public var messages: [ChatTurn]
  public var updatedAt: Date?
  public init(id: String = "", title: String = "", messages: [ChatTurn] = [], updatedAt: Date? = nil) {
    self.id = id; self.title = title; self.messages = messages; self.updatedAt = updatedAt
  }
}

/// cleanChat: user and assistant turns only, bounded; the title from the first turn.
public func cleanChat(_ c: Chat) throws(FinanceError) -> Chat {
  let messages = c.messages.filter { $0.role == "user" || $0.role == "assistant" }.suffix(200).map { m in
    var m = m
    m.content = String(m.content.prefix(20_000))
    m.files = Array(m.files.prefix(10)).compactMap { f in
      var f = f
      f.name = String((f.name.isEmpty ? "archivo" : f.name).prefix(200))
      f.type = String(f.type.prefix(100))
      if let u = f.url, u.wholeMatch(of: #/data:image\/(png|jpeg|webp|gif);base64,.*/#.dotMatchesNewlines()) != nil, u.utf8.count <= 5_000_000 { f.text = nil; return f }
      if let t = f.text { f.url = nil; f.text = String(t.prefix(50_000)); return f }
      return nil
    }
    if m.role != "assistant" { m.steps = nil }
    return m
  }
  guard let first = messages.first else { throw FinanceError("La conversación está vacía") }
  let title = c.title.isEmpty ? (first.content.isEmpty ? first.files.first?.name ?? "Conversación" : first.content) : c.title
  return Chat(id: c.id, title: String(title.prefix(100)), messages: Array(messages), updatedAt: c.updatedAt)
}
