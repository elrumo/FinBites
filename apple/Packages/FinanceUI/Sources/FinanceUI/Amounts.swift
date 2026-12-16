import FinanceCore
import SwiftUI

public extension EnvironmentValues {
  /// "Ocultar cifras": amounts blurred, as on the web.
  @Entry var hideAmounts = false
}

/// Blurs the view while "Ocultar cifras" is on, and marks it private (lock screen widgets, screen sharing).
public struct PrivateAmount: ViewModifier {
  @Environment(\.hideAmounts) private var hidden
  public func body(content: Content) -> some View {
    content.blur(radius: hidden ? 6 : 0).privacySensitive()
  }
}

public extension View {
  func privateAmount() -> some View { modifier(PrivateAmount()) }
}

/// How VoiceOver reads an amount: the number, not the text with its no-break space ("2.853,17 euros").
public func spokenEuros(_ v: Double) -> String { String(localized: "\(esNumber(abs(v) < 0.005 ? 0 : v, min: 0, max: 2)) euros") }

/// An amount as the web writes it (`eur`, `eur0`, `pct`…), with tabular digits, blurred by "Ocultar cifras".
public struct AmountText: View {
  let value: Double
  let format: (Double) -> String
  let spoken: String?
  @Environment(\.hideAmounts) private var hidden
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  /// `format` defaults to `eur`; `spoken` replaces the default VoiceOver label (euros).
  public init(_ value: Double, format: @escaping (Double) -> String = eur, spoken: String? = nil) {
    self.value = value
    self.format = format
    self.spoken = spoken
  }

  public var body: some View {
    Text(format(value))
      .monospacedDigit()
      .lineLimit(1).minimumScaleFactor(0.5)  // a figure never splits across lines
      .contentTransition(reduceMotion ? .identity : .numericText(value: value))
      .animation(reduceMotion ? nil : .default, value: value)
      .privateAmount()
      .accessibilityLabel(hidden ? String(localized: "Importe oculto") : spoken ?? spokenEuros(value))
  }
}

/// A label beside an amount: side by side, or one above the other at accessibility text sizes (DESIGN.md ›
/// Accessibility), so neither breaks into fragments.
public struct FlexStack<Content: View>: View {
  @Environment(\.dynamicTypeSize) private var size
  let alignment: VerticalAlignment
  let spacing: CGFloat?
  let content: Content

  public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
    self.alignment = alignment
    self.spacing = spacing
    self.content = content()
  }

  public var body: some View {
    let layout = size.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
      : AnyLayout(HStackLayout(alignment: alignment, spacing: spacing))
    layout { content }
  }
}
