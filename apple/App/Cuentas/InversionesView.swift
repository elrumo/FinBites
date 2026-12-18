import FinanceCore
import FinanceData
import FinanceServer
import FinanceUI
import SwiftUI
import UniformTypeIdentifiers

/// Inversiones (inversiones.vue): every portfolio, what it holds and has paid, as the server works it out
/// (`GET /api/investments`). Trade Republic logs in through the server, a broker's PDFs (N26) are read by the
/// server's AI, and any other broker's positions are typed by hand (EquatePlus, a stock plan's RSUs, vested or not);
/// all need a server, and the app never keeps the session or the PIN. Read-only: no orders, ever.
struct InversionesView: View {
  var embedded = false
  @Environment(AppModel.self) private var model

  var body: some View {
    if embedded { content } else { NavigationStack { content } }
  }

  var content: some View {
    Group {
      if model.store is ServerStore {
        LiveJSON(path: "/api/investments") { j, reload in Loaded(j: j, reload: reload) }
      } else {
        NeedsServerView(what: String(localized: "Las inversiones las lee tu servidor"))
      }
    }
    .sectionTitle("Inversiones", subtitle: String(localized: "Tus carteras, lo que valen y lo que han dado"))
  }
}

private struct Loaded: View {
  let j: JSONValue
  let reload: () async -> Void
  @Environment(AppModel.self) private var model
  @State private var trLogin = false
  @State private var pdfImport = false
  @State private var handTyped: HandTyped?

  var addMenu: some View {
    Menu {
      if j["can"]?["traderepublic"]?.bool == true {
        Button("Conectar Trade Republic", systemImage: "link") { trLogin = true }
      }
      if j["can"]?["pdf"]?.bool == true {
        Button("Importar PDF del bróker", systemImage: "doc") { pdfImport = true }
      }
      Button("Añadir una posición a mano", systemImage: "square.and.pencil") { handTyped = HandTyped(holding: nil) }
      Button("Actualizar precios", systemImage: "arrow.clockwise") {
        Task { _ = try? await (model.store as? ServerStore)?.web("POST", "/api/investments/prices"); await reload() }
      }
    } label: { Label("Añadir", systemImage: "plus") }
  }

  var portfolios: [JSONValue] { j["portfolios"]?.array ?? [] }
  var trs: [JSONValue] { j["connections"]?.array ?? [] }
  var missing: [String] { (j["missing"]?.array ?? []).compactMap(\.string) }

  var body: some View {
    List {
      if portfolios.isEmpty {
        ContentUnavailableView {
          Label("Aún no hay carteras", systemImage: "chart.xyaxis.line")
        } description: {
          Text("Conecta Trade Republic, importa los PDF de N26 o añade a mano lo que tienes en EquatePlus o en un plan de acciones.")
        } actions: {
          Button("Añadir a mano") { handTyped = HandTyped(holding: nil) }
        }
      } else {
        Section { TotalsView(t: j["totals"]) }
      }
      ForEach(Array(portfolios.enumerated()), id: \.offset) { _, p in
        PortfolioSection(p: p) { handTyped = HandTyped(holding: $0) }
      }
      if !trs.isEmpty {
        Section("Trade Republic") {
          ForEach(Array(trs.enumerated()), id: \.offset) { _, c in TRRow(c: c) }
        }
      }
      if !missing.isEmpty {
        Text("Sin cambio a euros para \(missing.joined(separator: ", ")).").font(.footnote).foregroundStyle(.secondary)
      }
    }
    .refreshable { await reload() }
    #if os(macOS)
    // Over the list: the Mac's window keeps the same toolbar on every section.
    .safeAreaInset(edge: .top, spacing: 0) {
      HStack { Spacer(); addMenu.menuStyle(.borderlessButton).fixedSize() }.padding(.horizontal, 16).padding(.vertical, 8)
    }
    #else
    .toolbar { ToolbarItem(placement: .primaryAction) { addMenu } }
    #endif
    .sheet(isPresented: $trLogin, onDismiss: { Task { await reload() } }) { TradeRepublicLogin() }
    .sheet(isPresented: $pdfImport, onDismiss: { Task { await reload() } }) {
      BrokerImport(portfolios: portfolios.map { ($0["id"]?.string ?? "", $0["name"]?.string ?? "") })
    }
    .sheet(item: $handTyped, onDismiss: { Task { await reload() } }) {
      HoldingSheet(portfolios: portfolios.filter { $0["provider"]?.string == "manual" }.map { ($0["id"]?.string ?? "", $0["name"]?.string ?? "") }, holding: $0.holding)
    }
  }
}

/// The hand-typed position sheet's subject: a new one (nil) or that holding.
private struct HandTyped: Identifiable {
  let id = UUID()
  let holding: JSONValue?
}

private struct TRRow: View {
  let c: JSONValue
  var body: some View {
    let active = c["status"]?.string == "active"
    LabeledContent(c["institution"]?["name"]?.string ?? "Trade Republic") {
      Text(active ? String(localized: "Conectado") : String(localized: "Vuelve a entrar")).foregroundStyle(active ? .green : .orange)
    }
  }
}

private func euros(_ v: JSONValue?) -> Int { Int((v?.number ?? 0).rounded()) }

private struct TotalsView: View {
  let t: JSONValue?
  @ScaledMetric(relativeTo: .largeTitle) private var size = 38.0
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Valor de tus carteras").font(.subheadline).foregroundStyle(.secondary)
      MoneyText(minor: euros(t?["value"])).font(.system(size: size, weight: .bold))
      HStack(spacing: 24) {
        if t?["costKnown"]?.bool == true {
          VStack(alignment: .leading) {
            Text("Ganancia").font(.footnote).foregroundStyle(.secondary)
            MoneyText(minor: euros(t?["gain"]), signed: true).font(.headline).moneyTone(euros(t?["gain"]))
          }
        }
        VStack(alignment: .leading) {
          Text("Dividendos e intereses (12 meses)").font(.footnote).foregroundStyle(.secondary)
          MoneyText(minor: euros(t?["income12m"])).font(.headline)
        }
        if euros(t?["cash"]) != 0 {
          VStack(alignment: .leading) {
            Text("Efectivo").font(.footnote).foregroundStyle(.secondary)
            MoneyText(minor: euros(t?["cash"])).font(.headline)
          }
        }
        if euros(t?["unvested"]) != 0 {
          VStack(alignment: .leading) {
            Text("Sin consolidar").font(.footnote).foregroundStyle(.secondary)
            MoneyText(minor: euros(t?["unvested"])).font(.headline).foregroundStyle(.secondary)
          }
        }
      }
    }
    .padding(.vertical, 4)
  }
}

private struct PortfolioSection: View {
  let p: JSONValue
  /// A hand-typed holding tapped: its sheet.
  let edit: (JSONValue) -> Void
  @Environment(AppModel.self) private var model
  var body: some View {
    Section {
      // The portfolio's account: its movements and summary (AccountDetail).
      Button { model.openAccount = p["id"]?.string } label: { header.contentShape(.rect) }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Abre la cuenta: sus movimientos y su resumen"))
      ForEach(Array((p["holdings"]?.array ?? []).enumerated()), id: \.offset) { _, h in
        let link = NavigationLink { InversionView(id: h["id"]?.string ?? "") } label: { HoldingRow(h: h) }
        if h["source"]?.string == "manual" {
          let editButton = Button("Editar", systemImage: "pencil") { edit(h) }
            .accessibilityHint(Text("Cambia los títulos o la fecha de consolidación"))
          link.contextMenu { editButton }.swipeActions { editButton.tint(.accentColor) }
        } else {
          link
        }
      }
      if let c = p["cashAccount"], !c.isNull {
        LabeledContent(String(localized: "Efectivo en \(c["name"]?.string ?? "")")) { MoneyText(minor: euros(c["balance"])) }
      }
    }
  }

  var header: some View {
    FlexStack {
      VStack(alignment: .leading) {
        Text(p["name"]?.string ?? "").font(.headline)
        if let i = p["institution"]?["name"]?.string { Text(i).font(.footnote).foregroundStyle(.secondary) }
      }
      Spacer()
      VStack(alignment: .trailing) {
        MoneyText(minor: euros(p["value"])).font(.headline)
        if p["costKnown"]?.bool == true {
          MoneyText(minor: euros(p["gain"]), signed: true).font(.footnote).moneyTone(euros(p["gain"]))
        }
        if euros(p["unvested"]) != 0 {
          HStack(spacing: 4) {
            MoneyText(minor: euros(p["unvested"]))
            Text("sin consolidar")
          }
          .font(.footnote).foregroundStyle(.secondary)
        }
      }
    }
  }
}

struct HoldingRow: View {
  let h: JSONValue
  var body: some View {
    let unvested = h["unvested"]?.bool == true
    FlexStack {
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: h["name"]?.string ?? h["isin"]?.string ?? "").lineLimit(1)
        Text("\(esNumber(h["quantity"]?.number ?? 0, min: 0, max: 6)) títulos · \(h["isin"]?.string ?? "")").font(.caption).foregroundStyle(.secondary)
        if unvested, let v = h["vests"]?.string {
          Text("Consolidan el \(shortDay(v))").font(.caption).foregroundStyle(.orange)
        }
      }
      Spacer()
      MoneyText(minor: euros(h["eur"])).foregroundStyle(unvested ? .secondary : .primary)
    }
  }
}

/// A position at a broker with no connection (EquatePlus, Morgan Stanley's stock plan, or N26 without its PDFs),
/// typed by hand: the server finds the ISIN or ticker on Yahoo Finance, which prices it every day. With `holding`,
/// that position's units, cost or vesting day, or its removal (`/api/investments/holdings`).
private struct HoldingSheet: View {
  let portfolios: [(id: String, name: String)]
  let holding: JSONValue?
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var target = "new"
  @State private var name = ""
  @State private var security = ""
  @State private var quantity = ""
  @State private var avgCost = ""
  @State private var unvested = false
  @State private var vests = Date()
  @State private var error: String?
  @State private var busy = false

  var body: some View {
    NavigationStack {
      Form {
        if holding == nil {
          Section {
            Picker("A la cartera", selection: $target) {
              ForEach(portfolios, id: \.id) { Text(verbatim: $0.name).tag($0.id) }
              Text("Una cartera nueva").tag("new")
            }
            if target == "new" { TextField("Nombre", text: $name, prompt: Text(verbatim: "Morgan Stanley")) }
            TextField("ISIN o ticker", text: $security, prompt: Text(verbatim: "IE00B4L5Y983 · IBM"))
              .autocorrectionDisabled()
              #if os(iOS)
              .textInputAutocapitalization(.characters)
              #endif
          } footer: {
            Text("Para un bróker sin conexión, como EquatePlus o el plan de acciones de Morgan Stanley. Yahoo Finance le pone precio cada día.")
          }
        }
        Section {
          TextField("Títulos", text: $quantity)
            #if os(iOS)
            .keyboardType(.decimalPad)
            #endif
          TextField("Precio medio de compra", text: $avgCost, prompt: Text(holding?["currency"]?.string.map { String(localized: "Opcional, en \($0)") } ?? String(localized: "Opcional, en su moneda")))
            #if os(iOS)
            .keyboardType(.decimalPad)
            #endif
        }
        Section {
          Toggle("Aún sin consolidar (RSU)", isOn: $unvested)
          if unvested { DatePicker("Consolidan el", selection: $vests, displayedComponents: .date) }
        } footer: {
          Text("No cuentan en el valor hasta el día que consolidan.")
        }
        if holding != nil {
          Section { Button("Borrar", role: .destructive) { send("DELETE", nil) }.disabled(busy) }
        }
        if let error { Section { Text(error).foregroundStyle(.red) } }
      }
      .formStyle(.grouped)
      .navigationTitle(holding?["name"]?.string ?? String(localized: "Añadir una posición a mano"))
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) { Button("Guardar") { save() }.disabled(busy || quantity.isEmpty || (holding == nil && security.isEmpty)) }
      }
      .overlay { if busy { ProgressView() } }
      .onAppear(perform: fill)
    }
    .frame(minWidth: 380, minHeight: 420)
  }

  /// "10.5": no grouping, so the server reads it back.
  private func plain(_ v: Double) -> String { v.formatted(.number.grouping(.never).precision(.fractionLength(0...8)).locale(Locale(identifier: "en_US_POSIX"))) }

  func fill() {
    target = portfolios.first?.id ?? "new"
    guard let h = holding else { return }
    quantity = plain(h["quantity"]?.number ?? 0)
    if let c = h["avgCost"]?.number { avgCost = plain(c / pow(10, Double(exponent(h["currency"]?.string ?? "EUR")))) }
    if let v = h["vests"]?.string, let d = parseISODate(v + "T12:00:00.000Z") { unvested = true; vests = d }
  }

  func save() {
    let c = Calendar.current.dateComponents([.year, .month, .day], from: vests)
    let day = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    var body: [(String, JSONValue?)] = [("quantity", .string(quantity)), ("avgCost", .string(avgCost)), ("vests", unvested ? .string(day) : .null)]
    if holding == nil { body += [("account", .string(target)), ("name", .string(name)), ("security", .string(security))] }
    send(holding == nil ? "POST" : "PUT", .object(JSONObject(body)))
  }

  func send(_ method: String, _ json: JSONValue?) {
    guard let server = model.store as? ServerStore else { return }
    let path = holding?["id"]?.string.map { "/api/investments/holdings/\($0)" } ?? "/api/investments/holdings"
    busy = true
    Task {
      do {
        _ = try await server.web(method, path, json: json)
        model.toast = Toast(text: method == "DELETE" ? String(localized: "Posición borrada") : holding == nil ? String(localized: "Posición añadida") : String(localized: "Posición guardada"))
        dismiss()
      } catch {
        self.error = error.localizedDescription
      }
      busy = false
    }
  }
}

/// Trade Republic through the server (pytr): phone and PIN go to the server for this login only, then the approval
/// in Trade Republic's app or a code. Nothing is kept on the device.
private struct TradeRepublicLogin: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var phone = ""
  @State private var pin = ""
  @State private var code = ""
  @State private var waiting: Bool?
  @State private var error: String?
  @State private var busy = false

  var body: some View {
    NavigationStack {
      Form {
        if let authenticator = waiting {
          Section {
            if authenticator {
              TextField("Código", text: $code)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
            } else {
              Label("Aprueba el acceso en la app de Trade Republic.", systemImage: "iphone")
            }
          }
        } else {
          Section {
            TextField("Teléfono", text: $phone, prompt: Text(verbatim: "+34…"))
              #if os(iOS)
              .keyboardType(.phonePad)
              #endif
            SecureField("PIN", text: $pin)
          } footer: {
            Text("Solo lectura: tu servidor ve tu cartera y tus movimientos, nunca da órdenes. El PIN no se guarda.")
          }
        }
        if let error { Section { Text(error).foregroundStyle(.red) } }
      }
      .formStyle(.grouped)
      .navigationTitle("Trade Republic")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button(waiting == nil ? "Entrar" : "Hecho") { next() }.disabled(busy)
        }
      }
      .overlay { if busy { ProgressView() } }
    }
    .frame(minWidth: 380, minHeight: 320)
  }

  func next() {
    guard let server = model.store as? ServerStore else { return }
    busy = true
    Task {
      do {
        if waiting == nil {
          let j = try await server.web("POST", "/api/investments/traderepublic/login", json: ["phone": .string(phone), "pin": .string(pin)])
          pin = ""
          waiting = j["authenticator"]?.bool ?? false
          // Approval in the app: the server waits for it.
          if waiting == false { try await finish(server, code: nil) }
        } else {
          try await finish(server, code: code)
        }
      } catch {
        self.error = error.localizedDescription
      }
      busy = false
    }
  }

  func finish(_ server: ServerStore, code: String?) async throws {
    try await server.web("POST", "/api/investments/traderepublic/code", json: ["code": code.map(JSONValue.string) ?? .null])
    model.toast = Toast(text: String(localized: "Trade Republic conectado: tu cartera llega en un momento"))
    await model.store.refresh()
    dismiss()
  }
}

/// A broker's PDFs (N26's statements and trade confirmations, a stock plan's statements: EquatePlus, Morgan Stanley),
/// read by the server's AI and shown first (whose they are, what's vested and what isn't yet, what it cost); then saved
/// into a portfolio by the preview's sealed token, without reading them again.
struct BrokerImport: View {
  let portfolios: [(id: String, name: String)]
  /// Files already chosen (ImportSheet, for an investment account) and the portfolio they go into.
  var initial: [(String, String, String, Data)] = []
  var account: String?
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var picking = false
  /// The server didn't answer: importing queues these files (UploadQueue.swift).
  @State private var offline: [(String, String, String, Data)] = []
  @State private var preview: JSONValue?
  @State private var target = "new"
  @State private var name = ""
  @State private var error: String?
  @State private var busy = false

  var body: some View {
    NavigationStack {
      Form {
        if let p = preview {
          Section("Lo que hay en los PDF") {
            if let b = p["broker"]?.string { LabeledContent("Bróker", value: b) }
            if let d = p["statementDate"]?.string { LabeledContent("Posiciones a", value: shortDay(d)) }
            ForEach(Array((p["positions"]?.array ?? []).enumerated()), id: \.offset) { _, h in PreviewPosition(h: h) }
            LabeledContent("Movimientos", value: String(p["transactions"]?.array?.count ?? 0))
            if let d = p["duplicates"]?.number, d > 0 { Text("\(Int(d)) ya estaban: no se repiten.").foregroundStyle(.secondary) }
            ForEach((p["problems"]?.array ?? []).compactMap(\.string).prefix(6), id: \.self) { Text(verbatim: $0).font(.footnote) }
          }
        }
        if !offline.isEmpty {
          Section {
            Label("Sin conexión con tu servidor. Pulsa «Importar» y leerá los PDF en cuanto vuelva.", systemImage: "wifi.slash")
              .foregroundStyle(.secondary)
          }
        }
        if preview != nil || !offline.isEmpty {
          Section {
            Picker("Cartera", selection: $target) {
              Text("Una cartera nueva").tag("new")
              ForEach(portfolios, id: \.id) { Text($0.name).tag($0.id) }
            }
            if target == "new" { TextField("Nombre", text: $name) }
          }
        }
        if preview == nil && offline.isEmpty && !busy {
          Button("Elegir los PDF") { picking = true }
        }
        if let error { Section { Text(error).foregroundStyle(.red) } }
        PendingUploads()
      }
      .formStyle(.grouped)
      .navigationTitle("Importar PDF del bróker")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) { Button("Importar") { commit() }.disabled(busy || (preview == nil && offline.isEmpty)) }
      }
      .overlay { if busy { ProgressView("Leyendo los PDF…") } }
      .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
        guard case .success(let urls) = result else { return }
        let files = urls.compactMap { url -> (String, String, String, Data)? in
          let ok = url.startAccessingSecurityScopedResource()
          defer { if ok { url.stopAccessingSecurityScopedResource() } }
          return (try? Data(contentsOf: url)).map { ("file", url.lastPathComponent, "application/pdf", $0) }
        }
        read(files)
      }
      .onAppear {
        if let account { target = account }
        if initial.isEmpty { picking = true } else { read(initial) }
      }
    }
    .frame(minWidth: 400, minHeight: 420)
  }

  func read(_ files: [(String, String, String, Data)]) {
    guard let server = model.store as? ServerStore, !files.isEmpty else { return }
    busy = true
    Task {
      do {
        let p = try await server.web(upload: "/api/investments/import/preview", files: files)
        preview = p
        error = nil
        offline = []
        // The portfolio named as the documents' broker and plan, else like their broker, else a new one named after it.
        let full = p["broker"]?.string?.lowercased()
        let broker = (p["broker"]?.string ?? "N26").components(separatedBy: "·")[0].trimmingCharacters(in: .whitespaces).lowercased()
        target = account ?? portfolios.first { $0.name.lowercased() == full }?.id ?? portfolios.first { $0.name.lowercased().contains(broker) }?.id ?? "new"
        if name.isEmpty { name = p["broker"]?.string ?? "N26" }
      } catch let e as APIError where e == .offline {
        offline = files
        error = nil
      } catch { self.error = error.localizedDescription }
      busy = false
    }
  }

  func commit() {
    guard let server = model.store as? ServerStore else { return }
    if !offline.isEmpty {
      Task {
        do {
          for f in offline { try await server.queue(.broker, fileName: f.1, data: f.3, fields: [("account", target), ("name", name)]) }
          model.toast = Toast(text: String(localized: "Sin conexión: se importará en cuanto vuelva"))
          dismiss()
        } catch { self.error = error.localizedDescription }
      }
      return
    }
    guard let token = preview?["token"] else { return }
    busy = true
    Task {
      do {
        let j = try await server.web("POST", "/api/investments/import/commit", json: ["token": token, "account": .string(target), "name": .string(name)])
        model.toast = Toast(text: String(localized: "\(Int(j["inserted"]?.number ?? 0)) movimientos nuevos"))
        await model.store.refresh()
        dismiss()
      } catch {
        self.error = error.localizedDescription
      }
      busy = false
    }
  }
}

/// One position the PDFs list: its units, value and, for units still to vest, the day; else what it cost and made.
private struct PreviewPosition: View {
  let h: JSONValue
  var body: some View {
    let currency = h["currency"]?.string ?? "EUR"
    let quantity = h["quantity"]?.number ?? 0
    let value = h["value"]?.number.map { Int($0.rounded()) }
    FlexStack {
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: h["name"]?.string ?? h["isin"]?.string ?? "").lineLimit(1)
        Text("\(esNumber(quantity, min: 0, max: 6)) títulos · \(h["isin"]?.string ?? "")").font(.caption).foregroundStyle(.secondary)
        if let v = h["vests"]?.string {
          Text("Consolidan el \(shortDay(v))").font(.caption).foregroundStyle(.orange)
        } else if let c = h["avgCost"]?.number, let value {
          let cost = Int((quantity * c).rounded())
          Text("coste \(fmtMoney(cost, currency)) · \(fmtMoney(value - cost, currency, signed: true))").font(.caption).moneyTone(value - cost)
        }
      }
      Spacer()
      if let value { Text(fmtMoney(value, currency)).foregroundStyle(h["vests"]?.string == nil ? .primary : .secondary) }
    }
  }
}

#Preview("Inversiones") {
  InversionesView().environment(AppModel.preview())
}
