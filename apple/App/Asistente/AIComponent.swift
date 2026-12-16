import FinanceCore
import FinanceServer
import FinanceUI
import SwiftUI
import WebKit

/// A ```vue fence (AiComponent.vue): the AI's Vue 3 component in a web view that can't reach the network or keep
/// anything (AI.md, "What the UI renders"). It gets `data` = { payslips, years, shares } and asks for quotes with
/// `quote(symbol)`, answered here by MarketClient. `shares` are Tus acciones' lots, with the ESPP discount from the
/// memories, so the AI's figures match the app's.
struct AIComponentView: View {
  let code: String
  let streaming: Bool
  @Environment(AppModel.self) private var model
  @Environment(\.colorScheme) private var scheme
  @State private var height: CGFloat = 160

  var body: some View {
    if streaming || Self.vue.isEmpty {
      RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.5)).frame(height: 160)
    } else {
      ComponentWebView(html: page, height: $height)
        .frame(height: height)
        .privateAmount()
        .accessibilityLabel("Componente creado por la IA")
    }
  }

  /// Vue's browser build, template compiler included (`node_modules/vue/dist/vue.global.prod.js`).
  static let vue = Bundle.main.url(forResource: "vue.global.prod", withExtension: "js")
    .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""

  /// The theme's colours under the names the prompt gives them.
  var vars: String {
    let dark = scheme == .dark
    let c = [
      "text": dark ? "#f2f2f7" : "#1c1c1e", "muted": dark ? "#98989f" : "#6c6c70",
      "border": dark ? "#38383a" : "#e5e5ea", "bg-elevated": dark ? "#2c2c2e" : "#f2f2f7",
      "primary": dark ? "#60a5fa" : "#1d4ed8",
      "chart-1": "#10b981", "chart-2": "#0ea5e9", "chart-3": "#f59e0b", "chart-4": "#8b5cf6", "chart-5": "#94a3b8",
      "chart-6": "#fb7185",
    ]
    return c.map { "--\($0.key):\($0.value)" }.joined(separator: ";") + ";color-scheme:\(dark ? "dark" : "light")"
  }

  var page: String {
    let ls = model.lots
    let shares: JSONValue = ["discount": .number(model.discount ?? 0), "lots": .array(ls.map(\.json)),
                             "years": .array(holdingsByYear(ls).map { .object(JSONObject([("year", JSONValue($0.year))] + quoted($0.holding, model.quote).fields)) })]
    let data: JSONValue = ["payslips": .array(model.store.payslips.map(\.json)), "years": yearSummaries(model.store.payslips), "shares": shares]
    let json = { (v: JSONValue) in v.stringify().replacingOccurrences(of: "</", with: "<\\/") }
    return """
    <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval'; style-src 'unsafe-inline'; img-src data:">
    <style>:root{\(vars)}body{display:flow-root;margin:0;font:15px/1.5 -apple-system,system-ui,sans-serif;color:var(--text);background:transparent}#err{color:var(--muted);font-size:13px}</style>
    </head><body><div id="app"></div>
    <script>\(Self.vue.replacingOccurrences(of: "</script", with: "<\\/script", options: .caseInsensitive))</script>
    <script>(\(Self.runner))(\(json(.string(code))), \(json(data)))</script></body></html>
    """
  }

  /// AiComponent.vue's runner, with WebKit's message handler in place of postMessage.
  static let runner = #"""
  function (code, data) {
    const block = (tag, greedy) => (new RegExp(`<${tag}\\b[^>]*>([\\s\\S]${greedy ? '*' : '*?'})</${tag}>`).exec(code) || [])[1] || ''
    const fail = (e) => {
      const p = document.createElement('p')
      p.id = 'err'
      p.textContent = 'No se pudo mostrar este componente: ' + ((e && e.message) || e)
      document.getElementById('app').replaceChildren(p)
    }
    const native = window.webkit.messageHandlers.fb
    window.quote = (symbol) => native.postMessage({ type: 'quote', symbol: String(symbol) })
    new ResizeObserver(() => native.postMessage({ type: 'height', height: Math.ceil(document.body.getBoundingClientRect().height) })).observe(document.body)
    const style = document.createElement('style')
    style.textContent = block('style')
    document.head.append(style)
    try {
      const src = block('script')
        .replace(/import\s*\{([^}]*)\}\s*from\s*['"]vue['"];?/g, (_, names) => `const {${names.replace(/\s+as\s+/g, ': ')}} = Vue;`)
        .replace(/export\s+default/, 'return')
      const options = Object.assign({ props: ['data'] }, src.trim() ? new Function('Vue', 'quote', src)(Vue, window.quote) : {})
      const template = block('template', true)
      if (template) options.template = template
      const app = Vue.createApp(options, { data })
      app.config.errorHandler = fail
      app.mount('#app')
    } catch (e) { fail(e) }
  }
  """#
}

#if os(iOS)
private typealias Representable = UIViewRepresentable
#else
private typealias Representable = NSViewRepresentable
#endif

/// The web view: no data store, every network load blocked, no navigation away, and one message handler (`fb`) for
/// quotes and the content's height.
private struct ComponentWebView: Representable {
  let html: String
  @Binding var height: CGFloat

  func makeCoordinator() -> Coordinator { Coordinator(height: $height) }

  #if os(iOS)
  func makeUIView(context: Context) -> WKWebView { make(context.coordinator) }
  func updateUIView(_ web: WKWebView, context: Context) { context.coordinator.load(html, in: web) }
  #else
  func makeNSView(context: Context) -> WKWebView { make(context.coordinator) }
  func updateNSView(_ web: WKWebView, context: Context) { context.coordinator.load(html, in: web) }
  #endif

  func make(_ coordinator: Coordinator) -> WKWebView {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    config.userContentController.addScriptMessageHandler(coordinator, contentWorld: .page, name: "fb")
    let web = WKWebView(frame: .zero, configuration: config)
    web.navigationDelegate = coordinator
    #if os(iOS)
    web.isOpaque = false
    web.backgroundColor = .clear
    web.scrollView.isScrollEnabled = false
    #else
    web.setValue(false, forKey: "drawsBackground")
    #endif
    return web
  }

  @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandlerWithReply {
    let height: Binding<CGFloat>
    var loaded: String?
    init(height: Binding<CGFloat>) { self.height = height }

    /// Every network load blocked, on top of the page's CSP (compiled once). One rule per scheme: url-filter has no `|`.
    static var rules: WKContentRuleList?
    static let blockList = "[" + ["^https?:", "^wss?:", "^ftp:", "^file:", "^blob:"]
      .map { #"{"trigger":{"url-filter":"\#($0)"},"action":{"type":"block"}}"# }.joined(separator: ",") + "]"

    func load(_ html: String, in web: WKWebView) {
      guard html != loaded else { return }
      loaded = html
      Task {
        if Self.rules == nil {
          Self.rules = try? await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "finbites-no-network",
            encodedContentRuleList: Self.blockList)
        }
        // No load at all without the block list: the component stays an empty box.
        guard let rules = Self.rules else { return }
        web.configuration.userContentController.removeAllContentRuleLists()
        web.configuration.userContentController.add(rules)
        web.loadHTMLString(html, baseURL: nil)
      }
    }

    /// Only the page itself: links, redirects and new windows go nowhere.
    func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
      action.request.url?.scheme == "about" ? .allow : .cancel
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
      let body = message.body as? [String: Any] ?? [:]
      switch body["type"] as? String {
      case "height":
        height.wrappedValue = min(max(CGFloat((body["height"] as? Double) ?? 0), 16), 2000)
        return (nil, nil)
      case "quote":
        do {
          let q = try await MarketClient.shared.quote(String((body["symbol"] as? String ?? "").prefix(20)))
          return (try JSONSerialization.jsonObject(with: JSONEncoder().encode(q)), nil)
        } catch {
          return (nil, (error as? LocalizedError)?.errorDescription ?? "No se pudo consultar la cotización")
        }
      default:
        return (nil, nil)
      }
    }
  }
}
