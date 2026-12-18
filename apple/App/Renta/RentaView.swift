import FinanceCore
import FinanceData
import FinanceUI
import SwiftUI

/// Renta (renta.vue): the estimate first, then the figures it comes from (editable here, not saved), the brackets
/// and the law it uses, with the AI wizard that adds what the payslips don't say.
struct RentaView: View {
  /// iPhone: pushed from Sueldo or Inicio.
  var embedded = false
  @Environment(AppModel.self) private var model
  @State private var edits: [WritableKeyPath<TaxInput, Double>: Double] = [:]
  /// Room for the brackets beside the notes (the Mac, an iPad across).
  @State private var wide = false

  var body: some View {
    if embedded { content } else { NavigationStack { content } }
  }

  var content: some View {
      Group {
        if model.store.payslips.isEmpty {
          NoDataView()
        } else if let a = model.current {
          let form = edits.reduce(withProfile(a.taxIn, model.profile(a.year))) { f, e in var f = f; f[keyPath: e.key] = e.value; return f }
          let law = lawFor(a.year)
          let r = taxcalc(form, law)
          ScrollView {
            VStack(spacing: 20) {
              Outcome(year: a.year, form: form, r: r)
              RentaWizard(year: a.year)
              if model.store is ServerStore { RentaMoves(year: a.year) }
              Fields(year: a.year, form: form, edits: $edits)
              if wide {
                CardRow(spacing: 20, equalHeights: false) {
                  Brackets(law: law, r: r)
                  Notes(law: law, year: a.year)
                }
              } else {
                Brackets(law: law, r: r)
                Notes(law: law, year: a.year)
              }
            }
            .padding()
            .onGeometryChange(for: Bool.self) { $0.size.width >= 860 } action: { wide = $0 }
            .pageColumn("renta")
          }
          .background(Color.canvas)
          .onChange(of: a.year) { edits = [:] }
        }
      }
      .dataScreen(String(localized: "Renta"), subtitle: model.current.map { String(localized: "Tu declaración de \(String($0.year)) (campaña \(String($0.year + 1))), estimada con tus nóminas") } ?? "")
  }
}

private struct Outcome: View {
  let year: Int, form: TaxInput, r: TaxEstimate
  @ScaledMetric(relativeTo: .largeTitle) private var hero = 44.0
  var body: some View {
    let good = r.refund >= 0
    let tone: Color = good ? .green : .red
    ViewThatFits(in: .horizontal) {
      HStack(alignment: .center, spacing: 40) { headline(tone, good); sumUp(tone, good).frame(width: 380) }
      VStack(alignment: .leading, spacing: 20) { headline(tone, good); sumUp(tone, good) }
    }
    .padding(8)
    .cardStyle()
  }

  func headline(_ tone: Color, _ good: Bool) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text("Renta \(String(year)) · campaña \(String(year + 1)) · estimación").font(.caption.weight(.semibold)).textCase(.uppercase).foregroundStyle(.secondary)
      Text(good ? "Hacienda te devolverá unos" : "Te tocará pagar unos").font(.subheadline.weight(.medium)).foregroundStyle(.secondary).padding(.top, 6)
      AmountText(abs(r.refund)).font(.system(size: hero, weight: .bold, design: .rounded)).foregroundStyle(tone).minimumScaleFactor(0.6).lineLimit(1)
      Text("\(Text(good ? "En tus nóminas te retuvieron más IRPF del que te corresponde: la diferencia vuelve a ti." : "En tus nóminas te retuvieron menos IRPF del que te corresponde: te falta pagar la diferencia.")) Pagas un \(Text(pct(r.effective)).monospacedDigit().foregroundStyle(.primary)) de media; tu último euro, un \(Text(pct(r.marginal)).monospacedDigit().foregroundStyle(.primary)).")
        .font(.subheadline).foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  func sumUp(_ tone: Color, _ good: Bool) -> some View {
    VStack(spacing: 0) {
      row("Ya te retuvieron", "IRPF de tus nóminas de \(String(year))", eur(form.withheld))
      Divider()
      row("Te corresponde pagar",
          r.savings != 0 ? "Estatal \(eur0(r.state)) + Madrid \(eur0(r.madrid)), sobre una base de \(eur0(r.base)) (ahorro \(eur0(r.savings)))"
            : "Estatal \(eur0(r.state)) + Madrid \(eur0(r.madrid)), sobre una base de \(eur0(r.base))",
          "−" + eur(r.tax))
      Divider()
      FlexStack {
        Text(good ? "A devolver" : "A pagar").fontWeight(.semibold)
        Spacer()
        AmountText(abs(r.refund)).fontWeight(.semibold).foregroundStyle(tone)
      }
      .padding(.vertical, 10)
    }
    .padding(.horizontal, 14)
    .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 12))
  }

  func row(_ title: LocalizedStringKey, _ sub: LocalizedStringKey, _ value: String) -> some View {
    FlexStack(alignment: .top) {
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.subheadline.weight(.medium))
        Text(sub).font(.caption).foregroundStyle(.secondary).privateAmount()
      }
      Spacer()
      Text(value).font(.subheadline.weight(.medium)).monospacedDigit().privateAmount()
    }
    .padding(.vertical, 10)
    .accessibilityElement(children: .combine)
  }
}

private struct Fields: View {
  let year: Int, form: TaxInput
  @Binding var edits: [WritableKeyPath<TaxInput, Double>: Double]

  static let fields: [(WritableKeyPath<TaxInput, Double>, LocalizedStringKey, LocalizedStringKey, Bool)] = [
    (\.income, "Rendimiento del trabajo", "Base IRPF acumulada de diciembre + ingresos a cuenta no repercutidos", false),
    (\.general, "Otros ingresos de la base general", "Otro pagador, paro, alquileres, imputación de inmuebles", true),
    (\.ss, "Cotizaciones a la Seguridad Social", "Gasto deducible", false),
    (\.contrib, "Contribución de la empresa al plan", "Se imputa como rendimiento", false),
    (\.reduction, "Reducciones de la base", "Planes de pensiones (normalmente igual a la contribución), tributación conjunta", false),
    (\.expenses, "Otros gastos deducibles", "2.000 € generales (art. 19 LIRPF), cuotas sindicales, colegio profesional", false),
    (\.family, "Mínimo familiar y por discapacidad", "Hijos, ascendientes, edad, discapacidad; además del mínimo personal", false),
    (\.savings, "Base del ahorro", "Ganancias (o pérdidas) por ventas, dividendos, intereses. Tributa al 19–30 %", true),
    (\.extraDed, "Deducciones en la cuota", "Alquiler, donativos, autonómicas…", false),
    (\.withheld, "Retenciones e ingresos a cuenta", "Lo que ya te han retenido, y deducciones reembolsables (maternidad)", false),
  ]

  /// Fields side by side where there's room: two across, three on a wide window.
  @State private var columns = 1

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(alignment: .top) {
        SectionHeader(title: String(localized: "Tus datos de \(String(year))"), hint: String(localized: "Rellenados con tus nóminas y el asistente de la renta. Cambia cualquiera y verás el resultado arriba."))
        Button("Restablecer", systemImage: "arrow.counterclockwise") { edits = [:] }
          .buttonStyle(.borderless).disabled(edits.isEmpty)
      }
      // A row's boxes line up: each sits at the bottom of its cell, under however many lines its help takes.
      Grid(alignment: .topLeading, horizontalSpacing: 24, verticalSpacing: 18) {
        ForEach(Array(stride(from: 0, to: Self.fields.count, by: columns)), id: \.self) { start in
          GridRow {
            ForEach(start..<min(start + columns, Self.fields.count), id: \.self) { i in field(Self.fields[i]) }
          }
        }
      }
    }
    .onGeometryChange(for: Int.self) { $0.size.width >= 1000 ? 3 : $0.size.width >= 600 ? 2 : 1 } action: { columns = $0 }
    .cardStyle()
  }

  func field(_ f: (WritableKeyPath<TaxInput, Double>, LocalizedStringKey, LocalizedStringKey, Bool)) -> some View {
    let (key, label, help, negative) = f
    return VStack(alignment: .leading, spacing: 4) {
      Text(label).font(.subheadline.weight(.medium))
      Text(help).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 2)
      TextField(label, value: Binding(get: { form[keyPath: key] }, set: { edits[key] = negative ? $0 : max(0, $0) }),
                format: .currency(code: "EUR").locale(Locale(identifier: "es_ES")))
        .textFieldStyle(.roundedBorder)
        .monospacedDigit()
        #if os(iOS)
        .keyboardType(negative ? .numbersAndPunctuation : .decimalPad)
        #endif
        .privateAmount()
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

/// The state and Madrid scales merged into brackets; the one holding the last euro highlighted.
private struct Brackets: View {
  let law: RentaLaw, r: TaxEstimate
  struct Bracket: Identifiable { var id: Double { from }; let from, to, state, madrid, used: Double; let active: Bool }

  var brackets: [Bracket] {
    let bounds = ([0.0] + Array(Set((law.state + law.madrid).map(\.limit)))).sorted()
    return zip(bounds, bounds.dropFirst()).map { from, to in
      Bracket(from: from, to: to, state: law.state.first { from < $0.limit }!.rate, madrid: law.madrid.first { from < $0.limit }!.rate,
              used: max(0, min(r.base, to) - from), active: r.base >= from && r.base < to)
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      SectionHeader(title: String(localized: "Tramos del IRPF \(String(law.year))"),
                    hint: String(localized: "Estado + Comunidad de Madrid, antes del mínimo personal (\(eur(law.minimum.state)) estatal, \(eur(law.minimum.madrid)) Madrid). Resaltado, el tramo de tu último euro."))
      ForEach(brackets) { b in
        FlexStack {
          VStack(alignment: .leading, spacing: 2) {
            (b.to.isFinite ? Text(verbatim: "\(eur0(b.from)) – \(eur0(b.to))") : Text("\(eur0(b.from)) – más")).monospacedDigit().fontWeight(b.active ? .semibold : .regular)
            (b.used != 0 ? Text("\(pct((b.state + b.madrid) * 100)) · tu base: \(eur0(b.used))") : Text("\(pct((b.state + b.madrid) * 100)) · no llegas")).font(.caption).foregroundStyle(.secondary).privateAmount()
          }
          Spacer()
          AmountText(b.used * (b.state + b.madrid)).fontWeight(.medium).foregroundStyle(b.used != 0 ? .primary : .tertiary)
        }
        .font(.subheadline)
        .foregroundStyle(b.used != 0 || b.active ? .primary : .secondary)
        .padding(.vertical, 6).padding(.horizontal, 8)
        .background(b.active ? AnyShapeStyle(.tint.opacity(0.1)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
        .accessibilityElement(children: .combine)
      }
    }
    .cardStyle()
  }
}

private struct Notes: View {
  let law: RentaLaw, year: Int
  @State private var showRules = false

  var body: some View {
    VStack(spacing: 20) {
      Label {
        VStack(alignment: .leading, spacing: 4) {
          Text("Estimación orientativa").fontWeight(.semibold)
          Text("Tus nóminas más lo que le cuentes al asistente de la renta, con la escala estatal, la de la Comunidad de Madrid y la del ahorro. Si vives en otra comunidad, la cuota autonómica cambia. No sustituye al borrador de la Agencia Tributaria.")
            .font(.subheadline).foregroundStyle(.secondary)
        }
      } icon: { Image(systemName: "info.circle") }
        .cardStyle()

      VStack(alignment: .leading, spacing: 10) {
        Text("Normativa y fuentes").font(.headline)
        // 2026-12-15 as a date in the person's language (15/12/2026 in Spanish).
        let ymd = law.checked.split(separator: "-").compactMap { Int($0) }
        let checked = ymd.count == 3 ? Calendar.current.date(from: DateComponents(year: ymd[0], month: ymd[1], day: ymd[2]))?.formatted(date: .numeric, time: .omitted) ?? law.checked : law.checked
        Group {
          if law.year == year {
            Text("Ejercicio \(String(law.year)), Estado y Comunidad de Madrid. Comprobada el \(checked) en fuentes oficiales; la usan el cálculo, el asistente de la renta y el Asistente.")
          } else {
            Text("Ejercicio \(String(law.year)) (aún no hay datos de \(String(year))), Estado y Comunidad de Madrid. Comprobada el \(checked) en fuentes oficiales; la usan el cálculo, el asistente de la renta y el Asistente.")
          }
        }
        .font(.caption).foregroundStyle(.secondary)
        ForEach(law.sources, id: \.id) { s in
          HStack(spacing: 4) {
            if let url = URL(string: s.url) { Link(s.title, destination: url) } else { Text(s.title) }
            Text("· \(s.publisher) · actualizada \(s.updated)").foregroundStyle(.secondary)
          }
          .font(.caption)
        }
        DisclosureGroup("Ver las \(law.rules.count) reglas que se aplican", isExpanded: $showRules) {
          VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(law.rules.enumerated()), id: \.offset) { _, r in
              VStack(alignment: .leading, spacing: 2) {
                Text(r.topic).font(.subheadline.weight(.medium))
                Text(r.text).font(.subheadline).foregroundStyle(.secondary)
                Text(verbatim: "\(r.ref) · \(law.sources.first { $0.id == r.source }?.title ?? r.source)").font(.caption).foregroundStyle(.secondary)
              }
            }
          }
          .padding(.top, 8)
        }
        .font(.subheadline)
      }
      .cardStyle()
    }
  }
}
