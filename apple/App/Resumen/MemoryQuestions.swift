import FinanceCore
import FinanceData
import FinanceUI
import SwiftUI

/// What the payslips need the user to tell (MemoryQuestions.vue; FinanceCore QUESTIONS), e.g. the ESPP plan's discount
/// once a payslip buys shares. On Resumen it asks about what's stored; in the upload sheet, about what was just read.
/// The answer is a memory, so every payslip uses it at once. «Ahora no» waits until the app opens again.
struct MemoryQuestions: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    ForEach(pendingQuestions(model.store.payslips, model.store.memories).filter { !model.questionsLater.contains($0.key) }) {
      QuestionCard(q: $0)
    }
  }
}

private struct QuestionCard: View {
  let q: MemoryQuestion
  @Environment(AppModel.self) private var model
  @State private var text = ""
  @State private var saving = false

  /// What's typed, as a number from 0 to 90 (a comma or a point for decimals).
  var value: Double? {
    Double(text.trimmed.replacingOccurrences(of: ",", with: ".")).flatMap { $0 >= 0 && $0 <= 90 ? $0 : nil }
  }

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Image(systemName: "questionmark.bubble").font(.title3).foregroundStyle(.tint).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 10) {
        // FinanceCore writes the question in Spanish: the catalog has it (docs/I18N.md).
        Text(LocalizedStringKey(q.title)).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
        Text(LocalizedStringKey(q.text)).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 8) { field; buttons }
          VStack(alignment: .leading, spacing: 8) { field; HStack(spacing: 8) { buttons } }
        }
        if let v = value, v != 0 {
          Text(effect(v)).font(.caption).foregroundStyle(.secondary).privateAmount()
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding()
    .background(Color.accentColor.opacity(0.08), in: .rect(cornerRadius: 16))
    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.accentColor.opacity(0.15)))
  }

  var field: some View {
    HStack(spacing: 8) {
      TextField("15", text: $text)
        .textFieldStyle(.roundedBorder)
        .frame(width: 80)
        .onSubmit { if let v = value { answer(v) } }
        #if os(iOS)
        .keyboardType(.decimalPad)
        #endif
        .accessibilityLabel(LocalizedStringKey(q.key.label))
        .privateAmount()
      Text(verbatim: "%").foregroundStyle(.secondary)
      Button("Guardar") { if let v = value { answer(v) } }
        .buttonStyle(.borderedProminent).disabled(value == nil || saving)
    }
  }

  @ViewBuilder var buttons: some View {
    Button(LocalizedStringKey(q.none)) { answer(0) }.buttonStyle(.bordered).disabled(saving)
    Button("Ahora no") { model.questionsLater.insert(q.key) }.buttonStyle(.borderless)
  }

  /// `q.effect(v)` in the person's language.
  func effect(_ v: Double) -> String {
    switch q.key {
    case .esppDiscount: String(localized: "100 € de la nómina compran \(eur(100 / (1 - v / 100))) en acciones.")
    }
  }

  func answer(_ v: Double) {
    saving = true
    Task {
      await model.run(String(localized: "Guardado en Memoria")) {
        _ = try await model.store.change(memory: MemoryChange(text: q.said(v), key: q.key.rawValue, value: v))
      }
      saving = false
    }
  }
}
