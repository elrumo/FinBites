import FinanceAI
import FinanceCore
import FinanceUI
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// One payslip (PayslipDetail.vue): the net, whether it adds up, its lines, the cumulative figures and what the
/// company pays on top.
struct PayslipDetail: View {
  let p: Payslip
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var confirmDelete = false
  @State private var pdf: URL?
  @State private var rereading = false
  @State private var pickingPDF = false
  @State private var comparing: Payslip?

  func showPDF() { Task { await model.run { pdf = try await model.store.pdf(for: p.id) } } }

  var earnings: [PayslipItem] { p.items.filter { $0.earning != 0 } }
  var deductions: [PayslipItem] { p.items.filter { $0.deduction != 0 } }
  var employer: [EmployerLine] { p.employer.filter { $0.amount != 0 } }

  var body: some View {
    List {
      Section {
        VStack(alignment: .leading, spacing: 6) {
          Text("Líquido a percibir").font(.subheadline).foregroundStyle(.secondary)
          FlexStack(alignment: .firstTextBaseline) {
            AmountText(p.net).font(.system(.largeTitle, design: .rounded, weight: .bold))
            Spacer()
            if p.status == .ok {
              Label("Cuadra", systemImage: "checkmark").font(.caption.weight(.medium)).foregroundStyle(.green)
                .padding(.horizontal, 8).padding(.vertical, 3).background(.green.opacity(0.12), in: .capsule)
            }
          }
          if let k = p.kind, k != "Ordinaria" { Text(kindName(k)).font(.caption).foregroundStyle(.secondary) }
        }
        FlexStack {
          tile("Bruto", eur(p.gross))
          tile("Deducciones", p.ded < 0 ? "+" + eur(-p.ded) : "−" + eur(p.ded))
          tile("Retención IRPF", pct(p.rate))
        }
      }
      if let theirs = model.store.conflicts[p.id] {
        Section {
          Label {
            VStack(alignment: .leading, spacing: 6) {
              Text("Cambiada en otro dispositivo").fontWeight(.semibold)
              Text("La cambiaste aquí y en otro sitio a la vez. Elige con qué versión te quedas.")
                .font(.subheadline).foregroundStyle(.secondary)
              Button("Comparar las dos versiones") { comparing = theirs }.buttonStyle(.bordered)
            }
          } icon: { Image(systemName: "arrow.triangle.branch").foregroundStyle(.orange) }
        }
      }
      if p.status != .ok {
        Section {
          Label {
            VStack(alignment: .leading, spacing: 2) {
              Text("Revisa esta nómina").fontWeight(.semibold)
              Text("\(p.note ?? String(localized: "No cuadra")). No cuenta como fiable hasta que cuadre: prueba «Releer» con otro modelo.")
                .font(.subheadline).foregroundStyle(.secondary)
            }
          } icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
        }
      }
      Section("Devengos") {
        ForEach(Array(earnings.enumerated()), id: \.offset) { _, x in line(Text(x.concept), x.earning) }
        line(Text("Total devengado"), p.gross, bold: true)
      }
      Section("Deducciones") {
        ForEach(Array(deductions.enumerated()), id: \.offset) { _, x in line(Text(x.concept), x.deduction, minus: true) }
        line(Text("Total deducciones"), p.ded, bold: true, minus: true)
      }
      Section { line(Text("Líquido"), p.net, bold: true) }
      let facts: [(LocalizedStringKey, Double)] = [("Base de cotización", p.ssbase), ("Cotización acumulada", p.ssacc), ("Base IRPF acumulada", p.taxbaseacc),
                   ("Retención IRPF acumulada", p.taxacc), ("Plan de pensiones (empresa)", p.pensionMonthly)].filter { $0.1 != 0 }
      if !facts.isEmpty {
        Section { ForEach(Array(facts.enumerated()), id: \.offset) { _, f in line(Text(f.0), f.1) } }
      }
      if !employer.isEmpty {
        Section {
          ForEach(Array(employer.enumerated()), id: \.offset) { _, e in
            line(Text(e.name.replacing(#/\s*\(Informativo\)/#.ignoresCase(), with: "")), e.amount)
          }
        } header: {
          Text("Cotiza la empresa · \(eur(sum(employer) { $0.amount }))").privateAmount()
        } footer: {
          Text("Lo paga tu empresa aparte: no sale de tu sueldo.")
        }
      }
    }
    .navigationTitle("Nómina de \(periodName(p))")
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .sheet(item: $comparing) { theirs in ConflictSheet(mine: p, theirs: theirs) }
    .toolbar {
      ToolbarItem {
        Menu {
          if p.hasPdf == true {
            Button("Ver", systemImage: "eye") { showPDF() }
            Button("Reemplazar…", systemImage: "arrow.triangle.2.circlepath") { pickingPDF = true }
          } else {
            Button("Añadir PDF", systemImage: "doc.badge.plus") { pickingPDF = true }
          }
        } label: {
          Label("PDF", systemImage: p.hasPdf == true ? "doc.richtext" : "doc.badge.plus")
        } primaryAction: {
          if p.hasPdf == true { showPDF() } else { pickingPDF = true }
        }
        .help(p.hasPdf == true ? "Ver PDF" : "Añadir PDF")
      }
      ToolbarItemGroup(placement: .secondaryAction) {
        Button("Anterior", systemImage: "chevron.up") { model.stepPayslip(-1) }
        Button("Siguiente", systemImage: "chevron.down") { model.stepPayslip(1) }
      }
      if p.hasPdf == true {
        ToolbarItem {
          Menu {
            Button("Con la IA de siempre") { Task { rereading = true; await model.reread(p, with: nil); rereading = false } }
            Divider()
            ForEach(EngineID.allCases, id: \.self) { id in
              Button(id.label) { Task { rereading = true; await model.reread(p, with: id); rereading = false } }
            }
          } label: {
            if rereading { ProgressView().controlSize(.small) } else { Label("Releer", systemImage: "arrow.clockwise.circle") }
          }
          .disabled(rereading)
          .help("Releer")
        }
      }
      ToolbarItem {
        Button("Eliminar", systemImage: "trash", role: .destructive) { confirmDelete = true }
      }
    }
    .quickLookPreview($pdf)
    .fileImporter(isPresented: $pickingPDF, allowedContentTypes: [.pdf]) { result in
      guard case .success(let url) = result else { return }
      let ok = url.startAccessingSecurityScopedResource()
      defer { if ok { url.stopAccessingSecurityScopedResource() } }
      guard let data = try? Data(contentsOf: url) else { return }
      Task { rereading = true; await model.replacePDF(p, data: data, fileName: url.lastPathComponent); rereading = false }
    }
    .onChange(of: model.pdfRequest) { if p.hasPdf == true { showPDF() } }
    .onChange(of: model.rereadRequest) { if p.hasPdf == true, !rereading { Task { rereading = true; await model.reread(p, with: nil); rereading = false } } }
    .confirmationDialog("¿Eliminar la nómina de \(periodName(p))? No se puede deshacer.", isPresented: $confirmDelete, titleVisibility: .visible) {
      Button("Eliminar", role: .destructive) {
        Task {
          await model.run(String(localized: "Nómina eliminada")) { try await model.store.delete(payslip: p.id) }
          model.openPayslip = nil
        }
      }
    }
  }

  func tile(_ label: LocalizedStringKey, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(label).font(.caption).foregroundStyle(.secondary)
      Text(value).font(.subheadline.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).privateAmount()
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }

  /// `label`: `Text(concept)` for what the payslip says, a key for the app's own words.
  func line(_ label: Text, _ v: Double, bold: Bool = false, minus: Bool = false) -> some View {
    FlexStack(alignment: .firstTextBaseline) {
      label.fontWeight(bold ? .semibold : .regular)
      Spacer(minLength: 12)
      AmountText(minus ? -v : v, format: { minus && $0 != 0 ? "−" + eur(-$0) : eur($0) }).fontWeight(bold ? .semibold : .regular)
    }
    .accessibilityElement(children: .combine)
  }
}

/// A payslip changed on two devices (DATA_AND_SYNC.md, "Conflicts"): both versions side by side, each with
/// "Usar esta".
private struct ConflictSheet: View {
  let mine, theirs: Payslip
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      ScrollView {
        HStack(alignment: .top, spacing: 12) {
          column("En este dispositivo", mine, keepMine: true)
          column("En el servidor", theirs, keepMine: false)
        }
        .padding()
      }
      .navigationTitle("Dos versiones")
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } } }
    }
    .macSheet(width: 640, height: 520)
  }

  func column(_ title: LocalizedStringKey, _ p: Payslip, keepMine: Bool) -> some View {
    let other = keepMine ? theirs : mine
    return VStack(alignment: .leading, spacing: 8) {
      Text(title).font(.headline)
      row("Periodo", periodName(p), periodName(other))
      row("Tipo de nómina", kindName(p.kind ?? "Ordinaria"), kindName(other.kind ?? "Ordinaria"))
      row("Bruto", eur(p.gross), eur(other.gross))
      row("Deducciones", eur(p.ded), eur(other.ded))
      row("Líquido", eur(p.net), eur(other.net))
      row("IRPF", pct(p.rate), pct(other.rate))
      row("Conceptos", "\(p.items.count)", "\(other.items.count)")
      if let note = p.note, !note.isEmpty { row("Nota", note, other.note ?? "") }
      Button("Usar esta") {
        Task { await model.run { try await model.store.resolve(conflict: mine.id, keepMine: keepMine) }; dismiss() }
      }
      .buttonStyle(.borderedProminent).padding(.top, 4)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding().background(Color.card, in: .rect(cornerRadius: 14))
  }

  /// A figure, marked when the other version has a different one.
  func row(_ label: LocalizedStringKey, _ value: String, _ other: String) -> some View {
    VStack(alignment: .leading, spacing: 1) {
      Text(label).font(.caption).foregroundStyle(.secondary)
      Text(value).fontWeight(value == other ? .regular : .semibold).foregroundStyle(value == other ? Color.primary : Color.orange)
        .privateAmount()
    }
    .accessibilityElement(children: .combine)
    .accessibilityHint(value == other ? "" : "Distinto en la otra versión")
  }
}
