import FinanceAI
import FinanceCore
import FinanceUI
import SwiftUI

extension AppModel {
  /// A question for the Asistente from anywhere: a new conversation, the account that was open closed, the Asistente
  /// shown.
  func ask(_ question: String) {
    chatSession.new()
    chatSession.send(question)
    openAccount = nil
    pushed[.asistente] = nil   // the conversation, not a pushed Tableros
    tab = .asistente
  }

  /// A movement's question: what it's about, and what's said before it (the bank's text without IBAN, DNI or NAF).
  func question(about t: Txn) -> AskAbout {
    let name = payeeName(t), amount = fmtMoney(t.amount, t.currency, signed: true), day = shortDay(t.bookingDate)
    let account = store.accounts.first { $0.id == t.account }?.shownName ?? ""
    return AskAbout(
      subject: (hideAmounts ? [name, day] : [name, amount, day]).joined(separator: " · "),
      context: String(localized: "Sobre este movimiento de mi cuenta \(account): \(amount) con \(name) el \(day), en \(categoryLine(t)). El banco pone: «\(redactIds(t.description))»."),
      suggestions: t.amount < 0
        ? [String(localized: "¿Qué es este cargo?"), String(localized: "¿Cuánto he gastado aquí este año?"), String(localized: "¿Es normal este importe comparado con los anteriores?")]
        : [String(localized: "¿Qué es este ingreso?"), String(localized: "¿Cuánto me ha pagado este año?"), String(localized: "¿Es normal este importe comparado con los anteriores?")])
  }

  /// A payee's question: its movements, what was paid and received.
  func question(about h: PayeeHistory, key: String) -> AskAbout {
    let name = payeeName(key: key, h.payee)
    return AskAbout(
      subject: name,
      context: String(localized: "Sobre \(name), un comercio o persona de mis movimientos: \(h.count) movimientos del \(shortDay(h.first)) al \(shortDay(h.last)); en total le he pagado \(fmtMoney(h.out, h.currency)) y me ha pagado \(fmtMoney(h.in, h.currency))."),
      suggestions: h.dir == "out"
        ? [String(localized: "¿Cuánto he gastado aquí cada año?"), String(localized: "¿Ha subido lo que pago?"), String(localized: "¿Cómo podría gastar menos aquí?")]
        : [String(localized: "¿Cuánto me ha pagado cada año?"), String(localized: "¿Cuándo suele pagarme?")])
  }
}

/// A question about something on screen: what it's about (shown), what goes before the question, where to start.
struct AskAbout {
  let subject: String
  let context: String
  let suggestions: [String]
}

/// «Preguntar a la IA» on a movement's or a payee's page: a few questions to start from, or one's own, sent to the
/// Asistente with a line under it that says what the page is about (it reads the movements itself with its tools). The
/// question goes first: it names the conversation.
struct AskAboutButton: View {
  let about: AskAbout
  /// A sheet the button is in, closed with it.
  var dismissAlso: DismissAction?
  @State private var open = false

  var body: some View {
    Button("Preguntar a la IA", systemImage: "sparkles") { open = true }
      .help("Preguntar a la IA")
      .sheet(isPresented: $open) { AskAboutSheet(about: about, dismissAlso: dismissAlso) }
  }
}

private struct AskAboutSheet: View {
  let about: AskAbout
  let dismissAlso: DismissAction?
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var text = ""

  var body: some View {
    NavigationStack {
      Form {
        Section {
          Label { Text(verbatim: about.subject) } icon: { Image(systemName: "text.bubble").foregroundStyle(.tint) }
        }
        Section("Para empezar") {
          ForEach(about.suggestions, id: \.self) { q in
            Button { send(q) } label: { Label(q, systemImage: "sparkles").foregroundStyle(.primary) }
          }
        }
        Section {
          TextField("Tu pregunta", text: $text, axis: .vertical)
            .lineLimit(1...5)
            .submitLabel(.send)
            .onSubmit { send(text) }
        } footer: {
          Text("Se la haces al Asistente, en una conversación nueva, con lo que dice esta página.")
        }
      }
      .formStyle(.grouped)
      .navigationTitle("Preguntar a la IA")
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Preguntar") { send(text) }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }
    .presentationDetents([.medium, .large])
    .macSheet(width: 460, height: 460)
  }

  /// Closes the sheets first, one after the other, then asks: the account's sheet (AppModel.ask) after this one.
  func send(_ q: String) {
    let q = q.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !q.isEmpty else { return }
    (dismissAlso ?? dismiss)()
    let model = model, question = "\(q)\n\n\(about.context)"
    Task { try? await Task.sleep(for: .milliseconds(400)); model.ask(question) }
  }
}
