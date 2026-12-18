import FinanceCore
import FinanceData
import FinanceUI
import SwiftUI
import UniformTypeIdentifiers

/// Nóminas (nominas.vue): the year's payslips, their totals, export, and each one's detail.
struct NominasView: View {
  /// iPhone: pushed from Sueldo, with the payslip pushed on top.
  var embedded = false
  @Environment(AppModel.self) private var model

  var body: some View {
    @Bindable var model = model
    if embedded {
      list.navigationDestination(item: $model.openPayslip) { id in
        if let p = model.store.payslips.first(where: { $0.id == id }) { PayslipDetail(p: p) }
      }
    } else {
      NavigationStack {
        #if os(macOS)
        // In the window's inspector (MacRootView): an inspector here would sit in the section's compositing group.
        list
        #else
        list.inspector(isPresented: Binding(get: { model.openPayslip != nil }, set: { if !$0 { model.openPayslip = nil } })) {
          Group {
            if let id = model.openPayslip, let p = model.store.payslips.first(where: { $0.id == id }) { PayslipDetail(p: p) }
          }
          .inspectorColumnWidth(min: 360, ideal: 440, max: 640)
        }
        #endif
      }
    }
  }

  var list: some View {
    @Bindable var model = model
    return Group {
      if model.store.payslips.isEmpty { NoDataView() } else { PayslipList(selection: $model.openPayslip) }
    }
    .dataScreen(String(localized: "Nóminas"), subtitle: model.store.payslips.isEmpty ? "" : String(localized: "Tus nóminas de \(model.year.map { String($0) } ?? "")"))
  }
}

private struct PayslipList: View {
  @Binding var selection: String?
  @Environment(AppModel.self) private var model
  @Environment(\.openWindow) private var openWindow
  @Environment(\.supportsMultipleWindows) private var multipleWindows
  @Environment(\.isCompact) private var compact
  @State private var search = ""
  @State private var order = [KeyPathComparator(\Payslip.period)]

  var body: some View {
    let q = search.trimmingCharacters(in: .whitespaces).lowercased()
    let list = q.isEmpty ? model.list : model.list.filter { p in
      monthName(p.month).lowercased().contains(q) || kindName(p.kind ?? "").lowercased().contains(q)
        || p.items.contains { $0.concept.lowercased().contains(q) }
    }
    let review = list.filter { $0.status != .ok }.count
    Group {
      if compact { rows(list, review: review) } else { table(list, review: review) }
    }
    #if os(iOS)
    .searchable(text: $search, prompt: "Mes, tipo o concepto")
    .overlay { if list.isEmpty && !q.isEmpty { ContentUnavailableView.search(text: search) } }
    .toolbar { ToolbarItem { exportMenu } }
    #endif
  }

  /// In the toolbar on iPhone and iPad, over the table on the Mac (its window keeps the same toolbar on every section).
  var exportMenu: some View {
    Menu {
      Button("CSV (Excel)", systemImage: "tablecells") {
        model.exporting = .csv(model.store.payslips)
      }
      Button("JSON (copia completa)", systemImage: "curlybraces") {
        model.exporting = .json(model.store.payslips)
      }
    } label: {
      Label("Exportar", systemImage: "square.and.arrow.down")
    }
    .disabled(model.store.payslips.isEmpty)
    .help("Exportar")
  }

  /// Mac and iPad (DESIGN.md › Nóminas): sortable columns, totals in a footer; on the Mac, the totals as tiles over
  /// the table in a card.
  func table(_ list: [Payslip], review: Int) -> some View {
    let table = Table(list.sorted(using: order), selection: $selection, sortOrder: $order) {
      TableColumn("Periodo", value: \.period) { p in
        HStack(spacing: 4) {
          Text(periodName(p))
          if let k = p.kind, k != "Ordinaria" { Text(kindName(k)).foregroundStyle(.secondary) }
          if model.store.conflicts[p.id] != nil { Image(systemName: "arrow.triangle.branch").foregroundStyle(.orange).accessibilityLabel("Cambiada en otro dispositivo") }
        }
      }
      .width(min: 140, ideal: 180)
      TableColumn("Bruto", value: \.gross) { AmountText($0.gross) }
        .width(min: 84, ideal: 100)
      TableColumn("Deducciones", value: \.ded) { p in
        AmountText(p.ded, format: { $0 < 0 ? "+" + eur(-$0) : "−" + eur($0) })
      }
      .width(min: 84, ideal: 100)
      TableColumn("Líquido", value: \.net) { AmountText($0.net).fontWeight(.semibold) }
        .width(min: 84, ideal: 100)
      TableColumn("IRPF %", value: \.rate) { Text(pct($0.rate)).monospacedDigit() }
        .width(min: 56, ideal: 64)
      TableColumn("Estado", value: \.reviewRank) { p in
        if p.status == .ok {
          Label("Cuadra", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        } else {
          Label("Revisar", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
      }
      .width(min: 84, ideal: 96)
      TableColumn("PDF") { p in
        if p.hasPdf == true { Image(systemName: "paperclip").foregroundStyle(.secondary).accessibilityLabel("Con PDF") }
      }
      .width(40)
    }
    .frame(minWidth: 560)
    .contextMenu(forSelectionType: String.self) { ids in
      if multipleWindows, let id = ids.first { Button("Abrir en una ventana nueva", systemImage: "macwindow.badge.plus") { openWindow(value: id) } }
    }
    #if os(macOS)
    let gross = sum(list) { $0.gross }, net = sum(list) { $0.net }
    return VStack(spacing: 16) {
      CardRow {
        Tile(title: "Bruto", icon: "banknote") { AmountText(gross) } detail: { Text("\(list.count) nóminas") }
        Tile(title: "Deducciones", icon: "minus.circle", tint: .orange) { AmountText(sum(list) { $0.ded }) }
        Tile(title: "Líquido", icon: "checkmark.seal", tint: .green) { AmountText(net) } detail: {
          if gross > 0 { Text(pct(net / gross * 100)) }
        }
        Tile(title: "Estado", icon: review > 0 ? "exclamationmark.triangle" : "checkmark.circle", tint: review > 0 ? .orange : .green) {
          if review > 0 { Text("\(review) por revisar") } else { Text("Cuadra") }
        }
      }
      VStack(spacing: 0) {
        HStack {
          SearchField(text: $search, prompt: String(localized: "Mes, tipo o concepto")).frame(maxWidth: 280)
          Spacer()
          exportMenu.labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        Divider()
        table.scrollContentBackground(.hidden)
          .overlay { if list.isEmpty && !search.trimmingCharacters(in: .whitespaces).isEmpty { ContentUnavailableView.search(text: search) } }
      }
      .cardPanel()
    }
    .padding(16)
    .canvasBackground()
    #else
    return table.safeAreaInset(edge: .bottom) {
      // Narrow: the review count and the gross go first.
      ViewThatFits(in: .horizontal) {
        footer(list, review: review, full: true)
        footer(list, review: review, full: false)
      }
      .lineLimit(1)
      .padding(.horizontal).padding(.vertical, 10)
      .background(.bar)
    }
    #endif
  }

  func footer(_ list: [Payslip], review: Int, full: Bool) -> some View {
    HStack(spacing: 16) {
      Text("Total \(model.year.map { String($0) } ?? "")").fontWeight(.semibold)
      if full, review > 0 {
        Label("\(review) por revisar", systemImage: "exclamationmark.triangle.fill")
          .foregroundStyle(.orange).font(.subheadline)
      }
      Spacer(minLength: 8)
      if full {
        Text("Bruto").foregroundStyle(.secondary)
        AmountText(sum(list) { $0.gross })
      }
      Text("Líquido").foregroundStyle(.secondary)
      AmountText(sum(list) { $0.net }).fontWeight(.semibold)
    }
    .fixedSize(horizontal: !full, vertical: false)
  }

  func rows(_ list: [Payslip], review: Int) -> some View {
    List(selection: $selection) {
      Section {
        FlexStack {
          total("Bruto", sum(list) { $0.gross })
          total("Líquido", sum(list) { $0.net })
        }
        if review > 0 {
          Label {
            VStack(alignment: .leading, spacing: 2) {
              Text("\(review) nóminas no cuadran").fontWeight(.medium)
              Text("Ábrela para ver qué falla y léela de nuevo con otro modelo.").font(.caption).foregroundStyle(.secondary)
            }
          } icon: {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
          }
        }
      }
      Section("Nóminas") {
        ForEach(list) { p in
          PayslipRow(p: p).tag(p.id)
            .contextMenu {
              if multipleWindows { Button("Abrir en una ventana nueva", systemImage: "macwindow.badge.plus") { openWindow(value: p.id) } }
            }
        }
      }
    }
  }

  func total(_ label: LocalizedStringKey, _ v: Double) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(label).font(.caption).foregroundStyle(.secondary)
      AmountText(v).font(.headline)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

private struct PayslipRow: View {
  let p: Payslip
  @Environment(AppModel.self) private var model
  @Environment(\.dynamicTypeSize) private var size
  var conflicted: Bool { model.store.conflicts[p.id] != nil }
  var body: some View {
    FlexStack(spacing: 12) {
      if !size.isAccessibilitySize {
        Text(shortMonthName(p.month))
          .font(.caption2.weight(.semibold)).textCase(.uppercase)
          .frame(width: 40, height: 40)
          .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10))
      }
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 4) {
          Text(periodName(p)).fontWeight(.medium)
          if p.status != .ok { Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange).accessibilityLabel("Revisar") }
          if p.hasPdf == true { Image(systemName: "paperclip").font(.caption).foregroundStyle(.tertiary).accessibilityLabel("Con PDF") }
          if conflicted { Image(systemName: "arrow.triangle.branch").font(.caption).foregroundStyle(.orange).accessibilityLabel("Cambiada en otro dispositivo") }
        }
        Text(verbatim: (p.kind.map { $0 != "Ordinaria" ? kindName($0) + " · " : "" } ?? "") + String(localized: "IRPF \(pct(p.rate))"))
          .font(.caption).foregroundStyle(.secondary).lineLimit(1)
      }
      Spacer()
      VStack(alignment: .trailing, spacing: 2) {
        AmountText(p.net).fontWeight(.semibold)
        Text("de \(eur0(p.gross))").font(.caption).foregroundStyle(.secondary).privateAmount()
      }
    }
    .accessibilityElement(children: .combine)
  }
}

/// A file to save: the CSV or the JSON copy.
struct ExportFile: FileDocument {
  static let readableContentTypes: [UTType] = [.json, .commaSeparatedText]
  var data: Data
  var type: UTType = .json
  var name = "nominas.json"
  init(data: Data, type: UTType, name: String) { self.data = data; self.type = type; self.name = name }
  init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
  static func csv(_ ps: [Payslip]) -> ExportFile { ExportFile(data: exportCSV(ps), type: .commaSeparatedText, name: "nominas.csv") }
  static func json(_ ps: [Payslip]) -> ExportFile { ExportFile(data: exportJSON(ps), type: .json, name: "nominas.json") }
}

/// A payslip in its own window (iPad and Mac), to compare two side by side.
struct PayslipWindow: View {
  let id: String
  @Environment(AppModel.self) private var model

  var body: some View {
    NavigationStack {
      if let p = model.store.payslips.first(where: { $0.id == id }) {
        PayslipDetail(p: p)
      } else {
        ContentUnavailableView("Esta nómina ya no está", systemImage: "doc.text", description: Text("Se borró o cambió de cuenta."))
      }
    }
    .macSheet(width: 420, height: 520)
  }
}

/// A payslip's kind in the person's language: the ones the reading prompt names ("Ordinaria", "Paga extra"…) are in
/// the catalog; any other comes back as the payslip says it.
func kindName(_ kind: String) -> String { String(localized: String.LocalizationValue(kind)) }

extension Payslip {
  /// Sort keys for the table.
  var period: Int { year * 100 + month }
  var reviewRank: Int { status == .ok ? 0 : 1 }
}
