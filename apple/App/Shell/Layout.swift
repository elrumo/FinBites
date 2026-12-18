import FinanceUI
import SwiftUI

// The pieces the wide screens are built from (DESIGN.md, "Mac and iPad"): a page column the person can widen or narrow,
// rows of cards, and summary tiles. On iPhone and iPad the column is a plain maximum width.

/// A screen's content column, centred. On the Mac its two edges drag (the width is kept per screen) and a double click
/// on one goes back to `ideal`.
struct PageColumn: ViewModifier {
  let ideal: CGFloat
  #if os(macOS)
  @AppStorage private var width: Double

  init(id: String, ideal: CGFloat) {
    self.ideal = ideal
    _width = AppStorage(wrappedValue: Double(ideal), "pageWidth.\(id)")
  }

  func body(content: Content) -> some View {
    content
      .frame(maxWidth: width)
      .overlay(alignment: .leading) { handle(-2) }
      .overlay(alignment: .trailing) { handle(2) }
      .frame(maxWidth: .infinity)
  }

  /// A centred column grows on both sides: a pixel dragged is two of width.
  func handle(_ factor: Double) -> some View {
    ResizeHandle(value: $width, range: 560...2600, reset: Double(ideal), factor: factor)
  }
  #else
  init(id: String, ideal: CGFloat) { self.ideal = ideal }

  func body(content: Content) -> some View {
    content.frame(maxWidth: ideal).frame(maxWidth: .infinity)
  }
  #endif
}

extension View {
  /// `id` names the screen, for the width it's left at.
  func pageColumn(_ id: String, ideal: CGFloat = 1180) -> some View { modifier(PageColumn(id: id, ideal: ideal)) }
}

/// A vertical edge to drag: the pointer turns into the column resizer over it, a line shows while it's held or hovered,
/// and a double click puts `value` back to `reset`.
struct ResizeHandle: View {
  @Binding var value: Double
  let range: ClosedRange<Double>
  let reset: Double
  /// How much `value` changes per point dragged to the right (negative on a leading edge).
  var factor: Double = 1
  @State private var start: Double?
  @State private var hover = false

  var body: some View {
    Color.clear
      .frame(width: 10)
      .contentShape(.rect)
      .overlay {
        Capsule().fill(Color.accentColor.opacity(start != nil ? 0.8 : hover ? 0.45 : 0)).frame(width: 3)
          .animation(.easeOut(duration: 0.12), value: hover)
      }
      #if os(macOS)
      .pointerStyle(.columnResize)
      #endif
      .onHover { hover = $0 }
      .gesture(
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
          .onChanged { g in
            let from = start ?? value
            start = from
            value = min(max(from + g.translation.width * factor, range.lowerBound), range.upperBound)
          }
          .onEnded { _ in start = nil }
      )
      .onTapGesture(count: 2) { withAnimation(.snappy) { value = reset } }
      .help("Arrastra para cambiar el ancho; doble clic para volver al de siempre")
      .accessibilityElement()
      .accessibilityLabel("Ancho de la columna")
      .accessibilityValue(Text(verbatim: "\(Int(value))"))
      .accessibilityAdjustableAction { dir in
        value = min(max(value + (dir == .increment ? 40 : -40), range.lowerBound), range.upperBound)
      }
  }
}

/// How many parts of a `CardRow`'s width a card takes.
struct CardSpan: LayoutValueKey { static let defaultValue: CGFloat = 1 }

extension View {
  func span(_ parts: CGFloat) -> some View { layoutValue(key: CardSpan.self, value: parts) }
}

/// Cards side by side, each as wide as its `span`, all as tall as the tallest (`equalHeights`) or each its own height
/// (columns of cards). A card that isn't there (an `if`) leaves its room to the others.
struct CardRow: Layout {
  var spacing: CGFloat = 16
  var equalHeights = true

  func widths(_ total: CGFloat, _ subviews: Subviews) -> [CGFloat] {
    let spans = subviews.map { $0[CardSpan.self] }
    let unit = max(0, total - spacing * CGFloat(max(0, spans.count - 1))) / max(1, spans.reduce(0, +))
    return spans.map { $0 * unit }
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard !subviews.isEmpty else { return .zero }
    let width = proposal.width ?? 900
    let heights = zip(subviews, widths(width, subviews)).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }
    return CGSize(width: width, height: heights.max() ?? 0)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var x = bounds.minX
    for (view, width) in zip(subviews, widths(bounds.width, subviews)) {
      view.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: equalHeights ? bounds.height : nil))
      x += width + spacing
    }
  }
}

/// A summary card: what it is, one large figure and a line or two under it. The whole card opens its section.
struct Tile<Value: View, Detail: View>: View {
  let title: LocalizedStringKey
  let icon: String
  var tint: Color = .accentColor
  var action: (() -> Void)?
  @ViewBuilder let value: Value
  @ViewBuilder let detail: Detail
  @State private var hover = false

  var body: some View {
    let card = VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Image(systemName: icon).font(.footnote.weight(.semibold)).foregroundStyle(tint)
          .frame(width: 24, height: 24).background(tint.opacity(0.12), in: .rect(cornerRadius: 7))
          .accessibilityHidden(true)
        Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
        Spacer(minLength: 0)
        if action != nil {
          Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            .opacity(hover ? 1 : 0.5).accessibilityHidden(true)
        }
      }
      value.font(.title.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
      detail.font(.footnote).foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .cardStyle()
    .overlay {
      RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.accentColor.opacity(hover ? 0.5 : 0), lineWidth: 1)
    }
    if let action {
      Button(action: action) { card.contentShape(.rect) }
        .buttonStyle(.plain)
        .focusEffectDisabled()  // a square ring around a rounded card; the hover outline marks it instead
        .onHover { hover = $0 }
        .accessibilityElement(children: .combine)
    } else {
      card.accessibilityElement(children: .combine)
    }
  }
}

extension Tile where Detail == EmptyView {
  init(title: LocalizedStringKey, icon: String, tint: Color = .accentColor, action: (() -> Void)? = nil, @ViewBuilder value: () -> Value) {
    self.init(title: title, icon: icon, tint: tint, action: action, value: value, detail: { EmptyView() })
  }
}

#if os(macOS)
/// A page's own search field on the Mac (Movimientos, Nóminas, Buscar): the window keeps the same toolbar on every
/// section (MacRootView), so a section's search doesn't go there. AppKit's, with its clear button and Esc.
struct SearchField: NSViewRepresentable {
  @Binding var text: String
  let prompt: String

  func makeNSView(context: Context) -> NSSearchField {
    let field = NSSearchField()
    field.placeholderString = prompt
    field.sendsSearchStringImmediately = true
    field.target = context.coordinator
    field.action = #selector(Coordinator.changed(_:))
    return field
  }

  func updateNSView(_ field: NSSearchField, context: Context) {
    context.coordinator.text = $text
    if field.stringValue != text { field.stringValue = text }
  }

  func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

  @MainActor final class Coordinator: NSObject {
    var text: Binding<String>
    init(text: Binding<String>) { self.text = text }
    @objc func changed(_ sender: NSSearchField) { text.wrappedValue = sender.stringValue }
  }
}
#endif
