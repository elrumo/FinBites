import FinanceAI
import FinanceCore
import FinanceData
import FinanceServer
import Foundation
import Observation
import SwiftUI

enum AppTab: String, Hashable {
  case inicio, sueldo, nominas, renta, asistente, tableros, desglose, buscar, cuentas, movimientos, analisis, inversiones

  /// iPhone's tab bar holds five (DESIGN.md, "Navigation"); the other sections are pushed from the tab that holds them.
  var phoneHome: AppTab? {
    switch self {
    case .cuentas, .inversiones: .inicio
    case .nominas, .desglose, .renta: .sueldo
    case .tableros: .asistente
    default: nil
    }
  }
}

/// What the «Añadir» menu opens, from any screen (RootView presents it).
enum AddSheet: Identifiable {
  /// Importar extracto, into that account (nil: chosen in the sheet); `preset`, a file shared from another app with
  /// what was chosen there.
  case statement(account: String?, preset: ImportRequest? = nil)
  case bank, account
  var id: String {
    switch self {
    case .statement(let a, let p): "statement-\(a ?? "")-\(p?.fileName ?? "")"
    case .bank: "bank"
    case .account: "account"
    }
  }
}

enum Theme: String, CaseIterable, Identifiable {
  case system, light, dark
  var id: Self { self }
  var label: LocalizedStringResource { switch self { case .system: "Sistema"; case .light: "Claro"; case .dark: "Oscuro" } }
  var scheme: ColorScheme? { switch self { case .system: nil; case .light: .light; case .dark: .dark } }
}

/// The app's state (AGENTS.md): the store in use, the selected year and tab, and the device's preferences.
@MainActor @Observable
final class AppModel {
  /// Where the data lives now; the demo swaps it for a while (`previous` keeps the real one).
  var store: any FinanceStore
  var previous: (any FinanceStore)?
  var isDemo: Bool { previous != nil }

  /// On iPhone, a section that isn't a tab opens pushed onto the tab that holds it, whoever asks for it (a link, a
  /// shortcut, opening a payslip).
  var tab: AppTab = .inicio {
    didSet { if compact, let home = tab.phoneHome { pushed[home] = [tab]; tab = home } }
  }
  /// The tab bar rather than the sidebar (RootView keeps it up to date).
  var compact = false { didSet { if compact != oldValue { tab = tab } } }
  /// iPhone: what's pushed onto each tab's stack.
  var pushed: [AppTab: [AppTab]] = [:]
  /// «Añadir»'s sheet, open.
  var adding: AddSheet?
  /// Movimientos' category filter ("*": all, "": none), so «Clasificar» can open it on what has none.
  var txnCategory = "*"
  /// A movement to show selected when Movimientos opens (Inicio's latest movements on the Mac).
  var focusTxn: String?
  /// The server's `GET /api/accounts` (euro rates, bank connections, whether it can connect banks); nil on the device.
  var bankLive: JSONValue? { store is ServerStore ? accountsLive : nil }
  private var accountsLive: JSONValue?
  var canConnectBank: Bool { bankLive?["banking"]?.bool == true }
  /// The payslip open in Nóminas.
  var openPayslip: String?
  /// The account open from any screen: a sheet on iPhone and iPad (AppChrome), the inspector on the Mac (MacRootView).
  var openAccount: String?
  /// Bumped when a payment is marked recurring or not, so the screens that show them read them again.
  var recurringChanges = 0
  /// Pagos periódicos open on Inicio (its «Ver todos», or a reminder tapped).
  var showRecurring = false
  var showSettings = false
  var toast: Toast?
  /// After filing movements: their payees' other movements to file the same way (Payee.swift SimilarBanner), and
  /// whether their list is open.
  var similar: SimilarOffer?
  var similarOpen = false

  /// Device-only preferences (UserDefaults).
  var hideAmounts = UserDefaults.standard.bool(forKey: "hideAmounts") { didSet { UserDefaults.standard.set(hideAmounts, forKey: "hideAmounts") } }
  var theme = Theme(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .system {
    didSet { UserDefaults.standard.set(theme.rawValue, forKey: "theme") }
  }
  private var pickedYear: Int? = UserDefaults.standard.object(forKey: "year") as? Int {
    didSet { UserDefaults.standard.set(pickedYear, forKey: "year") }
  }

  /// Synced through iCloud's key-value store: the company's ticker.
  let settings = SyncedSettings()
  /// The ticker's quote, when there's a ticker and Yahoo answered.
  private(set) var quote: Quote?
  private(set) var quoteError: String?
  /// The ESPP plan's discount (%) from the memories (useShares), which every ESPP lot is bought at.
  var discount: Double? { memoryValue(store.memories, .esppDiscount) }
  /// Tus acciones' lots: every payslip's ESPP and RSU, at the discount and the quote (useShares).
  var lots: [Lot] {
    let f = currentFigures, d = discount ?? 0
    if let l = f.lots, l.quote == quote, l.discount == d { return l.lots }
    let lots = FinanceCore.lots(f.payslips, quote, d)
    figures?.lots = (quote, d, lots)
    return lots
  }
  /// The user's own categories (Payee.swift): the server's, or iCloud's key-value store on the device.
  var userCategories: [TxnCategory] = []
  /// What each payslip concept is (`+Salario Base` → its description), in the app's language: Concepts.swift.
  var conceptNotes: [String: String] = [:]
  @ObservationIgnored var conceptsAsked = false
  /// The work documents (on the server, without their text; on the device, whole): Concepts.swift.
  var workDocs: [WorkDoc] = []
  /// Who each payee is (Profiles.swift): the server's profiles by payee key, what it can do with them, and what's kept
  /// only on this device (every profile without a server; a contact kept off the server).
  var payeeProfiles: [String: PayeeProfile] = [:]
  var profileSupport = ProfileSupport()
  var localProfiles: [String: PayeeProfile] = [:]
  @ObservationIgnored var profilesNamed = false
  /// MemoryQuestions put off with «Ahora no», until the app opens again.
  var questionsLater: Set<MemoryKey> = []
  private(set) var quoteLoading = false

  /// Where the data lives (Ajustes › Datos), chosen in onboarding.
  enum Storage: String { case device, server }
  var storage = Storage(rawValue: UserDefaults.standard.string(forKey: "storage") ?? "") ?? .device {
    didSet { UserDefaults.standard.set(storage.rawValue, forKey: "storage") }
  }
  /// False until onboarding finishes; back to false after erasing everything, signing out or deleting the account.
  var onboarded = UserDefaults.standard.bool(forKey: "onboarded") { didSet { UserDefaults.standard.set(onboarded, forKey: "onboarded") } }
  /// The server account in server mode (its token is in the Keychain).
  var account: ServerAccount? = ServerAccount.saved {
    didSet { ServerAccount.saved = account }
  }
  /// A 401: the token is gone, so ask for the password again (the cache stays readable).
  var needsSignIn = false

  // MARK: AI

  /// Which AI reads payslips and answers (AI.md, "Choosing an engine"); the custom key is in the Keychain.
  var ai = AIPreferences.load() { didSet { ai.save() } }
  /// The server's `info`, fetched in server mode (whether it has AI).
  var serverInfo: ServerInfo?
  /// A move between modes in progress: "Copiando 23 de 41 nóminas…".
  struct Move { var done: Int; var total: Int }
  var move: Move?
  /// Privacidad › Bloquear con Face ID; `locked` until it's passed.
  /// "Componentes interactivos de la IA": ```vue fences run (on by default) or show as code.
  var aiComponents = UserDefaults.standard.object(forKey: "aiComponents") as? Bool ?? true {
    didSet { UserDefaults.standard.set(aiComponents, forKey: "aiComponents") }
  }
  var lockEnabled = UserDefaults.standard.bool(forKey: "lock") { didSet { UserDefaults.standard.set(lockEnabled, forKey: "lock") } }
  var locked = UserDefaults.standard.bool(forKey: "lock")
  /// Menu commands the screens act on (⇧⌘O, Exportar, ⌘Y, ⌘N, ⇧⌘N).
  var importingJSON = false
  var exporting: ExportFile?
  var pdfRequest = 0
  var rereadRequest = 0
  var newChatRequest = 0
  var newBoardRequest = 0
  let uploads = Uploads()
  @ObservationIgnored lazy var chatSession = ChatSession(app: self)

  static func keyAccount(_ c: CustomEndpointConfig) -> String { c.url.isEmpty ? c.provider.rawValue : c.url }

  var engines: [EngineID: any AIEngine] {
    var e: [EngineID: any AIEngine] = [.appleOnDevice: AppleOnDevice()]
    #if FB_PCC
    e[.applePrivateCloud] = ApplePrivateCloud()   // only signed with the PCC entitlement: without it, a prompt crashes
    #endif
    if let c = ai.custom, let key = Keychain.get(Keychain.ai, Self.keyAccount(c)) { e[.custom] = CustomEndpoint(config: c, key: key) }
    if storage == .server, serverInfo?.serverAI == true, let s = server { e[.server] = ServerAI(client: s.client) }
    return e
  }

  /// The router with the user's choice, or one engine first for "Reintentar con…" / "Releer".
  func router(preferring id: EngineID?) -> AIRouter {
    var prefs = ai
    if let id { prefs.primary = id }
    return AIRouter(preferences: prefs, engines: engines)
  }

  /// "Releer": the stored PDF read again, by `engine` or the usual one, replacing this payslip's figures.
  func reread(_ p: Payslip, with engine: EngineID?) async {
    await run(String(localized: "Nómina releída")) {
      let r = router(preferring: engine)
      if (await r.engines(for: .payslip).first)?.id == .server, let s = server {
        try await s.reparse(p.id)
        return
      }
      guard let url = try await store.pdf(for: p.id) else { throw APIError(status: 404, message: String(localized: "Esta nómina no tiene PDF")) }
      let data = try Data(contentsOf: url)
      let example = stableSorted(store.payslips, by: byPeriod).last { $0.status == .ok && $0.id != p.id }
      let result = try await PayslipReader(router: r).read(pdf: data, example: example) { _ in }
      guard let reading = readingFor(result.readings, p) else {
        throw APIError(status: 422, message: result.problems.first ?? String(localized: "No encontré \(periodName(p)) en el PDF"))
      }
      try await store.update(reading.payslip(id: p.id, createdAt: p.createdAt, fileName: p.fileName, hasPdf: p.hasPdf))
    }
  }

  /// "Reemplazar PDF" / "Añadir PDF": read the file (here, or by the server's AI) and give it to this payslip.
  func replacePDF(_ p: Payslip, data: Data, fileName: String) async {
    await run(p.hasPdf == true ? String(localized: "PDF reemplazado") : String(localized: "PDF añadido")) {
      let r = router(preferring: nil)
      if (await r.engines(for: .payslip).first)?.id == .server, let s = server {
        _ = try await s.upload(pdf: data, fileName: fileName, replacing: p.id) { _ in }
        return
      }
      let example = stableSorted(store.payslips, by: byPeriod).last { $0.status == .ok && $0.id != p.id }
      let result = try await PayslipReader(router: r).read(pdf: data, example: example) { _ in }
      _ = try await store.replacePDF(of: p.id, pdf: data, fileName: fileName, readings: result.readings)
    }
  }

  /// ⌘↑ / ⌘↓: the payslip before or after the open one, across all years.
  func stepPayslip(_ d: Int) {
    let all = stableSorted(store.payslips, by: byPeriod)
    guard let id = openPayslip, let i = all.firstIndex(where: { $0.id == id }), all.indices.contains(i + d) else { return }
    open(all[i + d])
  }

  /// Card statements stored the wrong way round (BackwardsImports, on Cuentas).
  var backwards: [BackwardsImport] = []
  func loadBackwards() async { backwards = (try? await store.backwardsImports()) ?? backwards }

  func loadBankLive() async {
    guard let server = store as? ServerStore else { return }
    if let j = try? await server.web("GET", "/api/accounts"), j != accountsLive { accountsLive = j }
  }

  /// When a section last asked the server for what it shows on opening (profiles, categories, the accounts' live data,
  /// Inicio's analysis): at most once a minute, so going back and forth between sections doesn't fetch and redraw it
  /// each time. Pulling to refresh and the sync still fetch at once.
  @ObservationIgnored private var lastFetch: [String: ContinuousClock.Instant] = [:]
  func due(_ what: String, every: Duration = .seconds(60)) -> Bool {
    let now = ContinuousClock.now
    if let t = lastFetch[what], now - t < every { return false }
    lastFetch[what] = now
    return true
  }

  /// Inicio's analysis of a month from the server (`/api/analysis`), kept between visits so Inicio opens whole.
  var monthAnalysis: (period: String, value: JSONValue)?

  func loadServerInfo() async {
    guard storage == .server, let a = account else { serverInfo = nil; return }
    serverInfo = try? await APIClient.info(a.base)
  }

  /// One device store for the app's life (two containers on one file would fight), made when first needed.
  @ObservationIgnored private var deviceStore: DeviceStore?
  func device() -> DeviceStore {
    if let d = deviceStore { return d }
    let d = DeviceStore()
    deviceStore = d
    return d
  }

  init() {
    store = DemoStore()
    if storage == .server, let account {
      let token = Keychain.get(Keychain.server, account.base.absoluteString)
      store = serverStore(account, token: token)
      needsSignIn = token == nil
    } else {
      store = device()
    }
    uploads.model = self
  }

  // MARK: Server mode

  func serverStore(_ a: ServerAccount, token: String?) -> ServerStore {
    let s = ServerStore(client: APIClient(base: a.base, token: token), user: a.user,
                        cache: ServerStore.cacheURL(base: a.base, userId: a.user.objectId))
    s.onUnauthorized = { [weak self] in self?.needsSignIn = true }
    s.onUploaded = { [weak self] text, failed in self?.toast = Toast(text: text, isError: failed) }
    return s
  }

  var server: ServerStore? { (previous ?? store) as? ServerStore }

  /// Signed in (onboarding or the sign-in sheet): keep the token, switch to that server's cache and sync.
  func useServer(_ client: APIClient, user: ServerUser) async {
    let token = await client.token
    Keychain.set(token, Keychain.server, client.base.absoluteString)
    let a = ServerAccount(base: client.base, user: user)
    if let s = server, account == a {
      await s.client.setToken(token)
    } else {
      account = a
      store = serverStore(a, token: token)
      previous = nil
    }
    storage = .server
    needsSignIn = false
    await store.refresh()
  }

  func useDevice() {
    if storage == .server { store = device(); previous = nil }
    storage = .device
  }

  /// Cerrar sesión: the token goes, the cache stays until "Borrar los datos de este dispositivo".
  func signOut() async {
    guard let s = server, let a = account else { return }
    await s.client.logout()
    Keychain.set(nil, Keychain.server, a.base.absoluteString)
    account = nil
    useDevice()
    onboarded = false
  }

  func changePassword(current: String, next: String) async throws {
    guard let s = server, let a = account else { return }
    let token = try await s.client.changePassword(current: current, next: next)
    Keychain.set(token, Keychain.server, a.base.absoluteString)
  }

  /// Eliminar cuenta: everything on the server, then this device's cache and token; back to onboarding.
  func deleteAccount(password: String) async throws {
    guard let s = server, let a = account else { return }
    try await s.client.deleteAccount(password: password)
    try? await s.eraseAll()
    Keychain.set(nil, Keychain.server, a.base.absoluteString)
    account = nil
    useDevice()
    onboarded = false
  }

  /// Device mode's "Borrar todos mis datos", or server mode's cache: then onboarding again (device mode).
  func eraseEverything() async {
    await run(String(localized: "Datos borrados")) { try await store.eraseAll() }
    if storage == .device { onboarded = false }
  }

  // MARK: The year

  /// What every screen asks of the payslips, worked out once per change of them (or of the tax profiles) instead of on
  /// each read: hang reports from builds 5–8 spent 250–370 ms in RootView's body running `annual()` and `taxcalc` for
  /// every year, again on every render. Each getter still reads `store.payslips` and `store.profiles`, so the views
  /// that use them keep observing the store. An unchanged array compares equal at once (same buffer).
  private struct Figures {
    var payslips: [Payslip]
    var profiles: [TaxProfile]
    var grouped: [(year: Int, payslips: [Payslip])]
    var years: [Int]
    var summaries: [Int: Annual] = [:]
    var lots: (quote: Quote?, discount: Double, lots: [Lot])?
  }
  @ObservationIgnored private var figures: Figures?

  private var currentFigures: Figures {
    let payslips = store.payslips, profiles = store.profiles
    if let f = figures, f.payslips == payslips, f.profiles == profiles { return f }
    let grouped = byYear(payslips)
    let f = Figures(payslips: payslips, profiles: profiles, grouped: grouped, years: grouped.map(\.year).sorted(by: >))
    figures = f
    return f
  }

  /// The movements counted (not in hidden accounts) and each one's searchable text, folded (Movimientos, Buscar):
  /// worked out once per change of the movements or the accounts, not for every movement on every keystroke.
  private struct Movements {
    var transactions: [Txn]
    var accounts: [Account]
    var counted: [Txn]
    var text: [String: String]
    var month: LocalMonth?
    /// Each movement's payeeKey, worked out on the first search that needs it.
    var payee: [String: String]?
  }
  @ObservationIgnored private var movements: Movements?

  private var currentMovements: Movements {
    let transactions = store.transactions, accounts = store.accounts
    if let m = movements, m.transactions == transactions, m.accounts == accounts { return m }
    let hidden = Set(accounts.filter(\.hidden).map(\.id))
    let counted = hidden.isEmpty ? transactions : transactions.filter { !hidden.contains($0.account) }
    let text = Dictionary(transactions.map { t in (t.id, jsFold("\(t.description)\n\(t.counterparty)\n\(t.note)")) }) { a, _ in a }
    let m = Movements(transactions: transactions, accounts: accounts, counted: counted, text: text)
    movements = m
    return m
  }

  /// The movements counted (not in hidden accounts), newest first.
  var countedTransactions: [Txn] { currentMovements.counted }
  /// Inicio's «Este mes» without a server, worked out from the counted movements.
  func localMonth(today: String) -> LocalMonth {
    let m = currentMovements
    if let l = m.month, l.today == today { return l }
    let l = LocalMonth(m.counted, hidden: [], today: today)
    movements?.month = l
    return l
  }
  /// A search of the movements for `folded` (already `jsFold`ed): in their concept, counterparty or note, or in the name
  /// or website of their payee's profile and of the rest of its company (analysis.ts profilesNamed, namedTxnIds), so
  /// «carrefour» finds «CARREF AUGUSTA». ponytail: unlike payeeKeys, a payee sharing only a contact or website with a
  /// named one isn't taken in; its own name or website matches nearly always.
  func search(_ folded: String) -> (Txn) -> Bool {
    if folded.isEmpty { return { _ in true } }
    let m = currentMovements
    let named = Set(payeeProfiles.keys).union(localProfiles.keys).filter { k in
      profile(k).map { jsFold($0.name).contains(folded) || $0.domain?.contains(folded) == true } ?? false
    }
    if named.isEmpty { return { m.text[$0.id]?.contains(folded) == true } }
    let payee = m.payee ?? Dictionary(m.transactions.map { ($0.id, payeeKey($0)) }) { a, _ in a }
    movements?.payee = payee
    let company = sameCompany(as: named, among: Set(payee.values))
    return { t in m.text[t.id]?.contains(folded) == true || payee[t.id].map(company) == true }
  }

  var grouped: [(year: Int, payslips: [Payslip])] { currentFigures.grouped }
  /// Newest first.
  var years: [Int] { currentFigures.years }
  /// The chosen year if it has payslips, else the newest.
  var year: Int? {
    get { pickedYear.flatMap { y in years.contains(y) ? y : nil } ?? years.first }
    set { pickedYear = newValue }
  }
  /// The selected year's payslips, by period.
  var list: [Payslip] { year.flatMap { y in grouped.first { $0.year == y }?.payslips } ?? [] }

  func profile(_ y: Int) -> TaxProfile? { store.profiles.first { $0.year == y } }

  /// A year's figures, with its renta estimate counting the profile's items (usePayslips's `summary`).
  func summary(_ y: Int) -> Annual? {
    let f = currentFigures
    if let a = f.summaries[y] { return a }
    guard let list = f.grouped.first(where: { $0.year == y })?.payslips else { return nil }
    var a = annual(y, list, f.grouped.first { $0.year == y + 1 }?.payslips ?? [])
    a.estimate = taxcalc(withProfile(a.taxIn, f.profiles.first { $0.year == y }), lawFor(y))
    figures?.summaries[y] = a
    return a
  }
  var current: Annual? { year.flatMap(summary) }
  /// Every year, oldest first.
  var all: [Annual] { grouped.map(\.year).sorted().compactMap(summary) }

  func step(year by: Int) {
    guard let y = year, let i = years.firstIndex(of: y) else { return }
    let j = i - by
    if years.indices.contains(j) { year = years[j] }
  }

  /// Opens a payslip in Nóminas, on its year.
  func open(_ p: Payslip) {
    year = p.year
    tab = .nominas
    openPayslip = p.id
  }

  // MARK: Demo

  func startDemo() {
    guard !isDemo else { return }
    previous = store
    store = DemoStore()
    openPayslip = nil
  }

  func stopDemo() {
    guard let previous else { return }
    store = previous
    self.previous = nil
    openPayslip = nil
  }

  // MARK: Actions

  /// Runs a store action and reports how it went in a banner.
  /// `done` is already in the person's language: `run(String(localized: "Datos borrados"))`.
  func run(_ done: String? = nil, _ action: () async throws -> Void) async {
    do {
      try await action()
      if let done { toast = Toast(text: done) }
    } catch {
      toast = Toast(text: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription, isError: true)
    }
  }

  func importJSON(_ url: URL) async {
    await run {
      let ok = url.startAccessingSecurityScopedResource()
      defer { if ok { url.stopAccessingSecurityScopedResource() } }
      let (imported, skipped) = try await store.importJSON(Data(contentsOf: url))
      var text = String(localized: "\(imported) nóminas importadas")
      if skipped > 0 { text += ", " + String(localized: "\(skipped) ya estaban") }
      toast = Toast(text: text)
    }
  }

  // MARK: Shares

  func loadQuote() async {
    let ticker = settings.ticker ?? ""
    guard !ticker.isEmpty else { quote = nil; quoteError = nil; return }
    quoteLoading = true
    defer { quoteLoading = false }
    do {
      quote = try await MarketClient.shared.quote(ticker)
      quoteError = nil
    } catch {
      quote = nil
      quoteError = (error as? MarketClient.Failure)?.message ?? String(localized: "No se pudo consultar la cotización")
    }
  }
}

/// The server and the user signed in to it, kept in UserDefaults (never the token).
struct ServerAccount: Equatable, Codable {
  var base: URL
  var user: ServerUser

  static var saved: ServerAccount? {
    get { UserDefaults.standard.data(forKey: "server.account").flatMap { try? JSONDecoder().decode(ServerAccount.self, from: $0) } }
    set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "server.account") }
  }
}

/// This app's build, for `info.minimumBuild`.
let appBuild = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 1

struct Toast: Equatable, Identifiable {
  let id = UUID()
  var text: String
  var isError = false
}
