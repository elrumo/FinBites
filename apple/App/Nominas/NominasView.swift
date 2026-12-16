import FinanceCore
import FinanceData
import FinanceUI
import SwiftUI
import UniformTypeIdentifiers

/// Nóminas (nominas.vue): the year's payslips, their totals, export, and each one's detail.
struct NominasView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.isCompact) private var compact

  var body: some View {
    @Bindable var model = model
    NavigationSplitView {
      Group {
        if model.store.payslips.isEmpty {
          NoDataView()
        } else {
          PayslipList(selection: $model.openPayslip)
        }
      }
      .dataScreen("Nóminas", subtitle: model.store.payslips.isEmpty ? "" : "Tus nóminas de \(model.year.map { String($0) } ?? "")")
      .navigationSplitViewColumnWidth(min: 320, ideal: 420)
    } detail: {
      if let id = model.openPayslip, let p = model.store.payslips.first(where: { $0.id == id }) {
        PayslipDetail(p: p)
      } else if !model.store.payslips.isEmpty {
        ContentUnavailableView("Elige una nómina", systemImage: "doc.text", description: Text("Abre una para ver sus conceptos."))
      }
    }
  }
}

private struct PayslipList: View {
  @Binding var selection: String?
  @Environment(AppModel.self) private var model
  @State private var exporting: ExportFile?
  @State private var search = ""

  var body: some View {
    let q = search.trimmingCharacters(in: .whitespaces).lowercased()
    let list = q.isEmpty ? model.list : model.list.filter { p in
      MONTHS[p.month - 1].lowercased().contains(q) || (p.kind ?? "").lowercased().contains(q)
        || p.items.contains { $0.concept.lowercased().contains(q) }
    }
    let review = list.filter { $0.status != .ok }.count
    List(selection: $selection) {
      Section {
        HStack {
          total("Bruto", sum(list) { $0.gross })
          total("Líquido", sum(list) { $0.net })
        }
        if review > 0 {
          Label {
            VStack(alignment: .leading, spacing: 2) {
              Text(review == 1 ? "Una nómina no cuadra" : "\(review) nóminas no cuadran").fontWeight(.medium)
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
        }
      }
    }
    .searchable(text: $search, prompt: "Mes, tipo o concepto")
    .overlay { if list.isEmpty && !q.isEmpty { ContentUnavailableView.search(text: search) } }
    .toolbar {
      ToolbarItem {
        Menu {
          Button("CSV (Excel)", systemImage: "tablecells") {
            exporting = ExportFile(data: exportCSV(model.store.payslips), type: .commaSeparatedText, name: "nominas.csv")
          }
          Button("JSON (copia completa)", systemImage: "curlybraces") {
            exporting = ExportFile(data: exportJSON(model.store.payslips), type: .json, name: "nominas.json")
          }
        } label: {
          Label("Exportar", systemImage: "square.and.arrow.down")
        }
        .disabled(model.store.payslips.isEmpty)
      }
    }
    .fileExporter(isPresented: Binding(get: { exporting != nil }, set: { if !$0 { exporting = nil } }), document: exporting,
                  contentType: exporting?.type ?? .json, defaultFilename: exporting?.name) { result in
      if case .failure(let e) = result { model.toast = Toast(text: e.localizedDescription, isError: true) }
    }
  }

  func total(_ label: String, _ v: Double) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(label).font(.caption).foregroundStyle(.secondary)
      AmountText(v).font(.headline)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

private struct PayslipRow: View {
  let p: Payslip
  var body: some View {
    HStack(spacing: 12) {
      Text(MONTHS[p.month - 1].prefix(3))
        .font(.caption2.weight(.semibold)).textCase(.uppercase)
        .frame(width: 40, height: 40)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10))
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 4) {
          Text(periodLabel(p)).fontWeight(.medium)
          if p.status != .ok { Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange).accessibilityLabel("Revisar") }
          if p.hasPdf == true { Image(systemName: "paperclip").font(.caption).foregroundStyle(.tertiary).accessibilityLabel("Con PDF") }
        }
        Text((p.kind.map { $0 != "Ordinaria" ? "\($0) · " : "" } ?? "") + "IRPF \(pct(p.rate))")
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
}
