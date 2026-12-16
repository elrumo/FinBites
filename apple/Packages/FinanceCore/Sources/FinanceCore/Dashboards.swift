import Foundation

// ← shared/utils/dashboards.ts: AI dashboards, each a list of widgets of markdown the AI wrote.

public struct Widget: Sendable, Hashable, Codable, Identifiable {
  public var id, title, prompt, body: String
  public var wide: Bool?
  public init(id: String = newId(), title: String, prompt: String, body: String, wide: Bool? = nil) {
    self.id = id; self.title = title; self.prompt = prompt; self.body = body; self.wide = wide
  }
  public var json: JSONValue {
    ["id": .string(id), "title": .string(title), "prompt": .string(prompt), "body": .string(body),
     "wide": wide.map(JSONValue.bool)]
  }
}

public struct Dashboard: Sendable, Hashable, Codable, Identifiable {
  public var id, title: String
  public var widgets: [Widget]
  public var updatedAt: String?
  public init(id: String = newId(), title: String, widgets: [Widget], updatedAt: String? = nil) {
    self.id = id; self.title = title; self.widgets = widgets; self.updatedAt = updatedAt
  }
}

/// `Date.now().toString(36) + 6 random base-36 characters`.
public func newId() -> String {
  let chars = Array("0123456789abcdefghijklmnopqrstuvwxyz")
  return String(Int64(Date().timeIntervalSince1970 * 1000), radix: 36)
    + String((0..<6).map { _ in chars.randomElement()! })
}

/// The AI's answer → its widgets, one per `## Title` line outside code fences; anything before the first is dropped.
public func toWidgets(_ text: String, _ prompt: String) -> [Widget] {
  var out: [(title: String, body: String)] = []
  var fence = false
  for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
    if line.firstMatch(of: #/^\s*(```|~~~)/#) != nil { fence.toggle() }
    if !fence, let h = line.wholeMatch(of: #/##\s+(.+?)\s*#*\s*/#) {
      out.append((String(h.1), ""))
    } else if !out.isEmpty {
      out[out.count - 1].body += line + "\n"
    }
  }
  return out.map { Widget(title: $0.title, prompt: prompt, body: jsTrim($0.body)) }.filter { !$0.body.isEmpty }
}

/// A dashboard as the page sent it, safe to store: bounded in widgets and size.
public func cleanDashboard(_ body: JSONValue?) -> (title: String, widgets: [Widget]) {
  // ponytail: 40 widgets of up to 20 kB (~1 MB), under MongoDB's 16 MB per object.
  let widgets = (body?["widgets"]?.array ?? []).filter { $0["body"]?.string != nil }.prefix(40).map { w in
    let id = jsTruthy(w["id"]) ? jsString(w["id"]) : newId()
    return Widget(id: jsSlice(id, 32), title: jsSlice(jsTruthy(w["title"]) ? jsString(w["title"]) : "", 200),
                  prompt: jsSlice(jsTruthy(w["prompt"]) ? jsString(w["prompt"]) : "", 2000),
                  body: jsSlice(w["body"]!.string!, 20_000), wide: jsTruthy(w["wide"]))
  }
  let title = jsTruthy(body?["title"]) ? jsString(body?["title"]) : "Tablero"
  return (jsSlice(title, 100), Array(widgets))
}

/// The yearly summaries the assistant sees (without the renta profiles), for AI components (`data.years`).
public func yearSummaries(_ ps: [Payslip]) -> JSONValue {
  let years = byYear(ps)
  return .array(years.map { y, list in annual(y, list, years[year: y + 1] ?? []).json(without: ["last", "taxIn"]) })
}
