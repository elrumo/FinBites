import FinanceCore
import SwiftUI

/// A key figure: icon, label, value and a hint (StatCard.vue). A hint that opens with a change ("+0,2 p.p. vs año
/// anterior") shows it as a capsule with its direction, in a neutral colour: up isn't always good.
public struct StatCard: View {
  let label: String, value: String, hint: String, icon: String?, tone: ShownCard.Tone?

  public init(label: String, value: String, hint: String = "", icon: String? = nil, tone: ShownCard.Tone? = nil) {
    self.label = label; self.value = value; self.hint = hint; self.icon = icon; self.tone = tone
  }

  struct Trend { let up: Bool, change: String, rest: String }
  static func trend(_ hint: String) -> Trend? {
    guard let m = hint.wholeMatch(of: #/([+\-−])\s?(\d[\d.,]*\s?(?:%|p\.p\.))\s*(.*)/#.dotMatchesNewlines()) else { return nil }
    return Trend(up: m.1 == "+", change: String(m.2), rest: String(m.3))
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        if let icon {
          Image(systemName: LucideSymbols.symbol(icon))
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(width: 28, height: 28)
            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 8))
            .accessibilityHidden(true)
        }
        Text(label).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
      }
      Text(value)
        .font(.title2.bold())
        .monospacedDigit()
        .foregroundStyle(tone?.color ?? .primary)
        .minimumScaleFactor(0.7)
        .privateAmount()
      if let t = Self.trend(hint) {
        HStack(spacing: 6) {
          Label(t.change, systemImage: t.up ? "arrow.up.right" : "arrow.down.right")
            .labelStyle(.titleAndIcon)
            .font(.caption.weight(.medium))
            .monospacedDigit()
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(.quaternary.opacity(0.6), in: .capsule)
            .accessibilityLabel(t.up ? "Sube \(t.change)" : "Baja \(t.change)")
          Text(t.rest).font(.caption).foregroundStyle(.secondary)
        }
        .privateAmount()
      } else if !hint.isEmpty {
        Text(hint).font(.caption).foregroundStyle(.secondary)
          .modifier(OptionalPrivate(on: hint.contains(where: \.isNumber)))
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .cardStyle()
    .accessibilityElement(children: .combine)
  }
}

private struct OptionalPrivate: ViewModifier {
  let on: Bool
  func body(content: Content) -> some View {
    if on { content.privateAmount() } else { content }
  }
}
