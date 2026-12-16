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
  static let card = Color(nsColor: .controlBackgroundColor)
  static let canvas = Color(nsColor: .windowBackgroundColor)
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

/// A rounded content card: the web's `surface`.
public struct CardBackground: ViewModifier {
  public func body(content: Content) -> some View {
    content.padding().frame(maxWidth: .infinity, alignment: .leading).background(Color.card, in: .rect(cornerRadius: 16))
  }
}

public extension View {
  func cardStyle() -> some View { modifier(CardBackground()) }
}
