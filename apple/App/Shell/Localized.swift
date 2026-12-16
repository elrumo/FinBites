import FinanceCore
import Foundation

// Month names and the period labels FinanceCore builds in Spanish, in the person's language (docs/I18N.md). The
// Spanish word is the key; these keys are in Localizable.xcstrings by hand, since Xcode can't see them.

/// "Enero" → "Gener".
func monthName(_ m: Int) -> String { String(localized: String.LocalizationValue(MONTHS[m - 1])) }

/// "Ene" → "Gen": the three-letter month on badges and chart axes.
func shortMonthName(_ m: Int) -> String {
  String(localized: String.LocalizationValue(["Ene", "Feb", "Mar", "Abr", "May", "Jun", "Jul", "Ago", "Sep", "Oct", "Nov", "Dic"][m - 1]))
}

/// "Enero 2025" → "Gener de 2025": FinanceCore's `periodLabel`, translated.
func periodName(year: Int, month m: Int) -> String {
  String(localized: "\(monthName(m)) \(String(year))", comment: "A payslip's month and year: Enero 2025")
}
func periodName(_ p: some Slip) -> String { periodName(year: p.year, month: p.month) }
