#if canImport(PDFKit)
import FinanceCore
import Foundation
import PDFKit
#if canImport(AppKit)
import AppKit
private typealias Font = NSFont
#else
import UIKit
private typealias Font = UIFont
#endif

/// Each page's text as laid out on it (server/utils/payslips.ts layoutPages, like pdftotext -layout), headed
/// `--- Página n ---`: a line per row, columns kept apart by spaces (1 character = 4 points), so the model sees which
/// column an amount sits in. PDFKit's glyph boxes aren't pdf.js's text items, so the words are rebuilt from the glyphs
/// first; then rows and columns follow the server's rules.
public func layoutPages(_ doc: PDFDocument) -> [String] {
  (0..<doc.pageCount).compactMap { n in doc.page(at: n).map { layout($0, n + 1) } }
}

/// A word (or a vertical run of letters): where it starts and ends, its row, its font size; last = its last glyph.
private struct Piece { var x, end, y, size, lastX, lastY: Double; var s: String; var vertical = false }

private func layout(_ page: PDFPage, _ n: Int) -> String {
  let text = page.string ?? "", ns = text as NSString
  let attributed = page.attributedString
  let t = page.transform(for: .cropBox)
  let box = page.bounds(for: .cropBox).applying(t)
  var pieces: [Piece] = [], cur: Piece?
  func flush() { if let c = cur { pieces.append(c) }; cur = nil }
  var i = 0
  while i < ns.length {
    let r = ns.rangeOfComposedCharacterSequence(at: i)
    defer { i = r.location + r.length }
    let s = ns.substring(with: r)
    if s.allSatisfy(\.isWhitespace) { flush(); continue }
    // characterBounds(at:) counts the text without its line breaks; a selection uses page.string's own indices.
    // ponytail: one selection per glyph, ~1 ms a page; batch by word if 100-page PDFs get slow.
    guard let g = page.selection(for: r)?.bounds(for: page).applying(t), !g.isEmpty else { continue }
    let size = Double((attributed?.attribute(.font, at: i, effectiveRange: nil) as? Font)?.pointSize ?? 0)
    let fs = size > 0 ? size : max(8, g.height)
    let x = g.minX - box.minX, y = box.maxY - g.minY
    if var c = cur {
      let dx = x - c.end, dy = abs(y - c.lastY)
      // Letters stacked one above the other: vertical text (a margin note).
      if c.s.count == 1 || c.vertical, abs(x - c.lastX) < fs * 0.3, dy > fs * 0.3, dy < fs * 1.6 {
        c.s += s; c.vertical = true; c.lastX = x; c.lastY = y; cur = c; continue
      }
      // The next letter of the word: same baseline, right after the last one (or over it: text drawn on text stays in
      // the order it was written, like pdf.js's items).
      if !c.vertical, dy < fs * 0.4, dx < fs * 0.15 {
        c.s += s; c.end = max(c.end, g.maxX - box.minX); c.lastX = x; c.lastY = y; cur = c; continue
      }
      flush()
    }
    cur = Piece(x: x, end: g.maxX - box.minX, y: y, size: fs, lastX: x, lastY: y, s: s)
  }
  flush()

  var rows: [(y: Double, cells: [Piece])] = []
  var side: [String] = []
  for p in pieces {
    if p.vertical { side.append(p.s); continue }
    if let k = rows.firstIndex(where: { abs($0.y - p.y) < p.size * 0.4 }) { rows[k].cells.append(p) } else { rows.append((p.y, [p])) }
  }
  let lines = stableSorted(rows) { $0.y < $1.y }.map { row -> String in
    var line = "", end = -Double.infinity
    for c in stableSorted(row.cells, by: { $0.x < $1.x }) {
      let gap = c.x - end
      if gap < c.size {
        if gap > c.size * 0.15 && !line.hasSuffix(" ") { line += " " }
      } else {
        let to = max(Int(jsRound(c.x / 4)), line.utf16.count + 1)
        line += String(repeating: " ", count: to - line.utf16.count)
      }
      line += c.s
      end = c.end
    }
    while line.last?.isWhitespace == true { line.removeLast() }
    return line
  }
  return "--- Página \(n) ---\n" + lines.joined(separator: "\n") + (side.isEmpty ? "" : "\n" + side.joined(separator: " "))
}
#endif
