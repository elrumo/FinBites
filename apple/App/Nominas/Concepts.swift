import Charts
import FinanceAI
import FinanceCore
import FinanceData
import FinanceServer
import FinanceUI
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

// What each concept of the payslips is (concepts.ts) and the work documents the assistant looks things up in
// (workdocs.ts). With the server's AI: its routes, which keep both. Otherwise this device's AI writes the
// descriptions (kept in UserDefaults) and the documents stay in Application Support.

extension AppModel {
  private var serverRuns: Bool { ai.primary == .server && server != nil }
  private var notesKey: String { "conceptNotes.\(AppLanguage.code)" }

  /// The descriptions kept, then (once per launch, or `force`) the AI writes the missing ones, `first`'s concepts
  /// first. Quiet unless `force`: it's a nice-to-have.
  func describeConcepts(first: Payslip? = nil, force: Bool = false) async {
    if serverRuns, let s = server {
      do {
        var j = try await s.client.send("POST", "payslips/concepts", json: ["ai": false])
        if force || (!conceptsAsked && (j["missing"]?.number ?? 0) > 0) {
          conceptsAsked = true
          j = try await s.client.send("POST", "payslips/concepts", json: ["ai": true])
        }
        var notes: [String: String] = [:]
        for (k, v) in j["descriptions"]?.object ?? JSONObject() { notes[k] = v.string }
        conceptNotes = notes
      } catch {
        if force { toast = Toast(text: error.localizedDescription, isError: true) }
      }
      return
    }
    var kept = UserDefaults.standard.dictionary(forKey: notesKey) as? [String: String] ?? [:]
    conceptNotes = kept
    guard force || !conceptsAsked else { return }
    conceptsAsked = true
    let mine = Set(first.map { ConceptPrompts.concepts([$0]).map(\.key) } ?? [])
    let missing = ConceptPrompts.concepts(store.payslips).filter { kept[$0.key] == nil }
    // ponytail: 30 at a time, so the device's model (4k tokens) fits; the rest on the next payslip opened.
    let batch = Array((missing.filter { mine.contains($0.key) } + missing.filter { !mine.contains($0.key) }).prefix(30))
    guard !batch.isEmpty else { return }
    do {
      let answer = try await router(preferring: nil).answer(.card, AIRequest(system: ConceptPrompts.system + AppLanguage.rule,
        messages: [AIMessage(role: "user", content: ConceptPrompts.request(batch))], maxTokens: 6000))
      kept.merge(ConceptPrompts.read(answer.text, batch)) { _, new in new }
      UserDefaults.standard.set(kept, forKey: notesKey)
      conceptNotes = kept
    } catch {
      if force { toast = Toast(text: error.localizedDescription, isError: true) }
    }
  }

  /// A question for the Asistente, in a new conversation.
  func askAsistente(_ q: String) {
    chatSession.new()
    chatSession.send(q)
    pushed[.asistente] = nil
    tab = .asistente
  }

  // MARK: Work documents

  private var docsFile: URL {
    URL.applicationSupportDirectory.appending(path: "workdocs.json")
  }

  func loadWorkDocs() async {
    if store is ServerStore, let s = server {
      if let j = try? await s.client.send("GET", "workdocs"), let list: [WorkDoc] = try? decodeJSON(j) { workDocs = list }
    } else {
      workDocs = (try? JSONDecoder().decode([WorkDoc].self, from: Data(contentsOf: docsFile))) ?? []
    }
  }

  /// A PDF's or a text file's text for a work document: tidied and without ids. nil: none (a scan).
  static func workDocText(_ data: Data, pdf: Bool) -> String? {
    WorkDocs.clean((pdf ? PDFDocument(data: data)?.string : String(data: data, encoding: .utf8)) ?? "")
  }

  static let noDocText = String(localized: "El documento no tiene texto: si es un escaneo, pásalo por un OCR o súbelo como texto")

  /// A PDF or text file as a work document of `kind`: its text read here (PDFKit), tidied and without ids.
  func addWorkDoc(_ url: URL, kind: DocKind) async {
    let ok = url.startAccessingSecurityScopedResource()
    defer { if ok { url.stopAccessingSecurityScopedResource() } }
    guard let data = try? Data(contentsOf: url) else { return }
    await addWorkDoc(name: url.deletingPathExtension().lastPathComponent, data: data, pdf: url.pathExtension.lowercased() == "pdf", kind: kind)
  }

  func addWorkDoc(name: String, data: Data, pdf: Bool, kind: DocKind) async {
    guard let text = Self.workDocText(data, pdf: pdf) else {
      toast = Toast(text: Self.noDocText, isError: true)
      return
    }
    let name = String(name.prefix(120))
    await run(String(localized: "Documento añadido")) {
      if self.store is ServerStore, let s = self.server {
        _ = try await s.client.send("POST", "workdocs", json: ["kind": .string(kind.rawValue), "name": .string(name), "text": .string(text)])
      } else {
        guard self.workDocs.count < 20 else { throw FinanceError(String(localized: "Ya tienes 20 documentos: borra alguno antes de subir otro")) }
        let doc = WorkDoc(id: UUID().uuidString, kind: kind, name: name, text: text, chars: text.count, createdAt: isoString(.now))
        try self.saveLocalDocs(self.workDocs + [doc])
      }
    }
    await loadWorkDocs()
  }

  func deleteWorkDoc(_ d: WorkDoc) async {
    await run {
      if self.store is ServerStore, let s = self.server {
        _ = try await s.client.send("DELETE", "workdocs/\(d.id)")
      } else {
        try self.saveLocalDocs(self.workDocs.filter { $0.id != d.id })
      }
    }
    await loadWorkDocs()
  }

  private func saveLocalDocs(_ docs: [WorkDoc]) throws {
    try FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
    try JSONEncoder().encode(docs).write(to: docsFile, options: [.atomic, .completeFileProtection])
  }

  /// The documents with their text, for this device's AI. ponytail: a server's are only read by the server's AI.
  var docsForDeviceAI: [WorkDoc] {
    store is ServerStore ? [] : (try? JSONDecoder().decode([WorkDoc].self, from: Data(contentsOf: docsFile))) ?? []
  }
}

/// One concept of the payslips (PayslipDetail.vue's concept modal): what it is, how it changed payslip by payslip,
/// its totals, and a question for the Asistente.
struct ConceptSheet: View, @MainActor Identifiable {
  let concept: String
  /// "+" earning, "-" deduction.
  let sign: String
  var id: String { sign + concept }
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var describing = false
  @AppStorage("chart.concept") private var chartKind = ChartKind.bar

  struct Point: Identifiable { let id: String; let date: Date; let year: Int; let amount: Double; let label: String }

  var points: [Point] {
    stableSorted(model.store.payslips, by: byPeriod).compactMap { p in
      let v = p.items.filter { $0.concept == concept }.reduce(0) { $0 + (sign == "+" ? $1.earning : $1.deduction) }
      guard v != 0 else { return nil }
      let date = Calendar.current.date(from: DateComponents(year: p.year, month: p.month, day: 15)) ?? .now
      return Point(id: p.id, date: date, year: p.year, amount: v, label: periodName(p))
    }
  }

  var body: some View {
    let pts = points
    let years = Dictionary(grouping: pts, by: \.year).map { (year: $0.key, total: $0.value.reduce(0) { $0 + $1.amount }) }.sorted { $0.year > $1.year }
    let total = pts.reduce(0) { $0 + $1.amount }
    let last = pts.last
    let before = pts.dropLast().last
    NavigationStack {
      List {
        Section {
          VStack(alignment: .leading, spacing: 10) {
            Label(sign == "+" ? "Devengo: lo que cobras" : "Deducción: lo que te descuentan",
                  systemImage: sign == "+" ? "arrow.down.left" : "arrow.up.right")
              .font(.subheadline).foregroundStyle(sign == "+" ? .green : .orange)
            if let note = model.conceptNotes[id] {
              Label { Text(note) } icon: { Image(systemName: "sparkles").foregroundStyle(.tint) }
                .accessibilityHint("Escrito por la IA")
              Text("Escrito por la IA: puede equivocarse.").font(.caption2).foregroundStyle(.tertiary)
            } else {
              Button {
                Task { describing = true; await model.describeConcepts(force: true); describing = false }
              } label: {
                if describing { ProgressView().controlSize(.small) } else { Label("Explicar con IA", systemImage: "sparkles") }
              }
              .disabled(describing)
            }
          }
        }
        if let last {
          Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], spacing: 10) {
              stat("Última nómina", eur(last.amount), last.label)
              stat("Media por nómina", eur(total / Double(pts.count)), String(localized: "\(pts.count) nóminas"))
              stat("Total", eur(total), String(localized: "desde \(pts.first!.label)"))
              if let before, before.amount != 0 {
                let change = (last.amount - before.amount) / abs(before.amount) * 100
                stat("Cambio", (change >= 0 ? "+" : "") + pct(change), String(localized: "frente a \(before.label)"))
              }
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
          }
        }
        if pts.count > 1 {
          Section {
            Chart(pts) { p in
              KindMark(chartKind, x: .value("Mes", p.date, unit: .month), y: .value("Importe", p.amount))
                .foregroundStyle(sign == "+" ? Color.green.gradient : Color.orange.gradient)
            }
            .chartXAxis {
              AxisMarks(values: .stride(by: .month, count: pts.count <= 12 ? 1 : pts.count <= 24 ? 3 : 6)) { _ in
                AxisGridLine()
                AxisValueLabel(format: pts.count > 12 ? .dateTime.month(.abbreviated).year(.twoDigits) : .dateTime.month(.abbreviated))
              }
            }
            .chartValues(at: pts.map(\.date)) { d in
              // A month's bar may stack two payslips (an extra pay): each says its own.
              let same = pts.filter { Calendar.current.isDate($0.date, equalTo: d, toGranularity: .month) }
              return same.count == 1 ? ChartValues(same[0].label, value: eur(same[0].amount))
                : ChartValues(d.formatted(.dateTime.month(.wide).year()), same.map { (color: nil, label: $0.label, value: eur($0.amount)) })
            }
            .frame(height: 200)
            .privateAmount()
          } header: {
            HStack {
              Text("Nómina a nómina")
              Spacer()
              ChartKindMenu($chartKind).textCase(nil)
            }
          }
        }
        if years.count > 1 {
          Section("Por año") {
            ForEach(years, id: \.year) { y in
              HStack { Text(verbatim: String(y.year)); Spacer(); AmountText(y.total) }
            }
          }
        }
        Section {
          Button {
            dismiss()
            model.askAsistente(sign == "+"
              ? String(localized: "¿Qué es «\(concept)» en mi nómina, por qué lo cobro y cómo ha cambiado?")
              : String(localized: "¿Qué es «\(concept)» en mi nómina, por qué me lo descuentan y cómo ha cambiado?"))
          } label: {
            Label("Preguntar a la IA", systemImage: "bubble.left.and.text.bubble.right")
          }
        } footer: {
          Text("El Asistente ve tus nóminas y, si los subiste, tu contrato y tu convenio.")
        }
      }
      .navigationTitle(Text(verbatim: concept))
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } } }
    }
    .presentationDetents([.medium, .large])
    .macSheet(width: 560, height: 640)
  }

  func stat(_ title: LocalizedStringKey, _ value: String, _ hint: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(title).font(.caption).foregroundStyle(.secondary)
      Text(value).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).privateAmount()
      Text(verbatim: hint).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(10)
    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
    .accessibilityElement(children: .combine)
  }
}

/// The work documents (WorkDocs.vue): the contract, pay and benefits, the convenio… for the Asistente to look up.
struct WorkDocsView: View {
  @Environment(AppModel.self) private var model
  @State private var kind = DocKind.contrato
  @State private var picking = false
  @State private var busy = false

  var body: some View {
    List {
      Section {
        if model.workDocs.isEmpty {
          ContentUnavailableView {
            Label("Sin documentos", systemImage: "doc.text.magnifyingglass")
          } description: {
            Text("Sube tu contrato, tu convenio colectivo o lo que te pagan y sus beneficios: el Asistente los consultará al responder sobre tu nómina y tus derechos.")
          }
        }
        ForEach(model.workDocs) { d in
          HStack(spacing: 12) {
            IconBadge(lucide: d.kind.icon, tint: .accentColor)
            VStack(alignment: .leading, spacing: 2) {
              Text(verbatim: d.name).lineLimit(1)
              Text("\(loc(d.kind.label)) · \(((d.chars ?? d.text.count) / 1000).formatted()) mil caracteres").font(.caption).foregroundStyle(.secondary)
            }
          }
          .swipeActions { Button("Eliminar", systemImage: "trash", role: .destructive) { Task { await model.deleteWorkDoc(d) } } }
          .contextMenu { Button("Eliminar", systemImage: "trash", role: .destructive) { Task { await model.deleteWorkDoc(d) } } }
        }
      } footer: {
        Text("Se guarda su texto, sin números de cuenta ni DNI. Solo lo lee la IA que elijas, al responder.")
      }
    }
    .sectionTitle("Documentos del trabajo")
    .sectionToolbar {
      ToolbarItem(placement: .primaryAction) {
        Menu {
          ForEach(DocKind.allCases) { k in
            Button(loc(k.label), systemImage: LucideSymbols.symbol(k.icon)) { kind = k; picking = true }
          }
        } label: {
          if busy { ProgressView().controlSize(.small) } else { Label("Añadir", systemImage: "plus") }
        }
        .disabled(busy || model.workDocs.count >= 20)
      }
    }
    .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf, .plainText], allowsMultipleSelection: true) { result in
      guard case .success(let urls) = result else { return }
      // Several at once (a contract and its annexes): one after another, each under its own file name.
      Task { busy = true; for url in urls { await model.addWorkDoc(url, kind: kind) }; busy = false }
    }
    .task { await model.loadWorkDocs() }
  }
}
