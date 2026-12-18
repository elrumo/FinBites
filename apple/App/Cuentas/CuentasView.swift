import FinanceCore
import FinanceData
import FinanceUI
import SwiftUI

/// Cuentas (cuentas.vue): net worth, the bank connections and their health, and every account by type. Server mode
/// asks the server for the euro rates and the connections each time it opens; the accounts themselves are the synced
/// copy, so the screen reads offline too.
struct CuentasView: View {
  var embedded = false
  @Environment(AppModel.self) private var model
  @Environment(\.openURL) private var openURL
  @State private var editing: Account?
  @State private var showArchived = false
  @State private var deleting: Account?

  var connections: [JSONValue] { model.bankLive?["connections"]?.array ?? [] }

  var body: some View {
    if embedded { content } else { NavigationStack { content } }
  }

  var content: some View {
    let accounts = model.store.accounts
    let archived = accounts.filter(\.archived).count
    let today = Date.now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
    let charges = accounts.compactMap { a in nextCharge(a, today: today).map { (card: a, next: $0) } }
    return Group {
      if accounts.isEmpty && connections.isEmpty {
        ContentUnavailableView {
          Label("Todo tu dinero, en un sitio", systemImage: "wallet.bifold")
        } description: {
          Text("Añade tus cuentas a mano o importa el extracto de tu banco (CSV o Norma 43). Con un servidor, también puedes conectar tu banco.")
        } actions: {
          Button("Añadir una cuenta") { model.adding = .account }.buttonStyle(.borderedProminent)
          Button("Importar extracto") { model.adding = .statement(account: nil) }
        }
      } else {
        #if os(macOS)
        board(accounts, archived: archived)
        #else
        List {
          Section { NetWorthHeader(worth: netWorth(accounts, model.rates)) }
          BackwardsImports()
          if !connections.isEmpty {
            Section("Bancos conectados") {
              ForEach(Array(connections.enumerated()), id: \.offset) { _, c in ConnectionRow(c: c) { model.act(on: $0, $1, open: openURL) } }
            }
          }
          ForEach(ACCOUNT_ORDER, id: \.self) { type in
            let list = accounts.filter { $0.type == type && (showArchived || !$0.archived) }
            if !list.isEmpty {
              Section(loc(type.label)) {
                ForEach(list) { a in
                  Button { model.openAccount = a.id } label: { AccountRow(a: a, notes: chargeNotes(a, charges, accounts)) }
                    .buttonStyle(.plain)
                    .contextMenu { menu(a) }
                    .swipeActions { if a.provider == "manual" { Button("Borrar", systemImage: "trash", role: .destructive) { deleting = a } } }
                }
              }
            }
          }
          if archived > 0 {
            Toggle("Mostrar archivadas (\(archived))", isOn: $showArchived)
          }
        }
        #endif
      }
    }
    .navigationTitle("Cuentas")
    .navigationSubtitle(String(localized: "Tus bancos, tarjetas e inversiones"))
    #if os(iOS)
    .toolbar { ToolbarItem(placement: .primaryAction) { AddMenu() } }  // the Mac's window has it (MacRootView)
    #endif
    .refreshable { await model.store.refresh(); await model.loadBankLive(); await model.loadBackwards() }
    .task { if model.due("bankLive") { await model.loadBankLive() } }
    .task(id: model.store.transactions.count) { await model.loadBackwards() }
    .sheet(item: $editing) { a in AccountEditor(account: a) }
    .confirmationDialog(Text("¿Borrar \(deleting?.shownName ?? "")?"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
      Button("Borrar la cuenta y sus movimientos", role: .destructive) {
        if let a = deleting { Task { await run { try await model.store.delete(account: a.id) } } }
      }
    } message: {
      Text("Se borran también todos sus movimientos. No se puede deshacer.")
    }
  }

  #if os(macOS)
  /// The Mac's page: net worth and its two halves as tiles, the bank connections, then a card for each kind of
  /// account with what they add up to, side by side where there's room.
  func board(_ accounts: [Account], archived: Int) -> some View {
    let worth = netWorth(accounts, model.rates)
    return ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        CardRow {
          Tile(title: "Patrimonio", icon: "chart.line.uptrend.xyaxis") { MoneyText(minor: worth.total) } detail: {
            if !worth.missing.isEmpty { Text("Sin cambio a euros para \(worth.missing.joined(separator: ", ")): no cuentan.") }
          }
          .span(2)
          Tile(title: "Tienes", icon: "arrow.down.left", tint: .green) { MoneyText(minor: worth.assets) }
          Tile(title: "Debes", icon: "arrow.up.right", tint: .red) { MoneyText(minor: -worth.debts) }
        }
        BackwardsImports().cardStyle()
        if !connections.isEmpty {
          VStack(alignment: .leading, spacing: 4) {
            Text("Bancos conectados").font(.headline).padding(.bottom, 6)
            ForEach(Array(connections.enumerated()), id: \.offset) { i, c in
              if i > 0 { Divider() }
              ConnectionRow(c: c) { model.act(on: $0, $1, open: openURL) }
            }
          }
          .cardStyle()
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 360), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
          ForEach(ACCOUNT_ORDER, id: \.self) { type in
            let list = accounts.filter { $0.type == type && (showArchived || !$0.archived) }
            if !list.isEmpty {
              VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                  Text(loc(type.label)).font(.headline)
                  Spacer(minLength: 8)
                  if list.count > 1 { MoneyText(minor: netWorth(list, model.rates).total).font(.subheadline).foregroundStyle(.secondary) }
                }
                .padding(.bottom, 8)
                ForEach(list) { a in
                  if a.id != list.first?.id { Divider().padding(.leading, 44) }
                  Button { model.openAccount = a.id } label: { AccountRow(a: a).padding(.vertical, 8) }
                    .buttonStyle(.plain)
                    .contextMenu { menu(a) }
                }
              }
              .cardStyle()
            }
          }
        }
        if archived > 0 {
          Toggle("Mostrar archivadas (\(archived))", isOn: $showArchived).toggleStyle(.switch).padding(.horizontal, 4)
        }
      }
      .padding()
      .pageColumn("cuentas")
    }
    .canvasBackground()
  }
  #endif

  @ViewBuilder func menu(_ a: Account) -> some View {
    Button("Editar", systemImage: "pencil") { editing = a }
    Button("Importar extracto", systemImage: "square.and.arrow.down") { model.adding = .statement(account: a.id) }
    Button(a.hidden ? "Mostrar en movimientos" : "Ocultar en movimientos", systemImage: a.hidden ? "eye" : "eye.slash") {
      Task { await run { _ = try await model.store.save(account: ["hidden": .bool(!a.hidden)], id: a.id) } }
    }
    Button(a.archived ? "Desarchivar" : "Archivar", systemImage: "archivebox") {
      Task { await run { _ = try await model.store.save(account: ["archived": .bool(!a.archived)], id: a.id) } }
    }
    if a.provider == "manual" {
      Divider()
      Button("Borrar", systemImage: "trash", role: .destructive) { deleting = a }
    }
  }

  func run(_ op: () async throws -> Void) async {
    do { try await op() } catch { model.toast = Toast(text: error.localizedDescription, isError: true) }
  }

  /// Each card's next charge (nextCharge), as cuentas.vue says it: on the card, and on the account it'll come out of.
  func chargeNotes(_ a: Account, _ charges: [(card: Account, next: NextCharge)], _ accounts: [Account]) -> [String] {
    var out: [String] = []
    if let c = charges.first(where: { $0.card.id == a.id })?.next {
      let from = accounts.first { $0.id == c.from }?.shownName ?? String(localized: "otra cuenta")
      out.append(String(localized: "Próximo cargo ≈ \(fmtMoney(c.amount, c.currency)) hacia el \(dayMonth(c.date)) en \(from)"))
    }
    for (card, c) in charges where c.from == a.id {
      out.append(String(localized: "Cargo previsto de \(card.shownName) ≈ \(fmtMoney(-c.amount, c.currency)) hacia el \(dayMonth(c.date))"))
    }
    return out
  }
}

extension AppModel {
  /// The server's euro rates for the accounts in other currencies.
  var rates: [String: Double] {
    Dictionary(uniqueKeysWithValues: (bankLive?["rates"]?.object ?? JSONObject()).compactMap { k, v in v.number.map { (k, $0) } })
  }

  /// A connection's button: renew the permission at the bank, read it now, or let it go.
  func act(on id: String, _ action: ConnectionRow.Action, open: OpenURLAction) {
    guard let server = store as? ServerStore else { return }
    Task {
      await run {
        switch action {
        case .renew:
          if let url = try await server.web("POST", "/api/banking/connections/\(id)/reauth")["url"]?.string.flatMap(URL.init) { open(url) }
        case .refresh:
          try await server.web("POST", "/api/banking/connections/\(id)/refresh")
          toast = Toast(text: String(localized: "Banco leído"))
        case .remove(let keep):
          try await server.web("DELETE", "/api/banking/connections/\(id)\(keep ? "?keep=1" : "")")
        }
        await store.refresh()
        await loadBankLive()
      }
    }
  }
}

/// Patrimonio, and what makes it: Tienes and Debes.
private struct NetWorthHeader: View {
  let worth: NetWorth
  @ScaledMetric(relativeTo: .largeTitle) private var size = 38.0

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text("Patrimonio").font(.subheadline).foregroundStyle(.secondary)
        MoneyText(minor: worth.total).font(.system(size: size, weight: .bold))
      }
      HStack(spacing: 24) {
        VStack(alignment: .leading) {
          Text("Tienes").font(.footnote).foregroundStyle(.secondary)
          MoneyText(minor: worth.assets).font(.headline)
        }
        VStack(alignment: .leading) {
          Text("Debes").font(.footnote).foregroundStyle(.secondary)
          MoneyText(minor: -worth.debts).font(.headline)
        }
      }
      if !worth.missing.isEmpty {
        Label("Sin cambio a euros para \(worth.missing.joined(separator: ", ")): no cuentan.", systemImage: "info.circle")
          .font(.footnote).foregroundStyle(.secondary)
      }
    }
    .padding(.vertical, 4)
  }
}

struct AccountRow: View {
  let a: Account
  /// Lines under its name with amounts in them (Cuentas: a card's next charge).
  var notes: [String] = []

  var detail: String {
    var parts: [String] = []
    if let i = a.institution?.name { parts.append(i) }
    if let m = a.mask, !m.isEmpty { parts.append("•• \(m)") }
    if a.archived { parts.append(String(localized: "archivada")) }
    return parts.joined(separator: " · ")
  }

  var body: some View {
    FlexStack {
      HStack(spacing: 12) {
        IconBadge(lucide: a.type.icon)
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 4) {
            Text(a.shownName).font(.body.weight(.medium))
            if a.hidden { Image(systemName: "eye.slash").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Oculta en movimientos") }
          }
          if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(.secondary) }
          ForEach(notes, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary).privateAmount() }
        }
      }
      Spacer(minLength: 8)
      VStack(alignment: .trailing, spacing: 2) {
        let balances = balancesOf(a)
        if balances.isEmpty {
          Text(verbatim: "—").foregroundStyle(.secondary)
        }
        ForEach(balances, id: \.currency) { b in MoneyText(minor: b.amount, currency: b.currency).font(.body.weight(.semibold)) }
        if a.inNetWorth == false { Text("Fuera del patrimonio").font(.caption).foregroundStyle(.secondary) }
      }
    }
    .contentShape(.rect)
  }
}

/// A bank connection and how it's doing (cuentas.vue › health).
struct ConnectionRow: View {
  enum Action { case renew, refresh, remove(keep: Bool) }
  let c: JSONValue
  let act: (String, Action) -> Void

  var daysLeft: Int? {
    guard let until = c["validUntil"]?.string.flatMap(parseISODate) else { return nil }
    return Int((until.timeIntervalSinceNow / 86_400).rounded(.down))
  }

  var health: (String, Color) {
    switch c["status"]?.string {
    case "expired": (String(localized: "Permiso caducado"), .red)
    case "error": (String(localized: "Error al leer"), .orange)
    default:
      if c["lastSyncAt"]?.string == nil { (String(localized: "Leyendo…"), .blue) }
      else if let d = daysLeft, d <= 7 { (String(localized: "Caduca en \(max(d, 0)) d"), .orange) }
      else { (String(localized: "Al día"), .green) }
    }
  }

  var body: some View {
    let id = c["id"]?.string ?? ""
    let (label, tint) = health
    HStack(spacing: 12) {
      IconBadge(lucide: "landmark")
      VStack(alignment: .leading, spacing: 2) {
        Text(c["institution"]?["name"]?.string ?? String(localized: "Banco")).font(.body.weight(.medium))
        HStack(spacing: 6) {
          Text(label).foregroundStyle(tint)
          if let last = c["lastSyncAt"]?.string.flatMap(parseISODate) {
            Text(verbatim: "·")
            Text("leído \(last.formatted(.relative(presentation: .named)))")
          }
        }
        .font(.footnote).foregroundStyle(.secondary)
        if let e = c["lastError"]?.string, !e.isEmpty, c["status"]?.string == "error" {
          Text(e).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
      }
      Spacer()
      if c["status"]?.string == "expired" || (daysLeft ?? 99) <= 7 {
        Button("Renovar") { act(id, .renew) }.buttonStyle(.bordered)
      }
      Menu {
        Button("Leer ahora", systemImage: "arrow.clockwise") { act(id, .refresh) }
        Button("Renovar el permiso", systemImage: "key") { act(id, .renew) }
        Divider()
        Button("Desconectar y guardar las cuentas", systemImage: "link") { act(id, .remove(keep: true)) }
        Button("Desconectar y borrar sus cuentas", systemImage: "trash", role: .destructive) { act(id, .remove(keep: false)) }
      } label: {
        Label("Opciones", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
      }
      .menuIndicator(.hidden)
    }
  }
}

/// A new manual account, or an edit: name, type, currency and balance (a bank's account keeps the bank's name and
/// balance, but its type is the user's to correct), and whether it counts.
struct AccountEditor: View {
  let account: Account?
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @State private var customName = ""
  @State private var type = AccountType.checking
  @State private var currency = "EUR"
  @State private var balance = ""
  @State private var inNetWorth = true
  @State private var error: String?
  @State private var saving = false

  var manual: Bool { account?.provider ?? "manual" == "manual" }

  var body: some View {
    NavigationStack {
      Form {
        if manual {
          Section {
            TextField("Nombre", text: $name)
            typePicker
            LabeledContent("Divisa") { TextField("Divisa", text: $currency).multilineTextAlignment(.trailing) }
              .autocorrectionDisabled()
              #if os(iOS)
              .textInputAutocapitalization(.characters)
              #endif
            LabeledContent("Saldo") { TextField("Saldo", text: $balance, prompt: Text(verbatim: "1.234,56")).multilineTextAlignment(.trailing) }
              #if os(iOS)
              .keyboardType(.numbersAndPunctuation)
              #endif
          } footer: {
            Text("Lo que debes (una tarjeta, un préstamo) va en negativo.")
          }
        } else if let a = account {
          Section {
            LabeledContent("Banco", value: a.institution?.name ?? a.provider)
            TextField("Nombre que ves", text: $customName, prompt: Text(a.name))
            typePicker
          } footer: {
            if type != a.type && owes(type) {
              Text("Su saldo pasa a ser lo que debes, en negativo.")
            } else {
              Text("El nombre y el saldo de una cuenta conectada los da el banco.")
            }
          }
        }
        Section {
          Toggle("Cuenta en el patrimonio", isOn: $inNetWorth)
        }
        if let error { Section { Text(error).foregroundStyle(.red) } }
      }
      .formStyle(.grouped)
      .navigationTitle(account == nil ? "Nueva cuenta" : "Editar cuenta")
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) { Button("Guardar") { save() }.disabled(saving || (manual && name.trimmingCharacters(in: .whitespaces).isEmpty)) }
      }
      .onAppear {
        guard let a = account else { return }
        name = a.name; customName = a.customName ?? ""; type = a.type; currency = a.currency; inNetWorth = a.inNetWorth
        balance = a.balance.map { esNumber(fromMinor($0, a.currency), min: 0, max: exponent(a.currency)) } ?? ""
      }
    }
    .frame(minWidth: 380, minHeight: 360)
  }

  var typePicker: some View {
    Picker("Tipo de cuenta", selection: $type) {
      ForEach(AccountType.allCases, id: \.self) { Label(loc($0.label), systemImage: LucideSymbols.symbol($0.icon)).tag($0) }
    }
  }

  func save() {
    var body = JSONObject()
    if manual {
      body["name"] = .string(name)
      body["type"] = .string(type.rawValue)
      body["currency"] = .string(currency.trimmingCharacters(in: .whitespaces).uppercased())
      let typed = balance.trimmingCharacters(in: .whitespaces)
      if typed.isEmpty {
        body["balance"] = .null
      } else {
        let minor = typedAmount(typed, currency.uppercased())
        guard let v = safeInt(minor) else { error = String(localized: "Saldo no válido"); return }
        body["balance"] = JSONValue(v)
      }
    } else {
      body["customName"] = .string(customName)
      body["type"] = .string(type.rawValue)
    }
    body["inNetWorth"] = .bool(inNetWorth)
    saving = true
    Task {
      do {
        _ = try await model.store.save(account: .object(body), id: account?.id)
        dismiss()
      } catch {
        self.error = error.localizedDescription
      }
      saving = false
    }
  }
}

/// "Conectar un banco": the server's list of banks for a country, then the bank's own login in the browser. The
/// permission is read-only (Enable Banking): FinBites can read balances and movements, never move money.
struct BankPicker: View {
  let open: (URL) -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var country = "ES"
  @State private var banks: [JSONValue] = []
  @State private var query = ""
  @State private var error: String?

  var shown: [JSONValue] {
    let q = jsFold(query)
    return q.isEmpty ? banks : banks.filter { jsFold($0["name"]?.string ?? "").contains(q) }
  }

  var body: some View {
    NavigationStack {
      List {
        Section {
          Picker("País", selection: $country) {
            ForEach(["ES", "PT", "FR", "DE", "IT", "NL", "BE", "IE", "AT", "FI"], id: \.self) { c in
              Text(Locale.current.localizedString(forRegionCode: c) ?? c).tag(c)
            }
          }
        } footer: {
          Text("Solo lectura: FinBites ve saldos y movimientos, nunca mueve dinero. El permiso dura unos meses y se renueva desde Cuentas.")
        }
        if let error { Text(error).foregroundStyle(.red) }
        ForEach(Array(shown.enumerated()), id: \.offset) { _, b in
          Button(b["name"]?.string ?? "") { connect(b) }
        }
      }
      .searchable(text: $query, prompt: Text("Busca tu banco"))
      .navigationTitle("Conectar un banco")
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } } }
      .task(id: country) {
        guard let server = model.store as? ServerStore else { return }
        do { banks = try await server.web("GET", "/api/banking/institutions?country=\(country)").array ?? []; error = nil } catch { self.error = error.localizedDescription }
      }
    }
    .frame(minWidth: 380, minHeight: 480)
  }

  func connect(_ bank: JSONValue) {
    guard let server = model.store as? ServerStore else { return }
    Task {
      do {
        let j = try await server.web("POST", "/api/banking/connect", json: ["name": bank["name"] ?? .null, "country": .string(country)])
        if let url = j["url"]?.string.flatMap(URL.init) { dismiss(); open(url) }
      } catch {
        self.error = error.localizedDescription
      }
    }
  }
}

#Preview("Cuentas") {
  let model = AppModel.preview()
  CuentasView().environment(model)
}
