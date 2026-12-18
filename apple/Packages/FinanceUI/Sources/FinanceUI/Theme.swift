import FinanceCore
import SwiftUI

// The web's chart palette (DESIGN.md, "Colours"): the same value in light and dark.
public extension Color {
  static let chart1 = Color(hex: 0x10B981)  // Líquido
  static let chart2 = Color(hex: 0x0EA5E9)  // IRPF
  static let chart3 = Color(hex: 0xF59E0B)  // Seguridad Social
  static let chart4 = Color(hex: 0x8B5CF6)  // Acciones ESPP
  static let chart5 = Color(hex: 0x94A3B8)  // Anticipos
  static let chart6 = Color(hex: 0xFB7185)  // En especie
  static let chart7 = Color(hex: 0x5EEAD4)  // Otros y flex
  static let chart8 = Color(hex: 0xBE123C)  // Acciones RSU
  static let chart9 = Color(hex: 0x0369A1)  // Incentivos
  static let chart10 = Color(hex: 0x4338CA) // Bruto

  /// A content card on the grouped background.
  #if os(iOS)
  static let card = Color(uiColor: .secondarySystemGroupedBackground)
  static let canvas = Color(uiColor: .systemGroupedBackground)
  #else
  // macOS 26 paints windows and controls the same (white, or #1E1E1E in dark), so a card on the window vanished. The
  // canvas is the page's grey and the card sits on it, a step lighter in dark as elevated surfaces are.
  static let card = Color(nsColor: NSColor(name: nil) { $0.isDark ? .underPageBackgroundColor : .controlBackgroundColor })
  static let canvas = Color(nsColor: NSColor(name: nil) { $0.isDark ? .windowBackgroundColor : .underPageBackgroundColor })
  #endif

  init(hex: UInt32) {
    self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
  }
}

// FinanceCore's labels are Spanish; their translations are in the app's catalog under the Spanish word (docs/I18N.md).
public extension Cat {
  /// `label` in the person's language: "Seguridad Social" → "Social Security".
  var localizedLabel: String { String(localized: String.LocalizationValue(label)) }
  var color: Color {
    switch self {
    case .net: .chart1
    case .tax: .chart2
    case .ss: .chart3
    case .espp: .chart4
    case .cps: .chart5
    case .kind: .chart6
    case .benefit: .chart7
    }
  }
}

public extension Metric {
  var localizedLabel: String { String(localized: String.LocalizationValue(label)) }
  var color: Color {
    switch self {
    case .gross: .chart10
    case .net: .chart1
    case .tax: .chart2
    case .ss: .chart3
    case .espp: .chart4
    case .rsu: .chart8
    case .bonus: .chart9
    }
  }
}

public extension ShownCard.Tone {
  var color: Color { self == .success ? .green : .red }
}

#if os(macOS)
private extension NSAppearance {
  var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}
#endif

public extension EnvironmentValues {
  /// Inside a card: a card in it is a panel of it (the Mac's), and the page's canvas isn't painted again.
  @Entry var insideCard = false
}

/// A rounded content card: the web's `surface`. On the Mac, a block on the page's canvas with a hairline and a soft
/// shadow; one inside another card is a tinted panel of it instead.
public struct CardBackground: ViewModifier {
  @Environment(\.insideCard) private var inside

  public func body(content: Content) -> some View {
    #if os(macOS)
    if inside {
      content.padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 10))
    } else {
      content.padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background {
          RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.card)
            .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator, lineWidth: 0.5) }
        }
        .environment(\.insideCard, true)
    }
    #else
    content.padding().frame(maxWidth: .infinity, alignment: .leading).background(Color.card, in: .rect(cornerRadius: 16))
    #endif
  }
}

/// A page's background: the canvas, or nothing inside a card (a movement's page in Movimientos' detail card).
public struct CanvasBackground: ViewModifier {
  @Environment(\.insideCard) private var inside
  public func body(content: Content) -> some View {
    content.background(inside ? Color.clear : Color.canvas)
  }
}

/// A card that holds a list or a whole page edge to edge: the card's look without its padding, its content clipped
/// to it.
public struct CardPanel: ViewModifier {
  public func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    content
      .environment(\.insideCard, true)
      .background(Color.card)
      .clipShape(shape)
      .overlay { shape.strokeBorder(.separator, lineWidth: 0.5) }
      .background { shape.fill(Color.card).shadow(color: .black.opacity(0.06), radius: 2, y: 1) }
  }
}

public extension View {
  func cardStyle() -> some View { modifier(CardBackground()) }
  func cardPanel() -> some View { modifier(CardPanel()) }
  func canvasBackground() -> some View { modifier(CanvasBackground()) }
}
