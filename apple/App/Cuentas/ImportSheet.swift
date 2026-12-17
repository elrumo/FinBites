import FinanceCore
import FinanceData
import FinanceServer
import FinanceUI
import SwiftUI
import UniformTypeIdentifiers

/// "Importar extracto" (StatementImport.vue): a bank's CSV, Norma 43 or (with a server) PDF, read and shown first,
/// then stored by sending the same file again. Movements already in the account are skipped. Offline, the file waits
/// and is imported when the server answers again (UploadQueue.swift); a PDF for an investment account is a broker's,
/// read by BrokerImport.
struct ImportSheet: View {
  /// The account it goes into; nil lets the person choose (or make a new one).
  let account: String?
  /// A file shared from another app, with the account (or new account) chosen there.
  var preset: ImportRequest?
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var file: (name: String, data: Data)?
  @State private var picking = false
  @State private var target = "new"
  @State private var name = ""
  @State private var type = AccountType.checking
  @State private var currency = "EUR"
  @State private var institution = ""
  @State private var mapping: CsvMapping?
  @State private var pick: String?
  @State private var preview: ImportPreview?
  @State private var error: String?
  @State private var busy = false
  /// The server didn't answer the preview: importing queues the file.
  @State private var offline = false

  /// A PDF for an investment account: a broker's or stock plan's statement, not a bank's.
  var brokerFile: Bool {
    file?.data.starts(with: Data("%PDF-".utf8)) == true && model.store.accounts.first { $0.id == target }?.type == .brokerage
  }

  var request: ImportRequest? {
    guard let file else { return nil }
    var r = ImportRequest(data: file.data, fileName: file.name)
    r.account = target
    r.name = name; r.type = type; r.currency = currency; r.institution = institution
    r.mapping = mapping; r.pick = pick
    return r
  }

  var body: some View {
    if brokerFile, let file {
      BrokerImport(portfolios: model.store.accounts.filter { $0.type == .brokerage && !$0.archived }.map { ($0.id, $0.shownName) },
                   initial: [("file", file.name, "application/pdf", file.data)], account: target)
    } else {
      sheet
    }
  }

  var sheet: some View {
    NavigationStack {
      Form {
        Section {
          Button { picking = true } label: {
            Label(file?.name ?? String(localized: "Elegir el fichero"), systemImage: "doc")
          }
          Picker("Cuenta", selection: $target) {
            Text("Una cuenta nueva").tag("new")
            ForEach(model.store.accounts.filter { !$0.archived }) { Text($0.shownName).tag($0.id) }
          }
          if target == "new" {
            TextField("Nombre", text: $name, prompt: Text(preview?.statement?.name ?? String(localized: "Cuenta importada")))
            TextField("Banco", text: $institution, prompt: Text("Opcional"))
            Picker("Tipo de cuenta", selection: $type) { ForEach(AccountType.allCases, id: \.self) { Text(loc($0.label)).tag($0) } }
            LabeledContent("Divisa") { TextField("Divisa", text: $currency).multilineTextAlignment(.trailing) }
          }
        } footer: {
          Text(model.store is ServerStore
               ? "CSV o Norma 43 de cualquier banco, o el PDF del extracto (lo lee la IA de tu servidor, sin números de cuenta)."
               : "CSV o Norma 43 de cualquier banco. Para leer un PDF hace falta un servidor de FinBites.")
        }
        if offline {
          Section {
            Label("Sin conexión con tu servidor. Pulsa «Importar» y lo importará en cuanto vuelva, sin vista previa.", systemImage: "wifi.slash")
              .foregroundStyle(.secondary)
          }
        }
        if let error { Section { Text(error).foregroundStyle(.red) } }
        if let p = preview { PreviewSection(p: p, mapping: $mapping, pick: $pick) }
        PendingUploads()
      }
      .formStyle(.grouped)
      .navigationTitle("Importar extracto")
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button(preview.map { String(localized: "Importar \($0.count)") } ?? String(localized: "Importar")) { commit() }
            .disabled(busy || (!offline && (preview?.count ?? 0) == 0))
        }
      }
      .overlay { if busy { ProgressView() } }
      .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText, .pdf, .data]) { result in
        guard case .success(let url) = result else { return }
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        if let data = try? Data(contentsOf: url) { file = (url.lastPathComponent, data); mapping = nil; pick = nil }
      }
      .task(id: "\(file?.name ?? "")|\(target)|\(mapping.map { $0.json.stringify() } ?? "")|\(pick ?? "")") { await read() }
      .onAppear {
        target = account ?? model.store.accounts.first { !$0.archived && $0.provider == "manual" }?.id ?? "new"
        if let p = preset {
          file = (p.fileName, p.data)
          target = p.account; name = p.name; type = p.type; institution = p.institution
          if !p.currency.isEmpty { currency = p.currency }
        }
        if file == nil { picking = true }
      }
    }
    .frame(minWidth: 420, minHeight: 560)
  }

  func read() async {
    guard let request, !brokerFile else { return }
    busy = true
    defer { busy = false }
    do {
      let p = try await model.store.previewImport(request)
      preview = p
      error = nil
      offline = false
      if mapping == nil, let m = p.mapping { mapping = m }
      if target == "new", currency == "EUR", let c = p.statement?.currency { currency = c }
    } catch let e as APIError where e == .offline && model.store is ServerStore {
      preview = nil
      offline = true
      error = nil
    } catch {
      preview = nil
      offline = false
      self.error = error.localizedDescription
    }
  }

  func commit() {
    guard let request else { return }
    busy = true
    Task {
      do {
        if offline { try await queue(request) } else {
          let out = try await model.store.commitImport(request)
          model.toast = Toast(text: out.inserted > 0 ? String(localized: "\(out.inserted) movimientos nuevos") : String(localized: "Ya estaban todos"))
        }
        dismiss()
      } catch let e as APIError where e == .offline && model.store is ServerStore {
        do { try await queue(request); dismiss() } catch { self.error = error.localizedDescription }
      } catch {
        self.error = error.localizedDescription
      }
      busy = false
    }
  }

  func queue(_ r: ImportRequest) async throws {
    guard let s = model.store as? ServerStore else { throw APIError.offline }
    try await s.queue(.statement, fileName: r.fileName, data: r.data, fields: r.fields)
    model.toast = Toast(text: String(localized: "Sin conexión: se importará en cuanto vuelva"))
  }
}

/// The files waiting for the server (UploadQueue.swift), each with why it's waiting; swipe to forget one.
struct PendingUploads: View {
  @Environment(AppModel.self) private var model
  var body: some View {
    if let s = model.store as? ServerStore, !s.uploads.isEmpty {
      Section {
        ForEach(s.uploads) { u in
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: u.fileName).lineLimit(1)
            Text(u.lastError ?? String(localized: "Esperando conexión")).font(.caption).foregroundStyle(.secondary)
          }
          .swipeActions { Button("Quitar", systemImage: "trash", role: .destructive) { s.drop(upload: u.id) } }
          .contextMenu { Button("Quitar", systemImage: "trash", role: .destructive) { s.drop(upload: u.id) } }
        }
      } header: {
        Text("Por importar")
      } footer: {
        Text("Se importan solos en cuanto tu servidor responde.")
      }
    }
  }
}

/// What the file holds: the period, what's already there, what's wrong, the columns (CSV) or the account (Norma 43),
/// and the first movements.
private struct PreviewSection: View {
  let p: ImportPreview
  @Binding var mapping: CsvMapping?
  @Binding var pick: String?

  var body: some View {
    Section {
      LabeledContent("Formato", value: p.format == "n43" ? "Norma 43" : p.format.uppercased())
      LabeledContent("Movimientos", value: String(p.count))
      if !p.from.isEmpty { LabeledContent("Periodo") { Text("Del \(shortDay(p.from)) al \(shortDay(p.to))") } }
      if p.duplicates > 0 { Text("\(p.duplicates) ya estaban en la cuenta: no se repiten.").foregroundStyle(.secondary) }
      if let s = p.statement, let closing = s.closing {
        LabeledContent("Saldo final") { MoneyText(minor: closing, currency: s.currency) }
      }
      if let accounts = p.accounts, accounts.count > 1 {
        Picker("Cuenta del fichero", selection: Binding(get: { pick ?? p.statement?.mask ?? accounts[0] }, set: { pick = $0 })) {
          ForEach(accounts, id: \.self) { Text(verbatim: "•• \($0)").tag($0) }
        }
      }
    } header: {
      Text("Lo que hay en el fichero")
    }
    if !p.problems.isEmpty {
      Section("Avisos") {
        ForEach(p.problems.prefix(8), id: \.self) { Text(verbatim: $0).font(.footnote) }
        if p.problems.count > 8 { Text("y \(p.problems.count - 8) más").font(.footnote).foregroundStyle(.secondary) }
      }
    }
    if let header = p.header, p.format == "csv", let m = mapping {
      Section("Columnas") { MappingEditor(header: header, mapping: Binding(get: { m }, set: { mapping = $0 })) }
    }
    if !p.rows.isEmpty {
      Section("Primeros movimientos") {
        ForEach(Array(p.rows.prefix(12).enumerated()), id: \.offset) { _, r in
          HStack {
            VStack(alignment: .leading) {
              Text(verbatim: r.description).lineLimit(1)
              Text(shortDay(r.bookingDate)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            MoneyText(minor: r.amount, currency: r.currency, signed: true).moneyTone(r.amount)
          }
        }
      }
    }
  }
}

/// A CSV's columns, when the guess is wrong: which holds the date, the concept and the amount (or debit and credit),
/// and how its numbers and dates are written.
private struct MappingEditor: View {
  let header: [String]
  @Binding var mapping: CsvMapping

  func column(_ title: LocalizedStringKey, _ key: WritableKeyPath<CsvMapping, Int?>) -> some View {
    Picker(title, selection: Binding(get: { mapping[keyPath: key] ?? -1 }, set: { mapping[keyPath: key] = $0 < 0 ? nil : $0 })) {
      Text("Ninguna").tag(-1)
      ForEach(Array(header.enumerated()), id: \.offset) { i, h in Text(verbatim: h.isEmpty ? "#\(i + 1)" : h).tag(i) }
    }
  }

  var body: some View {
    Picker("Fecha", selection: $mapping.date) {
      ForEach(Array(header.enumerated()), id: \.offset) { i, h in Text(verbatim: h.isEmpty ? "#\(i + 1)" : h).tag(i) }
    }
    Picker("Concepto", selection: $mapping.description) {
      ForEach(Array(header.enumerated()), id: \.offset) { i, h in Text(verbatim: h.isEmpty ? "#\(i + 1)" : h).tag(i) }
    }
    column("Importe", \.amount)
    column("Cargo", \.debit)
    column("Abono", \.credit)
    column("Comercio o persona", \.counterparty)
    Picker("Decimales", selection: $mapping.decimal) {
      Text(verbatim: "1.234,56").tag(",")
      Text(verbatim: "1,234.56").tag(".")
    }
    Picker("Fechas", selection: $mapping.dates) {
      Text("día/mes/año").tag("dmy")
      Text("mes/día/año").tag("mdy")
      Text("año-mes-día").tag("ymd")
    }
  }
}

#Preview("Importar extracto") {
  ImportSheet(account: nil).environment(AppModel.preview())
}
