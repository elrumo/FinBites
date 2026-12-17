import FinanceCore
import FinanceData
import FinanceServer
import FinanceUI
import SwiftUI
import UniformTypeIdentifiers

/// "Importar extracto" (StatementImport.vue): a bank's CSV, Norma 43 or (with a server) PDF statements, one or several
/// at once (a bank that exports a month at a time), each read and shown first, then stored by sending the same file
/// again, all into one account. Movements already in the account are skipped. Offline, the files wait and are imported
/// when the server answers again (UploadQueue.swift); PDFs for an investment account are a broker's, read by
/// BrokerImport.
struct ImportSheet: View {
  /// The account it goes into; nil lets the person choose (or make a new one).
  let account: String?
  /// A file shared from another app, with the account (or new account) chosen there.
  var preset: ImportRequest?
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var files: [Item] = []
  @State private var selected: UUID?
  @State private var picking = false
  @State private var target = "new"
  @State private var name = ""
  @State private var type = AccountType.checking
  @State private var currency = "EUR"
  @State private var institution = ""
  @State private var error: String?
  @State private var busy = false
  @State private var readers = Readers()

  /// One file: its own columns (CSV) and account inside it (Norma 43), read on its own. `seq` keeps only its latest
  /// reading; `account`, the one that reading counted the movements already there in.
  struct Item: Identifiable {
    let id = UUID()
    var name: String
    var data: Data
    var mapping: CsvMapping?
    var pick: String?
    var preview: ImportPreview?
    var error: String?
    var reading = true
    /// The server didn't answer its preview: importing queues it.
    var away = false
    var seq = 0
    var account: String?
    var pdf: Bool { data.starts(with: Data("%PDF-".utf8)) }
  }
  /// Waiting to be read, and how many are being read: three at a time (a PDF can take the server's AI a minute).
  final class Readers { var queue: [UUID] = []; var running = 0 }
  /// A reading each, and each again when the account changes: the server allows 120 an hour.
  static let most = 20

  /// The one whose preview shows: the one tapped, else the first.
  var current: Item? { files.first { $0.id == selected } ?? files.first }
  var offline: Bool { files.contains { $0.away } }
  /// Queued, every file would make its own new account: the first one can't make it for the rest.
  var stuck: Bool { offline && target == "new" && files.count > 1 }
  var total: Int { files.reduce(0) { $0 + ($1.preview?.count ?? 0) } }

  /// PDFs for an investment account: a broker's or stock plan's statements, not a bank's.
  var brokerFiles: Bool {
    !files.isEmpty && files.allSatisfy(\.pdf) && model.store.accounts.first { $0.id == target }?.type == .brokerage
  }

  func request(_ f: Item, into account: String? = nil) -> ImportRequest {
    var r = ImportRequest(data: f.data, fileName: f.name)
    r.account = account ?? target
    r.name = name; r.type = type; r.currency = currency; r.institution = institution
    r.mapping = f.mapping; r.pick = f.pick
    return r
  }

  var body: some View {
    if brokerFiles {
      BrokerImport(portfolios: model.store.accounts.filter { $0.type == .brokerage && !$0.archived }.map { ($0.id, $0.shownName) },
                   initial: files.map { ("file", $0.name, "application/pdf", $0.data) }, account: target)
    } else {
      sheet
    }
  }

  var sheet: some View {
    NavigationStack {
      Form {
        Section {
          Button { picking = true } label: {
            Label(files.count == 1 ? files[0].name : files.isEmpty ? String(localized: "Elegir los ficheros") : String(localized: "Añadir más ficheros"),
                  systemImage: files.count > 1 ? "doc.on.doc" : "doc")
          }
          Picker("Cuenta", selection: $target) {
            Text("Una cuenta nueva").tag("new")
            ForEach(model.store.accounts.filter { !$0.archived }) { Text($0.shownName).tag($0.id) }
          }
          if target == "new" {
            TextField("Nombre", text: $name, prompt: Text(current?.preview?.statement?.name ?? String(localized: "Cuenta importada")))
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
            Label(stuck ? "Sin conexión, varios ficheros solo pueden ir a una cuenta que ya exista."
                        : "Sin conexión con tu servidor. Pulsa «Importar» y lo importará en cuanto vuelva, sin vista previa.",
                  systemImage: "wifi.slash")
              .foregroundStyle(.secondary)
          }
        }
        if let error { Section { Text(error).foregroundStyle(.red) } }
        // Several: each file and how its reading went; the one tapped shows below.
        if files.count > 1 {
          Section("Ficheros") {
            ForEach(files) { f in
              Button { selected = f.id } label: { FileRow(f: f, chosen: f.id == current?.id) }
                .buttonStyle(.plain)
                .swipeActions { Button("Quitar", systemImage: "trash", role: .destructive) { remove(f.id) } }
                .contextMenu { Button("Quitar", systemImage: "trash", role: .destructive) { remove(f.id) } }
            }
          }
        }
        if let f = current {
          if files.count == 1, let e = f.error { Section { Text(e).foregroundStyle(.red) } }
          if let p = f.preview {
            PreviewSection(p: p,
                           mapping: Binding(get: { f.mapping }, set: { m in update(f.id) { $0.mapping = m }; read(f.id) }),
                           pick: Binding(get: { f.pick }, set: { m in update(f.id) { $0.pick = m }; read(f.id) }))
          }
        }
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
          Button(total > 0 ? String(localized: "Importar \(total)") : String(localized: "Importar")) { commit() }
            .disabled(busy || files.contains { $0.reading } || stuck || (!offline && total == 0))
        }
      }
      .overlay { if busy { ProgressView() } }
      .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText, .pdf, .data],
                    allowsMultipleSelection: true) { result in
        guard case .success(let urls) = result else { return }
        add(urls.compactMap { url -> (String, Data)? in
          let ok = url.startAccessingSecurityScopedResource()
          defer { if ok { url.stopAccessingSecurityScopedResource() } }
          return (try? Data(contentsOf: url)).map { (url.lastPathComponent, $0) }
        })
      }
      // The account they go into: how many are already there changes, so each is read again (one waiting reads for it).
      .onChange(of: target) { _, t in
        for f in files where f.account != t && !readers.queue.contains(f.id) { read(f.id) }
      }
      .onAppear {
        // The account first, so the files are read for it.
        target = account ?? model.store.accounts.first { !$0.archived && $0.provider == "manual" }?.id ?? "new"
        if let p = preset {
          target = p.account; name = p.name; type = p.type; institution = p.institution
          if !p.currency.isEmpty { currency = p.currency }
          add([(p.fileName, p.data)])
        }
        if files.isEmpty { picking = true }
      }
    }
    .frame(minWidth: 420, minHeight: 560)
  }

  func update(_ id: UUID, _ change: (inout Item) -> Void) {
    if let i = files.firstIndex(where: { $0.id == id }) { change(&files[i]) }
  }

  func add(_ chosen: [(String, Data)]) {
    guard !busy else { return } // importing: the list is the one being stored
    let fresh = chosen.filter { c in !files.contains { $0.name == c.0 && $0.data == c.1 } }
    let room = max(0, Self.most - files.count)
    if fresh.count > room { model.toast = Toast(text: String(localized: "Hasta 20 ficheros cada vez."), isError: true) }
    let items = fresh.prefix(room).map { Item(name: $0.0, data: $0.1) }
    files += items
    if let first = items.first { selected = first.id }
    for i in items { read(i.id) }
  }

  func remove(_ id: UUID) {
    files.removeAll { $0.id == id } // a reading on its way finds nothing to fill
    readers.queue.removeAll { $0 == id }
  }

  /// To be read (again) with what it has now; a reading already on its way is dropped when it answers.
  func read(_ id: UUID) {
    update(id) { $0.reading = true }
    if !readers.queue.contains(id) { readers.queue.append(id) }
    pump()
  }

  func pump() {
    guard !brokerFiles else { return } // BrokerImport reads them
    while readers.running < 3, !readers.queue.isEmpty {
      let id = readers.queue.removeFirst()
      guard let i = files.firstIndex(where: { $0.id == id }) else { continue }
      files[i].seq += 1
      files[i].account = target
      let n = files[i].seq, r = request(files[i])
      readers.running += 1
      Task {
        await readNow(id, n, r)
        readers.running -= 1
        pump()
      }
    }
  }

  func readNow(_ id: UUID, _ n: Int, _ r: ImportRequest) async {
    var preview: ImportPreview?, problem: String?, away = false
    do {
      preview = try await model.store.previewImport(r)
    } catch let e as APIError where e == .offline && model.store is ServerStore {
      away = true
    } catch {
      problem = error.localizedDescription
    }
    guard let i = files.firstIndex(where: { $0.id == id }), files[i].seq == n else { return }
    files[i].preview = preview
    files[i].error = problem
    files[i].away = away
    if files[i].mapping == nil { files[i].mapping = preview?.mapping }
    files[i].reading = readers.queue.contains(id)
    if target == "new", currency == "EUR", let c = preview?.statement?.currency { currency = c }
  }

  /// Each in turn, into the account chosen: into a new one, the first makes it and the rest go into it. One that fails
  /// stays, with why; the rest are stored. Offline, the ones the server didn't read wait for it.
  func commit() {
    busy = true
    error = nil
    Task {
      var into = target
      let several = files.count > 1
      var stored = 0, inserted = 0, queued = false, failed = false
      for f in files where f.away || (f.preview?.count ?? 0) > 0 {
        let r = request(f, into: into)
        do {
          if f.away {
            try await queue(r)
            queued = true
          } else {
            let out = try await model.store.commitImport(r)
            stored += 1
            inserted += out.inserted
            if into == "new", let id = out.account?.id { into = id }
          }
          remove(f.id)
        } catch let e as APIError where e == .offline && model.store is ServerStore && (into != "new" || !several) {
          do { try await queue(r); queued = true; remove(f.id) } catch { update(f.id) { $0.error = error.localizedDescription }; failed = true }
        } catch {
          update(f.id) { $0.error = error.localizedDescription }
          failed = true
        }
      }
      busy = false
      if stored > 0, !queued {
        model.toast = Toast(text: inserted > 0 ? String(localized: "\(inserted) movimientos nuevos") : String(localized: "Ya estaban todos"))
      }
      if !failed { dismiss() } else if into != target { target = into } // the rest into the account the first one made
    }
  }

  func queue(_ r: ImportRequest) async throws {
    guard let s = model.store as? ServerStore else { throw APIError.offline }
    try await s.queue(.statement, fileName: r.fileName, data: r.data, fields: r.fields)
    model.toast = Toast(text: String(localized: "Sin conexión: se importará en cuanto vuelva"))
  }
}

/// A file of several: its name, and how its reading went.
private struct FileRow: View {
  let f: ImportSheet.Item
  let chosen: Bool
  var body: some View {
    HStack {
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: f.name).lineLimit(1)
        Group {
          if f.reading {
            Text("Leyendo…")
          } else if let e = f.error {
            Text(e).foregroundStyle(.red)
          } else if f.away {
            Text("Esperando conexión")
          } else if let p = f.preview, p.count > 0 {
            HStack(spacing: 4) {
              Text("\(p.count) movimientos")
              if p.duplicates > 0 {
                Text(verbatim: "·")
                Text("\(p.duplicates) ya estaban")
              }
            }
          } else {
            Text("No hay movimientos en el fichero")
          }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
      }
      Spacer()
      if chosen { Image(systemName: "checkmark").foregroundStyle(.tint) }
    }
    .contentShape(Rectangle())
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
