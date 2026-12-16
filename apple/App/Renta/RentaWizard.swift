import FinanceCore
import FinanceUI
import SwiftUI

/// Renta › Afina la estimación con la IA (RentaWizard.vue): one question at a time about what the payslips don't say,
/// turned into items the estimate adds up. Each answer is stored, so it carries on where it was.
struct RentaWizard: View {
  let year: Int
  @Environment(AppModel.self) private var model
  @State private var answer = ""
  @State private var busy = false
  @State private var error: String?
  @State private var confirmRestart = false
  @FocusState private var focused: Bool

  var p: TaxProfile? { model.store.profiles.first { $0.year == year } }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .top, spacing: 12) {
        Image(systemName: "sparkles").foregroundStyle(.tint).frame(width: 36, height: 36).background(.tint.opacity(0.12), in: .rect(cornerRadius: 9))
        VStack(alignment: .leading, spacing: 2) {
          Text("Afina la estimación con la IA").font(.headline)
          Text("Te pregunto lo que tus nóminas no dicen (familia, vivienda, inversiones, donativos…) con la normativa de \(String(year)) y lo sumo al cálculo.")
            .font(.footnote).foregroundStyle(.secondary)
        }
        Spacer(minLength: 0)
        if p != nil {
          Menu {
            Button("Empezar de nuevo", systemImage: "trash", role: .destructive) { confirmRestart = true }
          } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.button).buttonStyle(.borderless).disabled(busy)
            .accessibilityLabel("Más")
        }
      }

      if let error {
        Label(error, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.red)
      }

      if busy {
        HStack { ProgressView(); Text("Pensando…").foregroundStyle(.secondary) }
      } else if let q = p?.next {
        VStack(alignment: .leading, spacing: 10) {
          Text(q.text).font(.headline)
          if !q.why.isEmpty { Text(q.why).font(.footnote).foregroundStyle(.secondary) }
          if !q.options.isEmpty {
            FlowLayout(spacing: 8) {
              ForEach(q.options, id: \.self) { o in
                Button(o) { go(o) }.buttonStyle(.bordered).buttonBorderShape(.capsule)
              }
            }
          }
          answerField(q.input == .number ? "Importe en euros" : q.options.isEmpty ? "Tu respuesta…" : "U otra respuesta…", number: q.input == .number, send: "Responder")
          Button("No lo sé") { go("No lo sé") }.buttonStyle(.borderless)
        }
        .padding()
        .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 12))
      } else if p == nil {
        Button("Empezar", systemImage: "sparkles") { go(nil) }.buttonStyle(.borderedProminent)
      } else {
        Text("He terminado las preguntas. ¿Algo más que deba saber?").font(.subheadline).foregroundStyle(.secondary)
        answerField("P. ej. «vendí 20 acciones con 600 € de ganancia»", number: false, send: "Añadir")
      }

      if let p {
        if !p.summary.isEmpty { Text(p.summary).font(.subheadline) }
        if !p.items.isEmpty {
          VStack(spacing: 0) {
            ForEach(Array(p.items.enumerated()), id: \.offset) { i, x in
              HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                  HStack(spacing: 6) {
                    Text(x.label).font(.subheadline.weight(.medium))
                    Text(LocalizedStringKey(x.kind.label)).font(.caption2).padding(.horizontal, 6).padding(.vertical, 2).background(.quaternary, in: .capsule)
                  }
                  if !x.note.isEmpty { Text(x.note).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                AmountText(x.amount).font(.subheadline.monospacedDigit())
                Button { remove(i) } label: { Image(systemName: "xmark") }
                  .buttonStyle(.borderless).foregroundStyle(.secondary)
                  .accessibilityLabel("Quitar \(x.label)")
              }
              .padding(.vertical, 8)
              if i < p.items.count - 1 { Divider() }
            }
          }
        }
        if !p.facts.isEmpty {
          DisclosureGroup("Lo que me has contado (\(p.facts.count))") {
            VStack(alignment: .leading, spacing: 4) {
              ForEach(p.facts, id: \.self) { Text("• " + $0).font(.caption).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .privateAmount()
          }
          .font(.subheadline)
        }
      }
    }
    .cardStyle()
    .onChange(of: year) { answer = ""; error = nil }
    .confirmationDialog("¿Borrar tus respuestas y partidas de la renta \(String(year))?", isPresented: $confirmRestart, titleVisibility: .visible) {
      Button("Empezar de nuevo", role: .destructive) { save(emptyProfile(year)) }
    }
  }

  func answerField(_ prompt: LocalizedStringKey, number: Bool, send: LocalizedStringKey) -> some View {
    HStack {
      TextField(prompt, text: $answer)
        .textFieldStyle(.roundedBorder)
        .focused($focused)
        .onSubmit { go(answer) }
        #if os(iOS)
        .keyboardType(number ? .decimalPad : .default)
        #endif
        .accessibilityLabel("Tu respuesta")
        .privateAmount()
      Button(send) { go(answer) }.buttonStyle(.borderedProminent).disabled(answer.trimmed.isEmpty)
    }
  }

  func go(_ a: String?) {
    guard !busy else { return }
    if let a, a.trimmed.isEmpty { return }
    busy = true
    error = nil
    Task {
      defer { busy = false }
      do {
        try await model.rentaStep(year: year, answer: a?.trimmed)
        answer = ""
      } catch {
        // The answer stays in the box, to send again.
        self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)"
      }
    }
  }

  func remove(_ i: Int) {
    guard var next = p else { return }
    next.items.remove(at: i)
    save(next)
  }

  func save(_ next: TaxProfile) {
    Task { await model.run { try await model.store.save(profile: next) } }
  }
}

/// Capsule buttons that wrap to the next line.
struct FlowLayout: Layout {
  var spacing: CGFloat = 8
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let rows = rows(proposal.width ?? .infinity, subviews)
    return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0,
                  height: rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1)))
  }
  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var y = bounds.minY
    for row in rows(bounds.width, subviews) {
      var x = bounds.minX
      for i in row.items {
        let s = subviews[i].sizeThatFits(.unspecified)
        subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
        x += s.width + spacing
      }
      y += row.height + spacing
    }
  }
  private func rows(_ width: CGFloat, _ subviews: Subviews) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
    var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = []
    var cur: [Int] = [], w: CGFloat = 0, h: CGFloat = 0
    for (i, v) in subviews.enumerated() {
      let s = v.sizeThatFits(.unspecified)
      if !cur.isEmpty && w + spacing + s.width > width { rows.append((cur, w, h)); cur = []; w = 0; h = 0 }
      w += (cur.isEmpty ? 0 : spacing) + s.width
      h = max(h, s.height)
      cur.append(i)
    }
    if !cur.isEmpty { rows.append((cur, w, h)) }
    return rows
  }
}
