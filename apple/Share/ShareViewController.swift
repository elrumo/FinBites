import UIKit
import UniformTypeIdentifiers

/// Share sheet → FinBites: copies the PDFs into the App Group's inbox, which the app reads into its upload queue the
/// next time it's open. A share extension can't open its app, so it says where they went.
final class ShareViewController: UIViewController {
  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    let label = UILabel()
    label.text = String(localized: "Guardando en FinBites…")
    label.font = .preferredFont(forTextStyle: .headline)
    label.numberOfLines = 0
    label.textAlignment = .center
    label.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(label)
    NSLayoutConstraint.activate([
      label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
      label.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -40),
    ])
    Task {
      let n = await save()
      label.text = switch n {
      case nil: String(localized: "Esta instalación de FinBites no puede recibir PDFs: le falta su App Group.")
      case 0: String(localized: "No hay ningún PDF que guardar.")
      case let n?: String(localized: "Listo: abre FinBites para leer las \(n) nóminas.")
      }
      try? await Task.sleep(for: .seconds(n == nil ? 3 : 1.2))
      extensionContext?.completeRequest(returningItems: nil)
    }
  }

  /// nil: no App Group (a build signed without it), so nowhere the app could read them from.
  private func save() async -> Int? {
    guard let inbox = Snapshot.inbox else { return nil }
    try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
    let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
    var n = 0
    for p in providers where p.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) {
      let ok = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
        _ = p.loadFileRepresentation(for: .pdf) { url, _, _ in
          guard let url else { return done.resume(returning: false) }
          let to = inbox.appending(path: UUID().uuidString + "_" + url.lastPathComponent)
          done.resume(returning: (try? FileManager.default.copyItem(at: url, to: to)) != nil)
        }
      }
      if ok { n += 1 }
    }
    return n
  }
}
