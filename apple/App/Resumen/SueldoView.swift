import FinanceCore
import FinanceData
import FinanceUI
import SwiftUI

/// Sueldo (sueldo.vue; it was «Resumen»): the year in one figure, the cards, month by month, shares, the trend and
/// year by year. On iPhone, rows at the top push Nóminas, Desglose and Renta.
struct SueldoView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.isCompact) private var compact

  var body: some View {
    TabStack(tab: .sueldo) {
      Group {
        if model.store.payslips.isEmpty {
          NoDataView()
        } else if let a = model.current {
          ScrollView {
            VStack(spacing: 20) {
              if compact { SectionLinks(year: a.year) }
              MemoryQuestions()
              Hero(a: a)
              CardsRow(year: a.year)
              MonthlyCard(year: a.year)
              SharesCard()
              TrendCard()
              YearsCard()
            }
            .padding()
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
          }
          .background(Color.canvas)
        }
      }
      .dataScreen(String(localized: "Sueldo"), subtitle: model.current.map { String(localized: "Tu \(String($0.year)) de un vistazo") } ?? "")
      .accountButton()
    }
  }
}

/// iPhone: Nóminas, Desglose and Renta of the year, pushed from the top of Sueldo.
private struct SectionLinks: View {
  let year: Int
  var body: some View {
    let pages: [(AppTab, String, String)] = [
      (.nominas, String(localized: "Nóminas de \(String(year))"), "doc.text"),
      (.desglose, String(localized: "Desglose"), "list.bullet.rectangle"),
      (.renta, String(localized: "Renta \(String(year))"), "building.columns"),
    ]
    VStack(spacing: 0) {
      ForEach(pages, id: \.0) { tab, title, symbol in
        NavigationLink(value: tab) {
          HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(.tint).frame(width: 28)
            Text(title).font(.body.weight(.medium))
            Spacer()
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
          }
          .padding(.vertical, 10)
          .contentShape(.rect)
        }
        .buttonStyle(.plain)
        if tab != .renta { Divider() }
      }
    }
    .cardStyle()
  }
}

/// What reached the account, and where the rest of the gross went.
private struct Hero: View {
  let a: Annual
  @ScaledMetric(relativeTo: .largeTitle) private var hero = 44.0
  @Environment(\.horizontalSizeClass) private var size
  @Environment(AppModel.self) private var model

  var breakdown: [(cat: Cat, value: Double)] {
    Cat.allCases.map { ($0, a.cats[$0]) }.filter { $0.1 > 0.5 }
  }

  var body: some View {
    let total = sum(Cat.allCases) { a.cats[$0] }
    // The year's shares (Tus acciones): what the payslips put into ESPP and RSU, and what they're worth today.
    let stock = holding(model.lots.filter { $0.year == a.year })
    let layout = size == .compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 24)) : AnyLayout(HStackLayout(alignment: .center, spacing: 40))
    layout {
      VStack(alignment: .leading, spacing: 6) {
        Text(verbatim: "\(String(a.year)) · \(String(localized: "\(a.count) nóminas"))")
          .font(.caption.weight(.semibold)).textCase(.uppercase).foregroundStyle(.secondary)
        Text("Has cobrado").font(.subheadline.weight(.medium)).foregroundStyle(.secondary).padding(.top, 6)
        AmountText(a.net).font(.system(size: hero, weight: .bold, design: .rounded)).minimumScaleFactor(0.6).lineLimit(1)
        Text("netos, de \(Text(eur(a.gross)).monospacedDigit().foregroundStyle(.primary)) brutos. Te quedas el \(Text(pct(a.gross != 0 ? a.net / a.gross * 100 : 0)).monospacedDigit().bold().foregroundStyle(.green)).")
          .font(.subheadline).foregroundStyle(.secondary).privateAmount()
        if stock.espp + stock.rsu >= 0.5 {
          ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 40) { shares(stock) }
            VStack(alignment: .leading, spacing: 12) { shares(stock) }
          }
          .padding(.top, 12)
        }
        SplitBar(breakdown).padding(.top, 16)
        Text("Tu bruto, repartido: lo verde llega a tu cuenta.").font(.caption).foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      VStack(spacing: 10) {
        ForEach(breakdown, id: \.cat) { c in
          // What the payslips paid bought more at the plan's discount (the memory): the shares' market price then.
          LegendRow(color: c.cat.color, label: c.cat.localizedLabel,
                    detail: c.cat == .espp && stock.esppMarket - stock.espp >= 0.5 ? String(localized: "A precio de mercado \(eur(stock.esppMarket))") : nil,
                    share: c.value / total * 100, value: c.value)
        }
      }
      .frame(maxWidth: 340)
      .accessibilityElement(children: .contain)
      .accessibilityLabel("A dónde va tu bruto")
    }
    .padding(8)
    .cardStyle()
  }

  /// Invertido en acciones and Valen hoy (index.vue).
  @ViewBuilder func shares(_ stock: Holding) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text("Invertido en acciones").font(.subheadline).foregroundStyle(.secondary)
      AmountText(stock.espp + stock.rsu).font(.title2.weight(.semibold))
    }
    VStack(alignment: .leading, spacing: 2) {
      Text("Valen hoy").font(.subheadline).foregroundStyle(.secondary)
      if model.quote != nil && stock.shares != 0 {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          AmountText(stock.value).font(.title2.weight(.semibold))
          Text(verbatim: "\(stock.pct >= 0 ? "+" : "")\(pct(stock.pct))").font(.subheadline.weight(.medium)).monospacedDigit()
            .foregroundStyle(stock.gain >= 0 ? .green : .red).privateAmount()
        }
      } else {
        Text("Escribe el ticker de tu empresa en Tus acciones.").font(.subheadline).foregroundStyle(.secondary)
      }
    }
  }
}

/// The cards (useCards), read-only until M5: a row to swipe on iPhone, a grid elsewhere.
private struct CardsRow: View {
  let year: Int
  @Environment(AppModel.self) private var model
  @Environment(\.horizontalSizeClass) private var size
  @State private var editing = false
  @State private var editor: Editing?
  @State private var confirmReset = false

  /// Which card the editor has open; nil card = a new one.
  struct Editing: Identifiable { let id = UUID(); let card: Card? }

  var cards: [Card] { model.store.cards ?? DEFAULT_CARDS }

  var body: some View {
    let data = cardData(model.store.payslips, model.store.profiles, year, model.discount ?? 0, model.quote)
    let shown = cards.map { ($0, showCard($0.localized, data)) }
    VStack(alignment: .leading, spacing: 12) {
      Group {
        if size == .compact && !editing {
          ScrollView(.horizontal) {
            LazyHStack(spacing: 12) {
              ForEach(shown, id: \.0.id) { card, s in tile(card, s).frame(width: 190) }
            }
            .scrollTargetLayout()
          }
          .scrollTargetBehavior(.viewAligned)
          .scrollIndicators(.hidden)
          .contentMargins(.horizontal, 16)
          .padding(.horizontal, -16)
        } else {
          LazyVGrid(columns: [GridItem(.adaptive(minimum: size == .compact ? 150 : 190), spacing: 12)], spacing: 12) {
            ForEach(shown, id: \.0.id) { card, s in tile(card, s) }
            if editing {
              Button { editor = Editing(card: nil) } label: {
                Label("Añadir tarjeta", systemImage: "plus")
                  .frame(maxWidth: .infinity, minHeight: 96)
                  .background(RoundedRectangle(cornerRadius: 16).strokeBorder(.quaternary, style: StrokeStyle(lineWidth: 2, dash: [6])))
              }
              .buttonStyle(.plain)
            }
          }
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Tus cifras")

      if editing {
        HStack {
          Button("Restablecer", role: .destructive) { confirmReset = true }
          Spacer()
          Text("Arrastra para ordenar").font(.footnote).foregroundStyle(.secondary)
          Spacer()
          Button("Listo") { withAnimation { editing = false } }.buttonStyle(.borderedProminent)
        }
      }
    }
    .sheet(item: $editor) { e in
      CardEditor(card: e.card, year: year) { c in
        var next = cards
        if let i = next.firstIndex(where: { $0.id == c.id && !c.id.isEmpty }) { next[i] = c } else { next.append(Card(id: UUID().uuidString, label: c.label, icon: c.icon, value: c.value, hint: c.hint, tone: c.tone)) }
        saveCards(next)
      }
    }
    .confirmationDialog("¿Volver a las tarjetas de siempre? Se borran las que has creado o cambiado.", isPresented: $confirmReset, titleVisibility: .visible) {
      Button("Restablecer", role: .destructive) { saveCards(nil); editing = false }
    }
  }

  func tile(_ card: Card, _ s: ShownCard) -> some View {
    StatCard(label: s.label, value: s.value, hint: s.hint, icon: card.icon, tone: s.tone)
      .overlay(alignment: .topLeading) {
        if editing {
          Button { saveCards(cards.filter { $0.id != card.id }) } label: {
            Image(systemName: "minus.circle.fill").font(.title3).symbolRenderingMode(.palette).foregroundStyle(.white, .red)
          }
          .buttonStyle(.plain)
          .offset(x: -6, y: -6)
          .accessibilityLabel("Quitar \(s.label)")
        }
      }
      .contentShape(.rect)
      .onTapGesture { if editing { editor = Editing(card: card) } }
      .contextMenu {
        Button("Editar tarjetas", systemImage: "pencil") { withAnimation { editing = true } }
        Button("Editar esta tarjeta", systemImage: "slider.horizontal.3") { editor = Editing(card: card) }
      }
      .draggable(card.id) { StatCard(label: s.label, value: s.value).frame(width: 160) }
      .dropDestination(for: String.self) { ids, _ in
        guard editing, let id = ids.first, id != card.id, let from = cards.firstIndex(where: { $0.id == id }),
              let to = cards.firstIndex(where: { $0.id == card.id }) else { return false }
        var next = cards
        next.move(fromOffsets: [from], toOffset: to > from ? to + 1 : to)
        saveCards(next)
        return true
      }
      .accessibilityAction(named: "Editar tarjetas") { editing = true }
  }

  func saveCards(_ next: [Card]?) {
    Task { await model.run { try await model.store.save(cards: next) } }
  }
}

private struct MonthlyCard: View {
  let year: Int
  @Environment(AppModel.self) private var model
  @State private var mode = MonthlyChart.Mode.cats
  @AppStorage("chart.monthly") private var kind = ChartKind.bar

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline) {
        SectionHeader(title: String(localized: "Mes a mes"), hint: (mode == .cats ? String(localized: "A dónde fue el bruto de cada nómina.") : String(localized: "Lo que ganaste y lo que llegó a tu cuenta."))
                      + " " + String(localized: "Pulsa un mes para ver sus cifras y abrir su nómina."))
        ChartKindMenu($kind)
      }
      Picker("Vista", selection: $mode) {
        ForEach(MonthlyChart.Mode.allCases) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
      }
      .pickerStyle(.segmented).fixedSize()
      MonthlyChart(model.list, mode: mode, kind: kind) { model.open($0) }
        .frame(height: 260)
        .accessibilityLabel("Nóminas de \(String(year)), mes a mes")
    }
    .cardStyle()
  }
}

/// Tus acciones (SharesCard.vue): the total up top (what's in shares, or what it's worth today), ESPP and RSU apart in
/// their chart colours, one bar a year, and the ticker at the foot.
private struct SharesCard: View {
  @Environment(AppModel.self) private var model
  @State private var draft = ""
  @State private var editing = false

  var body: some View {
    let ls = model.lots
    if !ls.isEmpty {
      let all = holding(ls), years = holdingsByYear(ls), q = model.quote
      // A year's bar is as long as the amount beside it: what went in, or what it's worth today.
      let size = { (h: Holding) in q == nil ? h.espp + h.rsu : h.value }
      let top = years.map { size($0.holding) }.max() ?? 0
      VStack(alignment: .leading, spacing: 16) {
        Text("Tus acciones").font(.headline)
        VStack(alignment: .leading, spacing: 6) {
          Text(q == nil ? "Invertido en acciones" : "Valen hoy").font(.subheadline).foregroundStyle(.secondary)
          AmountText(q == nil ? all.espp + all.rsu : all.value, format: eur0).font(.largeTitle.bold())
          if q != nil {
            HStack(spacing: 8) {
              Text(verbatim: "\(all.gain >= 0 ? "+" : "")\(eur0(all.gain)) · \(all.pct >= 0 ? "+" : "")\(pct(all.pct))")
                .font(.subheadline.weight(.semibold)).monospacedDigit()
                .foregroundStyle(all.gain >= 0 ? .green : .red)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background((all.gain >= 0 ? Color.green : .red).opacity(0.12), in: .capsule)
              Text("\(esNumber(all.shares, min: 0, max: 2)) acciones").font(.subheadline).foregroundStyle(.secondary)
            }
            .privateAmount()
          }
        }
        VStack(alignment: .leading, spacing: 10) {
          ShareBar(espp: all.espp, rsu: all.rsu).frame(height: 10)
          FlexStack {
            if all.espp > 0 { part(Metric.espp.color, "ESPP aportado", all.espp) }
            Spacer(minLength: 12)
            if all.rsu > 0 { part(Metric.rsu.color, "RSU recibidas", all.rsu) }
          }
        }
        Divider()
        VStack(spacing: 14) {
          ForEach(years, id: \.year) { y in
            let h = y.holding
            VStack(alignment: .leading, spacing: 6) {
              HStack(alignment: .firstTextBaseline) {
                Text(verbatim: String(y.year)).font(.subheadline.weight(.semibold))
                Spacer()
                if q != nil {
                  Text(verbatim: "\(h.pct >= 0 ? "+" : "")\(pct(h.pct))").font(.caption.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(h.gain >= 0 ? .green : .red).privateAmount()
                }
                AmountText(q == nil ? h.espp + h.rsu : h.value, format: eur0).font(.subheadline.weight(.medium))
              }
              ShareBar(espp: h.espp, rsu: h.rsu, size: size(h), top: top).frame(height: 6)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "\(y.year): ESPP \(eur0(h.espp)), RSU \(eur0(h.rsu))" + (q == nil ? "" : ", \(eur0(h.value)), \(signedEur(h.gain))")))
          }
        }
        Divider()
        ticker
        Text(hint).font(.caption).foregroundStyle(.secondary)
      }
      .cardStyle()
      .onAppear { draft = model.settings.ticker ?? "" }
    }
  }

  var hint: String {
    String(localized: "ESPP comprado con la nómina y RSU recibidas (en bruto), al cierre del mes de cada nómina y en euros al cambio de ese día.")
      + (model.discount.map { $0 != 0 ? " " + String(localized: "ESPP con tu descuento del \(pct($0)).") : "" } ?? "")
  }

  /// The company's quote, or the field to say which it is.
  @ViewBuilder var ticker: some View {
    if let q = model.quote, !editing {
      HStack(alignment: .firstTextBaseline) {
        Label { Text(quoteLine(q)).privateAmount() } icon: { Image(systemName: "chart.line.uptrend.xyaxis") }
          .font(.caption).foregroundStyle(.secondary)
        Spacer()
        Button("Cambiar") { editing = true }.font(.caption).buttonStyle(.borderless)
      }
    } else {
      VStack(alignment: .leading, spacing: 8) {
        if let e = model.quoteError {
          Text(e).font(.caption).foregroundStyle(.red)
        } else {
          Label("Escribe el ticker de tu empresa para ver cuánto valen hoy.", systemImage: "chart.line.uptrend.xyaxis")
            .font(.caption).foregroundStyle(.secondary)
        }
        HStack {
          TextField("Ticker, p. ej. IBM", text: $draft)
            .textFieldStyle(.roundedBorder)
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.characters)
            #endif
            .frame(maxWidth: 200)
            .onSubmit(save)
            .accessibilityLabel("Ticker de tu empresa")
          Button("Ver", action: save).buttonStyle(.bordered)
          if model.quoteLoading { ProgressView().controlSize(.small) }
        }
      }
    }
  }

  func part(_ color: Color, _ label: LocalizedStringKey, _ v: Double) -> some View {
    HStack(spacing: 6) {
      Circle().fill(color).frame(width: 8, height: 8)
      Text(label).font(.caption).foregroundStyle(.secondary)
      AmountText(v, format: eur0).font(.caption.weight(.semibold))
    }
    .accessibilityElement(children: .combine)
  }

  func save() {
    let t = draft.trimmingCharacters(in: .whitespaces).uppercased()
    draft = t
    model.settings.ticker = t.isEmpty ? nil : t
    editing = false
  }

  func quoteLine(_ q: Quote) -> String {
    var s = "\(q.name) · \(money(q.price, q.currency))"
    if q.currency != "EUR" { s += " = \(eur(q.eur)) · 1 \(q.currency) = \(esNumber(q.rate, min: 0, max: 4)) €" }
    if let d = parseISODate(q.time) { s += " · " + d.formatted(.dateTime.day().month(.twoDigits).year(.twoDigits).hour().minute()) }
    return s
  }
}

/// ESPP and RSU in one bar, in their chart colours and in their parts, as long as `size` is of `top` (the longest), on a
/// faint track.
private struct ShareBar: View {
  let espp: Double, rsu: Double
  var size = 1.0, top = 1.0
  var body: some View {
    GeometryReader { g in
      let total = max(0, espp) + max(0, rsu), w = top > 0 && size.isFinite && total > 0 ? g.size.width * min(1, max(0, size) / top) : 0
      HStack(spacing: 0) {
        Metric.espp.color.frame(width: w * max(0, espp) / max(total, 1))
        Metric.rsu.color.frame(width: w * max(0, rsu) / max(total, 1))
      }
      .clipShape(.capsule)
    }
    .background(.quaternary.opacity(0.5), in: .capsule)
    .accessibilityHidden(true)
  }
}

func signedEur(_ v: Double) -> String { (v >= 0 ? "+" : "") + eur(v) }

/// An amount in another currency, es-ES (`toLocaleString('es-ES', { style: 'currency', currency })`).
func money(_ v: Double, _ currency: String) -> String {
  v.formatted(.currency(code: currency).locale(Locale(identifier: "es_ES")))
}

/// Evolución (TrendChart.vue): the metrics per year or per month, as they are or compared.
private struct TrendCard: View {
  @Environment(AppModel.self) private var model
  @State private var months = false
  @State private var compare = Compare.value
  /// The kinds picked for Evolución and Tipo de retención; none, lines by month and bars by year.
  @AppStorage("chart.trend") private var trendKind = ""
  @AppStorage("chart.rate") private var rateKind = ""

  var picked: [Metric] {
    (model.settings.trendMetrics ?? ["gross", "net", "tax", "espp"]).compactMap(Metric.init(rawValue:))
  }

  var body: some View {
    let ps = model.store.payslips
    let multiYear = model.years.count > 1
    let rows = months ? perMonth(ps, compare) : perYear(ps, compare)
    // Whole sentences, as the web has them (TrendChart.vue).
    let base = compare == .mom ? 0 : months ? 1 : 2
    let change = [String(localized: "Variación sobre el mes anterior."), String(localized: "Variación sobre el mismo mes del año anterior."),
                  String(localized: "Variación sobre el año anterior, en los meses que tienen los dos.")]
    let points = [String(localized: "Puntos de diferencia con el mes anterior."), String(localized: "Puntos de diferencia con el mismo mes del año anterior."),
                  String(localized: "Puntos de diferencia con el año anterior, en los meses que tienen los dos.")]
    let click = months ? " " + String(localized: "Pulsa un mes para abrir la nómina.") : ""
    let hint = (compare == .value ? (months ? String(localized: "Cada mes, con sus pagas extra.") : String(localized: "Total de cada año.")) : change[base]) + click
    let rateHint = compare != .value ? points[base] : months ? String(localized: "IRPF retenido sobre el bruto, y el tipo que figura en la nómina.")
      : String(localized: "IRPF retenido sobre el bruto, y el tipo que figura en la nómina (media ponderada por el bruto).")
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline) {
        SectionHeader(title: String(localized: "Evolución"), hint: hint)
        ChartKindMenu(kindBinding($trendKind))
      }
      HStack {
        Picker("Periodo", selection: $months) { Text("Años").tag(false); Text("Meses").tag(true) }
          .pickerStyle(.segmented).fixedSize()
        Picker("Comparar", selection: $compare) {
          Text("Valor").tag(Compare.value)
          if multiYear { Text("Año contra año").tag(Compare.yoy) }
          if months { Text("Mes contra mes").tag(Compare.mom) }
        }
        .pickerStyle(.menu).fixedSize()
      }
      ScrollView(.horizontal) {
        HStack(spacing: 6) {
          ForEach(Metric.allCases, id: \.self) { m in
            let on = picked.contains(m)
            Button { toggle(m) } label: {
              HStack(spacing: 6) {
                Circle().fill(on ? m.color : Color.secondary.opacity(0.3)).frame(width: 8, height: 8)
                Text(m.localizedLabel).font(.caption.weight(.medium))
              }
              .padding(.horizontal, 10).padding(.vertical, 5)
              .background(on ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .capsule)
              .overlay(Capsule().strokeBorder(.quaternary))
              .foregroundStyle(on ? .primary : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(on ? .isSelected : [])
          }
        }
      }
      .scrollIndicators(.hidden)
      TrendChart(rows: rows, metrics: picked, months: months, compare: compare, kind: kindBinding($trendKind).wrappedValue) { id in
        if let p = ps.first(where: { $0.id == id }) { model.open(p) }
      }
      .frame(height: 260)
      Divider().padding(.vertical, 4)
      HStack(alignment: .firstTextBaseline) {
        SectionHeader(title: String(localized: "Tipo de retención"), hint: rateHint)
        ChartKindMenu(kindBinding($rateKind))
      }
      RateChart(rows: rows, months: months, compare: compare, kind: kindBinding($rateKind).wrappedValue).frame(height: 180)
    }
    .cardStyle()
    .onChange(of: months) { _, m in if !m && compare == .mom { compare = .yoy } }
  }

  /// A stored kind, or the chart's own (lines by month, bars by year) while none is.
  func kindBinding(_ stored: Binding<String>) -> Binding<ChartKind> {
    Binding { ChartKind(rawValue: stored.wrappedValue) ?? (months ? .line : .bar) } set: { stored.wrappedValue = $0.rawValue }
  }

  func toggle(_ m: Metric) {
    var next = picked
    if !next.contains(m) { next.append(m) } else if next.count > 1 { next.removeAll { $0 == m } }
    model.settings.trendMetrics = next.map(\.rawValue)
  }
}

/// Año a año: one row per year; tapping one picks it.
private struct YearsCard: View {
  @Environment(AppModel.self) private var model
  @Environment(\.horizontalSizeClass) private var size

  var body: some View {
    let years = model.all.reversed()
    VStack(alignment: .leading, spacing: 12) {
      SectionHeader(title: String(localized: "Año a año"), hint: String(localized: "«Atribuido al año» cuenta los incentivos cobrados al año siguiente. Pulsa un año para verlo."))
      if size == .compact {
        ForEach(Array(years), id: \.year) { y in
          Button { model.year = y.year } label: {
            FlexStack {
              VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                  Text(verbatim: String(y.year)).font(.title3.weight(.semibold))
                  if y.year == model.year { Circle().fill(.tint).frame(width: 6, height: 6) }
                }
                Text("\(String(localized: "\(y.count) nóminas")) · IRPF \(eur0(y.withheld))").font(.caption).foregroundStyle(.secondary).privateAmount()
              }
              Spacer()
              VStack(alignment: .trailing, spacing: 2) {
                AmountText(y.net).fontWeight(.semibold)
                Text("líquido de \(eur0(y.gross))").font(.caption).foregroundStyle(.secondary).privateAmount()
              }
            }
            .contentShape(.rect)
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(y.year == model.year ? .isSelected : [])
          if y.year != years.last?.year { Divider() }
        }
      } else {
        Table(Array(years), selection: Binding(get: { model.year }, set: { if let y = $0 { model.year = y } })) {
          TableColumn("Año") { Text(verbatim: String($0.year)).fontWeight(.semibold) }
          TableColumn("Nóminas") { Text(verbatim: "\($0.count)").monospacedDigit() }
          TableColumn("Bruto salarial") { AmountText($0.salary) }
          TableColumn("Atribuido al año") { AmountText($0.earned) }
          TableColumn("Líquido") { AmountText($0.net) }
          TableColumn("IRPF retenido") { AmountText($0.withheld) }
          TableColumn("Seg. Social") { AmountText($0.ss) }
          TableColumn("ESPP") { AmountText($0.espp) }
          TableColumn("Renta estimada") { AmountText($0.estimate.refund) }
        }
        .frame(minHeight: CGFloat(years.count) * 32 + 40)
        .scrollDisabled(true)
      }
    }
    .cardStyle()
  }
}

extension Annual: @retroactive Identifiable {
  public var id: Int { year }
}

extension Card {
  /// The built-in cards in the person's language: their Spanish label and hint templates are catalog keys (docs/I18N.md).
  /// Anyone's own card isn't in the catalog and comes back as it is.
  var localized: Card {
    var c = self
    c.label = String(localized: String.LocalizationValue(label))
    c.hint = String(localized: String.LocalizationValue(hint))
    return c
  }
}
