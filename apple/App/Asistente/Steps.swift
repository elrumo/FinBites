import FinanceCore
import FinanceUI
import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Above an answer (AssistantSteps.vue): the data it was given, its reasoning, and each tool call with what came back.
struct StepsView: View {
  let steps: [JSONValue]
  let thinking: Bool
  @Environment(AppModel.self) private var model

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      ForEach(Array(steps.enumerated()), id: \.offset) { _, s in
        switch s["type"]?.string {
        case "context": context(s)
        case "reasoning":
          DisclosureGroup { Text(s["text"]?.string ?? "").font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
            label: { Label("Razonamiento", systemImage: "brain").font(.caption) }
        case "tool": tool(s)
        default: EmptyView()
        }
      }
      if thinking {
        HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Pensando…").font(.caption).foregroundStyle(.secondary) }
      }
    }
    .foregroundStyle(.secondary)
  }

  func context(_ s: JSONValue) -> some View {
    let ps = s["payslips"]?.array ?? []
    let company = s["company"]?["symbol"]?.string
    return DisclosureGroup {
      VStack(alignment: .leading, spacing: 2) {
        ForEach(Array(ps.enumerated()), id: \.offset) { _, p in
          Button(period(p)) {
            if let id = p["id"]?.string, let slip = model.store.payslips.first(where: { $0.id == id }) { model.open(slip) }
          }
          .buttonStyle(.borderless).font(.caption)
        }
      }
    } label: {
      let slips = String(localized: "Tus \(ps.count) nóminas")
      Label((company.map { String(localized: "\(slips) y la cotización de \($0)") } ?? slips)
            + (ps.isEmpty ? "" : " · \(period(ps[0])) – \(period(ps[ps.count - 1]))"), systemImage: "doc.on.doc")
        .font(.caption)
    }
  }

  /// A context payslip's month and year in the person's language; the label it was saved with once it's gone.
  func period(_ p: JSONValue) -> String {
    model.store.payslips.first { $0.id == p["id"]?.string }.map { periodName($0) } ?? p["label"]?.string ?? ""
  }

  static let icons = ["cotizacion": "chart.xyaxis.line", "buscar_valor": "magnifyingglass", "guardar_renta": "square.and.arrow.down",
                      "normativa_renta": "scalemass", "guardar_memoria": "brain"]

  func tool(_ s: JSONValue) -> some View {
    let name = s["name"]?.string ?? "", a = s["args"] ?? [:], r = s["result"].flatMap { $0.isNull ? nil : $0 }
    return DisclosureGroup {
      VStack(alignment: .leading, spacing: 2) {
        let asked = (a.object?.map { "\($0.key): \($0.value.string ?? $0.value.stringify())" }.joined(separator: " · ")).flatMap { $0.isEmpty ? nil : $0 } ?? "—"
        Text("Consulta: \(asked)")
        if let r { Text("Resultado: \(String((r["error"]?.string ?? r.stringify()).prefix(600)))") }
      }
      .font(.caption2).textSelection(.enabled)
    } label: {
      HStack(spacing: 6) {
        if r == nil { ProgressView().controlSize(.mini) } else { Image(systemName: Self.icons[name] ?? "wrench") }
        Text(Self.title(name, a)).font(.caption)
        if let r { Text(Self.suffix(name, r)).font(.caption).foregroundStyle(.tertiary) }
      }
    }
  }

  /// The web's titles ("Cotización de X", "Búsqueda de «t»", "Datos de tu renta Y", "Normativa IRPF Y").
  static func title(_ name: String, _ a: JSONValue) -> String {
    let sym = (a["simbolo"]?.string ?? "").uppercased()
    switch name {
    case "cotizacion":
      if let m = sym.wholeMatch(of: #/([A-Z]{3})([A-Z]{3})=X/#) { return String(localized: "Tipo de cambio \(String(m.1)) → \(String(m.2))") }
      return String(localized: "Cotización de \(a["simbolo"]?.string ?? "")")
    case "buscar_valor": return String(localized: "Búsqueda de «\(a["texto"]?.string ?? "")»")
    case "guardar_renta": return String(localized: "Datos de tu renta \(a["ejercicio"].map(jsString) ?? "")")
    case "normativa_renta": return String(localized: "Normativa IRPF \(a["ejercicio"].map(jsString) ?? "")")
    case "guardar_memoria":
      return a["borrar"]?.bool == true ? String(localized: "Olvidar un dato") : String(localized: "Recordar «\(a["texto"]?.string ?? a["valor"].map(jsString) ?? "")»")
    default: return name
    }
  }

  static func suffix(_ name: String, _ r: JSONValue) -> String {
    if let e = r["error"]?.string { return e }
    switch name {
    case "cotizacion": return [r["price"]?.number.map { esNumber($0, min: 2, max: 4) + " " + (r["currency"]?.string ?? "") }, r["fuente"]?.string].compactMap { $0 }.joined(separator: " · ")
    case "buscar_valor": return String(localized: "\(r["resultados"]?.array?.count ?? 0) resultados")
    case "guardar_renta": return String(localized: "guardados", comment: "Tus datos de la renta, guardados")
    case "guardar_memoria": return r["borrado"]?.bool == true ? String(localized: "quitado de tu memoria") : String(localized: "guardado en tu memoria")
    case "normativa_renta": return String(localized: "\(r["fuentes"]?.array?.count ?? 0) fuentes oficiales")
    default: return ""
    }
  }
}

enum Pasteboard {
  static func copy(_ s: String) {
    #if os(iOS)
    UIPasteboard.general.string = s
    #else
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(s, forType: .string)
    #endif
  }
}

/// Photos for the AI: long side ≤ `longSide` px, JPEG 0.85.
enum ImageScaler {
  static func jpeg(_ data: Data, longSide: CGFloat) -> Data? {
    #if os(iOS)
    guard let img = UIImage(data: data) else { return nil }
    let scale = min(1, longSide / max(img.size.width, img.size.height))
    let size = CGSize(width: img.size.width * scale, height: img.size.height * scale)
    return UIGraphicsImageRenderer(size: size).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }.jpegData(compressionQuality: 0.85)
    #else
    guard let img = NSImage(data: data), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
    let scale = min(1, longSide / CGFloat(max(cg.width, cg.height)))
    let w = Int(CGFloat(cg.width) * scale), h = Int(CGFloat(cg.height) * scale)
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
    guard let out = ctx.makeImage() else { return nil }
    return NSBitmapImageRep(cgImage: out).representation(using: .jpeg, properties: [.compressionFactor: 0.85])
    #endif
  }
}
