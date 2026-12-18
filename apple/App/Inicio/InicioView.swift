import FinanceCore
import FinanceData
import FinanceUI
import SwiftUI

/// Inicio (index.vue, HomeDashboard.vue): «¿cómo voy?» in one screen, each card leading to its section. A card with
/// nothing to say isn't shown. With a server, Este mes, Para revisar and Próximos pagos come from its analysis of this
/// month (`/api/analysis`); on the device, Este mes and the movements without a category are worked out here.
struct InicioView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.isCompact) private var compact
  @Environment(\.openURL) private var openURL
  @State private var showRecurring = false
  /// The content column's width: from 900 points, summary tiles over two columns of cards.
  @State private var width: CGFloat = 0
  @State private var subscription: SubscriptionDraft?

  static var thisMonth: String { String(isoString(.now).prefix(7)) }
  var server: ServerStore? { model.store as? ServerStore }
  /// The server's analysis of this month (kept in AppModel between visits).
  var analysis: JSONValue? { server == nil ? nil : model.monthAnalysis.flatMap { $0.period == Self.thisMonth ? $0.value : nil } }
  var connections: [JSONValue] { model.bankLive?["connections"]?.array ?? [] }
  /// The device's own reckoning, when there's no server (kept by AppModel until the movements change).
  var local: LocalMonth? { server == nil ? model.localMonth(today: String(isoString(.now).prefix(10))) : nil }

  var body: some View {
    @Bindable var model = model
    TabStack(tab: .inicio) {
      ScrollView {
        Group {
          if model.store.accounts.isEmpty && model.store.payslips.isEmpty && connections.isEmpty {
            Welcome()
          } else if compact {
            VStack(spacing: 16) { worth; month; review; upcoming; latest; accounts; pay; renta; ask }
          } else if width >= 900 {
            // Wide (the Mac, an iPad across): how it's going in four tiles of one height, then what to look at.
            VStack(spacing: 16) {
              CardRow {
                worthTile
                monthTile
                payTile
                rentaTile
              }
              CardRow(equalHeights: false) {
                VStack(spacing: 16) { review; latest }.span(3)
                VStack(spacing: 16) { upcoming; accounts }.span(2)
              }
              ask
            }
          } else {
            VStack(spacing: 16) {
              HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 16) { worth; review; latest; pay }
                VStack(spacing: 16) { month; upcoming; accounts; renta }
              }
              ask
            }
          }
        }
        .padding()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .pageColumn("inicio", ideal: 1240)
      }
      .background(Color.canvas)
      .navigationTitle("Inicio")
      .navigationSubtitle(String(localized: "Cómo va tu dinero hoy"))
      #if os(iOS)
      // The Mac's window has these once for every section (MacRootView).
      .toolbar {
        if compact { ToolbarItem(placement: .topBarLeading) { AccountButton() } }
        if model.isDemo { ToolbarItem(placement: .navigation) { DemoMenu() } }
        ToolbarItem(placement: .primaryAction) {
          Toggle(isOn: $model.hideAmounts) { Label("Ocultar cifras", systemImage: model.hideAmounts ? "eye.slash" : "eye") }
            .help("Ocultar cifras")
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) { AddMenu() }
      }
      #endif
      .refreshable {
        await model.store.refresh()
        await model.loadBankLive()
        await loadAnalysis()
      }
      .task(id: server != nil) {
        if model.due("analysis") { await loadAnalysis() }
        if model.due("profiles") { await model.loadProfiles() }
      }
      .navigationDestination(isPresented: $showRecurring) { RecurringView() }
      .sheet(item: $subscription) { SubscriptionEditor(d: $0) { await loadAnalysis() } }
      .onChange(of: model.recurringChanges) { Task { await loadAnalysis() } }
    }
  }

  func loadAnalysis() async {
    guard let server else { return }
    if let a = try? await server.web("GET", "/api/analysis?period=\(Self.thisMonth)"),
       model.monthAnalysis?.period != Self.thisMonth || model.monthAnalysis?.value != a {
      model.monthAnalysis = (Self.thisMonth, a)
    }
  }

  /// Movimientos, on everything or on what has no category.
  func movements(uncategorised: Bool = false) {
    model.txnCategory = uncategorised ? "" : "*"
    model.tab = .movimientos
  }

  // MARK: 1. Patrimonio

  @ViewBuilder var worth: some View {
    let all = model.store.accounts
    if all.isEmpty {
      HomeCard(title: String(localized: "Añade tus cuentas")) {
        Text("Con tus movimientos, FinBites te enseña en qué se va cada mes, tus pagos periódicos y si tu nómina llega entera.")
          .font(.subheadline).foregroundStyle(.secondary)
        AddButtons()
      }
    } else {
      let w = netWorth(all, model.rates)
      let open = all.filter { !$0.archived }.count
      HomeCard(title: String(localized: "Patrimonio"), link: ("\(open) cuentas", { model.tab = .cuentas })) {
        BigMoney(minor: w.total)
        HStack(spacing: 24) {
          Figure(title: "Tienes", minor: w.assets)
          Figure(title: "Debes", minor: -w.debts)
        }
      }
    }
  }

  // MARK: 2. Este mes

  /// This month's money in and out, the usual month's spending and when the payslip should come, if there's any.
  var monthFigures: (income: Int, spending: Int, usual: Int?, payday: String?)? {
    let figures: (income: Int, spending: Int, usual: Int?, payday: String?)? = if let a = analysis {
      (Int(a["summary"]?["income"]?.number ?? 0), Int(a["summary"]?["spending"]?.number ?? 0),
       a["base"]?["spending"]?.number.map { Int($0) }, a["pay"]?["next"]?.string)
    } else if let l = local, l.any {
      (l.income, l.spending, l.usual, nil)
    } else { nil }
    guard let f = figures, f.income != 0 || f.spending != 0 || f.usual != nil else { return nil }
    return f
  }

  @ViewBuilder var month: some View {
    if let f = monthFigures {
      HomeCard(title: String(localized: "Este mes"), subtitle: monthTitle(Self.thisMonth).capitalizedFirst,
               link: server == nil ? nil : (LocalizedStringKey("Ver análisis"), { model.tab = .analisis })) {
        HStack(alignment: .top) {
          Figure(title: "Entradas", minor: f.income).foregroundStyle(.green)
          Spacer()
          Figure(title: "Gastos", minor: f.spending)
          Spacer()
          Figure(title: "Te queda", minor: f.income - f.spending, signed: true)
        }
        if let usual = f.usual, usual > 0 {
          VStack(alignment: .leading, spacing: 6) {
            ProgressView(value: Double(min(f.spending, usual)), total: Double(usual))
              .tint(f.spending > usual ? .orange : .accentColor)
              .accessibilityHidden(true)
            Text("Llevas \(fmtMoney(f.spending)) de unos \(fmtMoney(usual)) al mes").font(.footnote).foregroundStyle(.secondary).privateAmount()
          }
        }
        if let day = f.payday {
          Label("Tu nómina debería llegar hacia el \(shortDay(day))", systemImage: "calendar.badge.clock")
            .font(.footnote).foregroundStyle(.secondary)
        }
      }
    }
  }

  // MARK: Wide: the four tiles

  @ViewBuilder var worthTile: some View {
    let all = model.store.accounts
    if all.isEmpty {
      worth
    } else {
      let w = netWorth(all, model.rates)
      let open = all.filter { !$0.archived }.count
      Tile(title: "Patrimonio", icon: "wallet.bifold", action: { model.tab = .cuentas }) {
        MoneyText(minor: w.total)
      } detail: {
        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 4) { Text("Tienes"); MoneyText(minor: w.assets).foregroundStyle(.primary) }
          if w.debts != 0 { HStack(spacing: 4) { Text("Debes"); MoneyText(minor: -w.debts).foregroundStyle(.primary) } }
          Text("\(open) cuentas")
        }
      }
    }
  }

  @ViewBuilder var monthTile: some View {
    if let f = monthFigures {
      let left = f.income - f.spending
      Tile(title: "Este mes", icon: "calendar", action: server == nil ? nil : { model.tab = .analisis }) {
        MoneyText(minor: left, signed: true).moneyTone(left)
      } detail: {
        VStack(alignment: .leading, spacing: 6) {
          HStack(spacing: 10) {
            HStack(spacing: 4) { Image(systemName: "arrow.down.left").foregroundStyle(.green); MoneyText(minor: f.income).foregroundStyle(.primary) }
            HStack(spacing: 4) { Image(systemName: "arrow.up.right"); MoneyText(minor: f.spending).foregroundStyle(.primary) }
          }
          .fixedSize()
          .accessibilityElement(children: .combine)
          if let usual = f.usual, usual > 0 {
            ProgressView(value: Double(min(f.spending, usual)), total: Double(usual))
              .tint(f.spending > usual ? .orange : .accentColor).accessibilityHidden(true)
            Text("Llevas \(fmtMoney(f.spending)) de unos \(fmtMoney(usual)) al mes").privateAmount()
          }
          if let day = f.payday { Text("Tu nómina debería llegar hacia el \(shortDay(day))") }
        }
      }
    }
  }

  @ViewBuilder var payTile: some View {
    if let p = stableSorted(model.store.payslips, by: byPeriod).last {
      Tile(title: "Tu sueldo", icon: "banknote", tint: .green, action: { model.tab = .sueldo }) {
        AmountText(p.net)
      } detail: {
        VStack(alignment: .leading, spacing: 3) {
          Text("de \(eur(p.gross)) brutos").privateAmount()
          Text(verbatim: String(localized: "Última nómina") + " · " + periodName(p))
          if let y = model.summary(p.year) {
            Text("En \(String(y.year)): \(eur(y.net)) netos, te quedas el \(pct(y.gross != 0 ? y.net / y.gross * 100 : 0)).").privateAmount()
          }
        }
      }
    } else {
      pay
    }
  }

  @ViewBuilder var rentaTile: some View {
    if let a = model.current {
      let good = a.estimate.refund >= 0
      Tile(title: "Tu renta \(String(a.year))", icon: "building.columns", tint: good ? .green : .red, action: { model.tab = .renta }) {
        AmountText(abs(a.estimate.refund)).foregroundStyle(good ? .green : .red)
      } detail: {
        VStack(alignment: .leading, spacing: 3) {
          Text(good ? "A devolver" : "A pagar").foregroundStyle(.primary)
          Text("Estimada con tus nóminas")
        }
      }
    }
  }

  // MARK: 3. Para revisar

  @ViewBuilder var review: some View {
    let problems = connections.filter { c in
      let days = c["validUntil"]?.string.flatMap(parseISODate).map { Int(($0.timeIntervalSinceNow / 86_400).rounded(.down)) }
      return ["expired", "error"].contains(c["status"]?.string) || (days ?? 99) <= 7
    }
    let items = reviewItems
    if !problems.isEmpty || !items.isEmpty {
      HomeCard(title: String(localized: "Para revisar")) {
        ForEach(Array(problems.enumerated()), id: \.offset) { _, c in
          ConnectionRow(c: c) { model.act(on: $0, $1, open: openURL) }
        }
        ForEach(items, id: \.text) { item in
          FlexStack {
            Label { Text(item.text).font(.subheadline) } icon: { Image(systemName: item.icon).foregroundStyle(item.tint) }
            Spacer(minLength: 8)
            Button(item.button, action: item.action).buttonStyle(.bordered).controlSize(.small)
          }
        }
      }
    }
  }

  struct ReviewItem {
    let text: String, icon: String, tint: Color, button: LocalizedStringKey, action: () -> Void
  }

  var reviewItems: [ReviewItem] {
    var out: [ReviewItem] = []
    let toCheck = model.store.payslips.filter { $0.status != .ok }.count
    if toCheck > 0 {
      out.append(ReviewItem(text: String(localized: "\(toCheck) nóminas no cuadran: revisa sus conceptos."), icon: "exclamationmark.triangle", tint: .orange,
                            button: "Ver") { model.tab = .nominas })
    }
    let uncategorised = analysis.map { Int($0["uncategorised"]?.number ?? 0) } ?? local?.uncategorised ?? 0
    if uncategorised > 0 {
      out.append(ReviewItem(text: String(localized: "\(uncategorised) gastos sin categoría"), icon: "circle.dashed", tint: .secondary,
                            button: "Clasificar") { movements(uncategorised: true) })
    }
    guard let a = analysis else { return out }
    // The latest payslip that's due, as Análisis tells it.
    if let m = a["pay"]?["matches"]?.array?.first(where: { $0["status"]?.string != "waiting" }), let status = m["status"]?.string, status != "ok" {
      let period = monthTitle("\(Int(m["year"]?.number ?? 0))-\(String(format: "%02d", Int(m["month"]?.number ?? 0)))")
      out.append(ReviewItem(text: status == "missing" ? String(localized: "No encuentro el ingreso de la nómina de \(period).")
                              : String(localized: "La nómina de \(period) no cuadra con lo que te ingresaron."),
                            icon: "scale.3d", tint: .orange, button: "Ver") { model.tab = .analisis })
    }
    if !(a["pay"]?["salaryLike"]?.array ?? []).isEmpty {
      out.append(ReviewItem(text: String(localized: "Hay cobros que parecen nóminas sin su PDF: súbelas para cuadrarlas."), icon: "doc.badge.plus", tint: .accentColor,
                            button: "Subir nóminas") { model.uploads.showSheet = true })
    }
    for r in (a["recurring"]?.array ?? []).filter({ ($0["change"]?["to"]?.number ?? 0) > ($0["change"]?["from"]?.number ?? 0) }).prefix(2) {
      let from = fmtMoney(Int(r["change"]?["from"]?.number ?? 0)), to = fmtMoney(Int(r["change"]?["to"]?.number ?? 0))
      out.append(ReviewItem(text: String(localized: "\(r["payee"]?.string ?? "") ha subido de \(from) a \(to)."), icon: "arrow.up.right", tint: .orange,
                            button: "Ver") { model.tab = .analisis })
    }
    return out
  }

  // MARK: 4. Próximos pagos

  @ViewBuilder var upcoming: some View {
    let today = String(isoString(.now).prefix(10))
    let limit = String(isoString(.now.addingTimeInterval(30 * 86_400)).prefix(10))
    let all = analysis?["recurring"]?.array ?? []
    let soon = all.filter { ($0["next"]?.string ?? "") >= today && ($0["next"]?.string ?? "") <= limit }
      .sorted { ($0["next"]?.string ?? "") < ($1["next"]?.string ?? "") }
    if !soon.isEmpty {
      let monthly = all.reduce(0) { $0 + Int($1["monthly"]?.number ?? 0) }
      HomeCard(title: String(localized: "Próximos pagos"), link: ("Ver todos", { showRecurring = true })) {
        // Each opens its payee's page, or the editor of one the user added.
        ForEach(Array(soon.prefix(5).enumerated()), id: \.offset) { _, r in
          let key = r["key"]?.string ?? ""
          RecurringLink(key: key, edit: { _ in subscription = SubscriptionDraft(r) }) {
            FlexStack {
              HStack(spacing: 12) {
                PayeeAvatar(key: key, icon: model.category(r["category"]?.string)?.icon ?? "repeat", domain: r["domain"]?.string)
                VStack(alignment: .leading, spacing: 2) {
                  Text(verbatim: model.payeeName(key: key, r["payee"]?.string ?? "")).font(.body.weight(.medium)).lineLimit(1)
                  Text(when(r["next"]?.string ?? "", today: today)).font(.footnote).foregroundStyle(.secondary)
                }
              }
              Spacer(minLength: 8)
              MoneyText(minor: Int(r["amount"]?.number ?? 0)).font(.body.weight(.semibold))
            }
            .contentShape(.rect)
          }
        }
        Text("\(fmtMoney(monthly)) al mes en pagos periódicos").font(.footnote).foregroundStyle(.secondary).privateAmount()
      }
    }
  }


  // MARK: 5. Últimos movimientos

  @ViewBuilder var latest: some View {
    let ts = model.countedTransactions.prefix(width >= 900 ? 8 : 6)
    if !ts.isEmpty {
      let names = Dictionary(model.store.accounts.map { ($0.id, $0.shownName) }) { a, _ in a }
      HomeCard(title: String(localized: "Últimos movimientos"), link: ("Ver todos", { movements() })) {
        #if os(macOS)
        // Each opens Movimientos with it selected, its page beside the list.
        ForEach(Array(ts)) { t in
          Button { model.focusTxn = t.id; movements() } label: { TxnRow(t: t, account: names[t.account]) }
            .buttonStyle(.plain)
        }
        #else
        ForEach(Array(ts)) { t in TxnRow(t: t, account: names[t.account]) }
        #endif
      }
    }
  }

  // MARK: 6. Cuentas

  @ViewBuilder var accounts: some View {
    let rates = model.rates
    let list = model.store.accounts.filter { !$0.archived }
      .sorted { abs(accountInEuros($0, rates).eur) > abs(accountInEuros($1, rates).eur) }
    if !list.isEmpty {
      HomeCard(title: String(localized: "Cuentas"), link: ("Ver todas", { model.tab = .cuentas })) {
        ForEach(list.prefix(6)) { a in
          Button { model.openAccount = a.id } label: { AccountRow(a: a) }.buttonStyle(.plain)
        }
      }
    }
  }

  // MARK: 7. Tu sueldo

  @ViewBuilder var pay: some View {
    if let p = stableSorted(model.store.payslips, by: byPeriod).last {
      HomeCard(title: String(localized: "Tu sueldo"), subtitle: String(localized: "Última nómina") + " · " + periodName(p),
               link: ("Ver sueldo", { model.tab = .sueldo })) {
        VStack(alignment: .leading, spacing: 2) {
          AmountText(p.net).font(.title.bold())
          Text("de \(eur(p.gross)) brutos").font(.subheadline).foregroundStyle(.secondary).privateAmount()
        }
        if let y = model.summary(p.year) {
          Text("En \(String(y.year)): \(eur(y.net)) netos, te quedas el \(pct(y.gross != 0 ? y.net / y.gross * 100 : 0)).")
            .font(.footnote).foregroundStyle(.secondary).privateAmount()
        }
      }
    } else {
      HomeCard(title: String(localized: "Tu sueldo")) {
        Text("Sube tus nóminas y FinBites te enseña tu sueldo, tus impuestos y tu renta.").font(.subheadline).foregroundStyle(.secondary)
        Button("Subir nóminas", systemImage: "doc.badge.plus") { model.uploads.showSheet = true }.buttonStyle(.borderedProminent)
      }
    }
  }

  // MARK: 8. Tu renta

  @ViewBuilder var renta: some View {
    if let a = model.current {
      let good = a.estimate.refund >= 0
      HomeCard(title: String(localized: "Tu renta \(String(a.year))"), subtitle: String(localized: "Estimada con tus nóminas"),
               link: ("Ver renta", { model.tab = .renta })) {
        HStack(alignment: .firstTextBaseline) {
          Text(good ? "A devolver" : "A pagar").font(.subheadline).foregroundStyle(.secondary)
          Spacer()
          AmountText(abs(a.estimate.refund)).font(.title2.bold()).foregroundStyle(good ? .green : .red)
        }
        .accessibilityElement(children: .combine)
      }
    }
  }

  // MARK: 9. Pregunta a FinBites

  @ViewBuilder var ask: some View {
    if !model.store.payslips.isEmpty { AskField() }
  }
}

/// A card of Inicio: its title, what it says, and the way to its section.
private struct HomeCard<Content: View>: View {
  let title: String
  var subtitle: String?
  var link: (LocalizedStringKey, () -> Void)?
  @ViewBuilder let content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline) {
        VStack(alignment: .leading, spacing: 2) {
          Text(title).font(.headline).accessibilityAddTraits(.isHeader)
          if let subtitle { Text(subtitle).font(.footnote).foregroundStyle(.secondary) }
        }
        Spacer(minLength: 8)
        if let link {
          Button(action: link.1) {
            HStack(spacing: 2) {
              Text(link.0)
              Image(systemName: "chevron.right").font(.caption.weight(.semibold)).accessibilityHidden(true)
            }
            .font(.subheadline)
          }
          .buttonStyle(.borderless)
        }
      }
      content
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .cardStyle()
    .accessibilityElement(children: .contain)
  }
}

/// The net worth, large.
private struct BigMoney: View {
  let minor: Int
  @ScaledMetric(relativeTo: .largeTitle) private var size = 38.0
  var body: some View {
    MoneyText(minor: minor).font(.system(size: size, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
  }
}

private struct Figure: View {
  let title: LocalizedStringKey
  let minor: Int
  var signed = false
  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(title).font(.caption).foregroundStyle(.secondary)
      MoneyText(minor: minor, signed: signed).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
    }
    .accessibilityElement(children: .combine)
  }
}

/// The ways to bring money in: a bank (when the server can), a statement, an account by hand.
private struct AddButtons: View {
  @Environment(AppModel.self) private var model
  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack { buttons }
      VStack(alignment: .leading) { buttons }
    }
  }
  @ViewBuilder var buttons: some View {
    if model.canConnectBank {
      Button("Conectar un banco", systemImage: "building.columns") { model.adding = .bank }.buttonStyle(.borderedProminent)
    }
    Button("Importar extracto", systemImage: "square.and.arrow.down") { model.adding = .statement(account: nil) }.buttonStyle(.bordered)
    Button("Añadir una cuenta", systemImage: "wallet.bifold") { model.adding = .account }.buttonStyle(.bordered)
  }
}

/// No accounts and no payslips: the ways in, and the demo.
private struct Welcome: View {
  @Environment(AppModel.self) private var model
  var body: some View {
    VStack(spacing: 20) {
      VStack(spacing: 8) {
        Text("Bienvenido a FinBites").font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
        Text("Todo tu dinero, en un sitio").font(.title2.bold()).accessibilityAddTraits(.isHeader)
        Text("Tus cuentas, tus gastos, tus inversiones y tu sueldo, claros. Empieza por lo que tengas a mano:")
          .foregroundStyle(.secondary)
      }
      .multilineTextAlignment(.center)
      VStack(spacing: 10) {
        if model.canConnectBank {
          Button { model.adding = .bank } label: { Label("Conectar un banco", systemImage: "building.columns").frame(maxWidth: .infinity) }
            .buttonStyle(.borderedProminent)
        }
        Button { model.adding = .statement(account: nil) } label: { Label("Importar extracto", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity) }
          .buttonStyle(.bordered)
        Button { model.uploads.showSheet = true } label: { Label("Subir nóminas", systemImage: "doc.badge.plus").frame(maxWidth: .infinity) }
          .buttonStyle(.bordered)
        Button("Ver una demo") { model.startDemo() }.padding(.top, 4)
      }
      Text("FinBites solo lee: nunca mueve tu dinero.").font(.footnote).foregroundStyle(.secondary)
      .controlSize(.large)
      .frame(maxWidth: 360)
    }
    .padding(.vertical, 12)
    .frame(maxWidth: .infinity)
    .cardStyle()
  }
}

/// «Pregunta a FinBites»: the question goes to the Asistente, in a new conversation.
private struct AskField: View {
  @Environment(AppModel.self) private var model
  @State private var text = ""
  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: "sparkles").foregroundStyle(.tint).accessibilityHidden(true)
      TextField("¿Cuánto me devolverá la renta?", text: $text, axis: .vertical)
        .lineLimit(1...4)
        .accessibilityLabel("Pregunta a FinBites")
        .submitLabel(.send)
        .onSubmit(send)
      Button(action: send) { Image(systemName: "arrow.up.circle.fill").font(.title2) }
        .buttonStyle(.borderless)
        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .accessibilityLabel("Preguntar")
    }
    .cardStyle()
  }

  func send() {
    let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !q.isEmpty else { return }
    text = ""
    model.ask(q)
  }
}

/// On the device there's no analysis: this month's money in and out of the accounts shown, in euros, sorted the way
/// the server's analysis does (`bucketOf`: own transfers and savings aren't spending), against the usual month (the
/// three before it, the first month with data left out).
/// ponytail: no rules, pairs or recurring charges as the server has; a server's Este mes is the real one.
struct LocalMonth {
  var income = 0, spending = 0, uncategorised = 0
  var usual: Int?
  var any = false
  let today: String

  init(_ ts: [Txn], hidden: Set<String>, today: String) {
    self.today = today
    let now = String(today.prefix(7))
    var out: [String: Int] = [:]
    var first = now
    for t in ts where !hidden.contains(t.account) {
      guard let eur = t.eur ?? (t.currency == "EUR" ? t.amount : nil) else { continue }
      let month = String(t.bookingDate.prefix(7))
      first = min(first, month)
      let cat = t.category ?? ""
      if t.kind == .transfer || cat == "transferencias" || cat == "ahorro" || cat == "inversion" || t.kind == .buy || t.kind == .sell { continue }
      if cat == "ingresos" || t.kind == .dividend || (t.kind == .interest && t.amount > 0) || (cat.isEmpty && t.amount > 0) {
        if month == now { income += eur; any = true }
      } else {
        out[month, default: 0] -= eur
        if month == now { any = true }
        if cat.isEmpty { uncategorised += 1 }
      }
    }
    spending = out[now] ?? 0
    let before = (1...3).map { shift(now, -$0) }.filter { $0 > first }
    if !before.isEmpty { usual = before.reduce(0) { $0 + (out[$1] ?? 0) } / before.count }
  }
}

/// "2026-03" moved by `n` months.
private func shift(_ ym: String, _ n: Int) -> String {
  let parts = ym.split(separator: "-").compactMap { Int($0) }
  guard parts.count == 2 else { return ym }
  let m = parts[0] * 12 + parts[1] - 1 + n
  return String(format: "%04d-%02d", m / 12, m % 12 + 1)
}

private extension String {
  var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

#Preview("Inicio") {
  InicioView().environment(AppModel.preview())
}
