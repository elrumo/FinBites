import FinanceCore
import FinanceUI
import SwiftUI

/// Resumen › a top card, new or changed: asked of the AI or written by hand, previewed on the year (CardEditor.vue).
struct CardEditor: View {
  let card: Card?
  let year: Int
  let save: (Card) -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var draft = Card(id: "", label: "", icon: "i-lucide-sparkles", value: "", hint: "", tone: "")
  @State private var prompt = ""
  @State private var busy = false
  @State private var error: String?
  @State private var pickingIcon = false

  static let fields: LocalizedStringKey = "a = el año que ves, p = el anterior (puede no haber). gross, net, withheld, ss, salary, count, rate (retenido / bruto, %), printed (retención media en nómina, %), last.rate (retención de la última nómina), estimate.refund, estimate.marginal, estimate.effective, estimate.base, cats.espp… · c = cambio sobre los mismos meses del año anterior (c.gross en %, c.rate en puntos)."
  static let functions: LocalizedStringKey = "eur(x), pct(x), num(x, decimales), signed(x), change(ahora, antes), abs, min, max, round(x, decimales) · + - * / · cond ? 'sí' : 'no'"

  var data: CardData { cardData(model.store.payslips, model.store.profiles, year, model.discount ?? 0, model.quote) }
  /// A built-in card's text in the person's language, as its tile shows it (the fields keep the Spanish template, as
  /// on the web).
  var preview: ShownCard { showCard(draft.localized, data) }
  var ready: Bool { !draft.label.trimmed.isEmpty && !draft.value.trimmed.isEmpty && preview.error == nil }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField(draft.value.isEmpty ? "P. ej. «mi tramo real de IRPF frente a la retención que me aplicaron el último ejercicio»" : "P. ej. «compáralo con el año anterior»",
                    text: $prompt, axis: .vertical)
            .lineLimit(2...5)
            .onSubmit(generate)
          Button(draft.value.isEmpty ? "Crear con IA" : "Cambiar con IA", systemImage: "sparkles", action: generate)
            .disabled(prompt.trimmed.isEmpty || busy)
          if busy { ProgressView("Pensando…") }
          if let error { Text(error).foregroundStyle(.red).font(.footnote) }
        } header: {
          Text(draft.value.isEmpty ? "Pídesela a la IA" : "Pídele un cambio a la IA")
        } footer: {
          Text("Pídesela a la IA o escribe tú las fórmulas: se recalculan con el año que estés viendo.")
        }

        Section("Vista previa · \(String(year))") {
          StatCard(label: preview.label.isEmpty ? String(localized: "Sin título") : preview.label, value: preview.value, hint: preview.hint,
                   icon: draft.icon, tone: preview.tone)
            .frame(maxWidth: 260, alignment: .leading)
            .listRowBackground(Color.clear)
            .accessibilityAddTraits(.updatesFrequently)
        }

        Section {
          TextField("Título", text: $draft.label, prompt: Text("Tramo real {p.year}"))
          Button { pickingIcon = true } label: {
            LabeledContent("Icono") { Image(systemName: LucideSymbols.symbol(draft.icon)) }
          }
          .tint(.primary)
          TextField("Valor", text: $draft.value, prompt: Text(verbatim: "{pct(a.estimate.marginal)}")).font(.body.monospaced())
          TextField("Detalle", text: $draft.hint, prompt: Text("En nómina {pct(a.printed)}")).font(.body.monospaced())
          Picker("Color", selection: toneChoice) {
            Text("Ninguno").tag("")
            Text("Verde").tag("success")
            Text("Rojo").tag("error")
            Text("Según fórmula").tag("formula")
          }
          if toneChoice.wrappedValue == "formula" {
            TextField("Fórmula del color", text: $draft.tone, prompt: Text(verbatim: "{a.estimate.refund >= 0 ? 'success' : 'error'}")).font(.body.monospaced())
          }
        } footer: {
          DisclosureGroup("Qué puedo usar en las fórmulas") {
            VStack(alignment: .leading, spacing: 6) {
              Text("Las fórmulas van entre llaves: {eur(a.gross)}.")
              Text(Self.fields)
              Text(Self.functions)
            }
            .font(.caption)
            .textSelection(.enabled)
          }
        }
        .autocorrectionDisabled()
        #if os(iOS)
        .textInputAutocapitalization(.never)
        #endif
      }
      .formStyle(.grouped)
      .navigationTitle(card == nil ? "Nueva tarjeta" : "Editar tarjeta")
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() }.disabled(busy) }
        ToolbarItem(placement: .confirmationAction) {
          Button("Guardar") {
            if let c = cleanCards(.array([draft.json])).first { save(c) }
            dismiss()
          }
          .disabled(!ready || busy)
        }
      }
      .sheet(isPresented: $pickingIcon) { IconPicker(icon: $draft.icon) }
    }
    .interactiveDismissDisabled(busy)
    .onAppear { if let card { draft = card } }
    .macSheet(width: 460, height: 560)
  }

  /// '' / 'success' / 'error' as a choice; anything else is a formula.
  var toneChoice: Binding<String> {
    Binding(
      get: { ["", "success", "error"].contains(draft.tone) ? draft.tone : "formula" },
      set: { draft.tone = $0 == "formula" ? "{a.estimate.refund >= 0 ? 'success' : 'error'}" : $0 }
    )
  }

  func generate() {
    let ask = prompt.trimmed
    guard !ask.isEmpty, !busy else { return }
    busy = true
    error = nil
    Task {
      defer { busy = false }
      do {
        let c = try await model.askCard(prompt: ask, current: draft.value.isEmpty ? nil : draft, year: year)
        draft = Card(id: draft.id, label: c.label, icon: c.icon, value: c.value, hint: c.hint, tone: c.tone)
        prompt = ""
      } catch {
        // The request stays in the box, to send again.
        self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)"
      }
    }
  }
}

/// The Lucide names the app knows, as SF Symbols, searchable.
private struct IconPicker: View {
  @Binding var icon: String
  @Environment(\.dismiss) private var dismiss
  @State private var query = ""
  var names: [String] {
    LucideSymbols.map.keys.sorted().filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
  }
  var body: some View {
    NavigationStack {
      ScrollView {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 64))], spacing: 12) {
          ForEach(names, id: \.self) { name in
            Button {
              icon = "i-lucide-" + name
              dismiss()
            } label: {
              VStack(spacing: 4) {
                Image(systemName: LucideSymbols.map[name]!).font(.title2).frame(height: 32)
                Text(name).font(.caption2).lineLimit(1)
              }
              .frame(maxWidth: .infinity)
              .padding(6)
              .background(icon == "i-lucide-" + name ? AnyShapeStyle(.tint.opacity(0.15)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(name)
          }
        }
        .padding()
      }
      .searchable(text: $query, prompt: "Buscar icono")
      .navigationTitle("Icono")
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } } }
    }
    .macSheet(width: 420, height: 420)
  }
}

extension String {
  var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
