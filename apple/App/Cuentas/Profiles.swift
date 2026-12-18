import Contacts
import FinanceCore
import FinanceData
import FinanceUI
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Who a payee is (shared/utils/profiles.ts): a clean name, a business (its website, for its logo from logo.dev) or a
/// person (a contact of the user's, with their photo). With a server they're kept there (`/api/profiles`) and its AI
/// names them; without one, and for a contact the user keeps off the server, in a file on the device.
struct PayeeProfile: Codable, Equatable, Sendable {
  var key: String
  var name: String
  var kind: String
  var domain: String?
  var photo: String?
  var contact: String?
  var source: String
  var logo: String?
  /// The user's categories for it: the first its main one, the rest secondary (category ids).
  var categories: [String]?
  /// Its movements get `categories`, past and to come.
  var applyAll: Bool?
  var person: Bool { kind == "person" }

  init(key: String, name: String, kind: String = "business", domain: String? = nil, photo: String? = nil, contact: String? = nil, source: String = "user") {
    self.key = key; self.name = name; self.kind = kind; self.domain = domain; self.photo = photo; self.contact = contact; self.source = source
  }
}

/// What the server does with profiles: name them with its AI, show logos (logo.dev's publishable key), search them.
struct ProfileSupport: Equatable { var ai = false, search = false, pending = 0, logoKey = "" }

/// logo.dev's CDN, as the server builds it (shared/utils/profiles.ts logoUrl).
func logoURL(_ domain: String, key: String) -> URL? {
  guard !key.isEmpty else { return nil }
  return URL(string: "https://img.logo.dev/\(domain)?token=\(key)&size=64&format=png&retina=true&fallback=404")
}

extension AppModel {
  private static var localURL: URL { URL.applicationSupportDirectory.appending(path: "payee-profiles.json") }
  /// A contact's name and photo go to the server (so the web shows them) unless the user turned it off.
  var syncContacts: Bool { UserDefaults.standard.object(forKey: "syncContacts") as? Bool ?? true }
  /// The logo.dev key: the server's (the demo's too, over a server), or this build's (`FB_LOGODEV_PUBLIC_KEY`) without one.
  var logoKey: String { store is ServerStore || previous is ServerStore ? profileSupport.logoKey : (Bundle.main.object(forInfoDictionaryKey: "FBLogoDevKey") as? String ?? "") }

  /// The demo's businesses' websites, so it shows their logos as a server's profiles would.
  private static let demoSites = ["netflix": "netflix.com", "mercadona": "mercadona.es", "lidl": "lidl.es", "repsol": "repsol.es", "amazon": "amazon.es"]

  /// A payee's profile: the server's (or the device's), with a contact kept only here on top.
  func profile(_ key: String) -> PayeeProfile? {
    let local = localProfiles[key]
    var p = payeeProfiles[key] ?? local ?? (isDemo ? Self.demoSites[key].map { PayeeProfile(key: key, name: bankName(key), domain: $0) } : nil)
    if let local, local.contact != nil, payeeProfiles[key] != nil {
      p?.name = local.name; p?.kind = "person"; p?.contact = local.contact; p?.photo = local.photo
    }
    if var x = p, x.logo == nil, !x.person, let d = x.domain { x.logo = logoURL(d, key: logoKey)?.absoluteString; p = x }
    return p
  }
  func payeeName(_ t: Txn) -> String { profile(payeeKey(t))?.name ?? payeeOf(t) }
  func payeeName(key: String, _ fallback: String) -> String { profile(key)?.name ?? fallback }

  /// The server's profiles, and its AI names those nobody named (120 at a time, up to three rounds a launch).
  func loadProfiles() async {
    let local = (try? JSONDecoder().decode([String: PayeeProfile].self, from: Data(contentsOf: Self.localURL))) ?? [:]
    if local != localProfiles { localProfiles = local }  // the same again redraws nothing (as loadCategories)
    guard let s = store as? ServerStore, let j = try? await s.web("GET", "/api/profiles") else { return }
    applyProfiles(j)
    guard !profilesNamed, profileSupport.ai else { return }
    profilesNamed = true
    for _ in 0..<3 where profileSupport.pending > 0 {
      guard let j = try? await s.web("POST", "/api/profiles/name", json: [:]) else { return }
      applyProfiles(j)
      if (j["named"]?.number ?? 0) == 0 { return }
    }
  }

  private func applyProfiles(_ j: JSONValue) {
    let list: [PayeeProfile] = (try? decodeJSON(j["profiles"])) ?? []
    let profiles = Dictionary(list.map { ($0.key, $0) }) { a, _ in a }
    if profiles != payeeProfiles { payeeProfiles = profiles }
    let support = ProfileSupport(ai: j["ai"]?.bool == true, search: j["search"]?.bool == true, pending: Int(j["pending"]?.number ?? 0), logoKey: j["logoKey"]?.string ?? "")
    if support != profileSupport { profileSupport = support }
  }

  private func saveLocal() {
    try? FileManager.default.createDirectory(at: Self.localURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? JSONEncoder().encode(localProfiles).write(to: Self.localURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }

  /// The payee as the bank writes it, from its newest movement.
  func bankName(_ key: String) -> String {
    store.transactions.filter { payeeKey($0) == key }.max { $0.bookingDate < $1.bookingDate }.map(payeeOf) ?? key
  }

  /// Changes payees' profiles: each edit is its key plus what changes (`.null` takes a field away; `reset` goes back to
  /// what the bank writes). On the server, or on the device without one. → how many movements changed when a payee's
  /// categories now go to its movements (`applyAll`).
  @discardableResult
  func editProfiles(_ edits: [(key: String, edit: [String: JSONValue])]) async -> Int? {
    guard !edits.isEmpty else { return nil }
    if let s = store as? ServerStore {
      do {
        let body = JSONValue.array(edits.map { e in .object(JSONObject([("key", .string(e.key))] + e.edit.map { ($0.key, $0.value) })) })
        let j = try await s.web("PUT", "/api/profiles", json: body)
        applyProfiles(j)
        let filed = j["filed"]?.number.map(Int.init)
        if (filed ?? 0) > 0 { await store.refresh() }
        return filed
      } catch {
        toast = Toast(text: error.localizedDescription, isError: true)
        return nil
      }
    }
    for e in edits {
      localProfiles[e.key] = e.edit["reset"] != nil ? nil : applyEdit(localProfiles[e.key] ?? PayeeProfile(key: e.key, name: bankName(e.key)), e.edit)
    }
    saveLocal()
    return edits.contains { localProfiles[$0.key]?.applyAll == true } ? await fileByMerchants() : nil
  }

  /// On the device: merchants' own categories (`applyAll`) go to their movements (analysis.ts merchantCategories), as
  /// the user's. → how many changed. ponytail: run when a profile is saved; movements imported later and a category
  /// taken off a merchant are left as they are (the server files them on each run).
  private func fileByMerchants() async -> Int {
    let merchants = localProfiles.values.sorted { $0.key < $1.key }.compactMap { p in p.applyAll == true ? p.categories.map { (key: p.key, categories: $0) } : nil }
    let ts = store.transactions
    let keys = payeeKeys(merchants.map(\.key), in: ts)
    let changes = merchantCategories(ts, merchants) { keys[$0] ?? [$0] }
    // One edit for each change that's the same, up to 500 movements a time.
    var groups: [String: (body: JSONObject, ids: [String])] = [:]
    for c in changes {
      let body = JSONObject([("category", c.category.map(JSONValue.string)), ("subcategories", .array(c.subcategories.map(JSONValue.string)))])
      groups[JSONValue.object(body).stringify(), default: (body, [])].ids.append(c.id)
    }
    do {
      for (body, ids) in groups.values {
        for i in stride(from: 0, to: ids.count, by: 500) { _ = try await store.edit(transactions: Array(ids[i..<min(i + 500, ids.count)]), .object(body)) }
      }
    } catch {
      toast = Toast(text: error.localizedDescription, isError: true)
    }
    return changes.count
  }

  /// shared/utils/profiles.ts applyPayeeEdit.
  private func applyEdit(_ base: PayeeProfile, _ e: [String: JSONValue]) -> PayeeProfile {
    var p = base
    p.source = "user"
    if let n = e["name"]?.string, !n.isEmpty { p.name = n }
    if let k = e["kind"]?.string { p.kind = k }
    for (f, path) in [("domain", \PayeeProfile.domain), ("photo", \PayeeProfile.photo), ("contact", \PayeeProfile.contact)] {
      if e[f] == .null { p[keyPath: path] = nil } else if let v = e[f]?.string, !v.isEmpty { p[keyPath: path] = v }
    }
    if e["contact"] == .null, e["photo"] == nil { p.photo = nil }
    if e["categories"] == .null { p.categories = nil } else if let c = e["categories"]?.array { p.categories = c.compactMap(\.string) }
    if let a = e["applyAll"]?.bool { p.applyAll = a }
    if (p.categories ?? []).isEmpty || p.applyAll != true { p.applyAll = nil }
    return p
  }

  /// Links payees to contacts (nil: unlinks): their name and photo go to the server when the user keeps them there,
  /// or stay in this device's file.
  func linkContacts(_ links: [(key: String, contact: ContactInfo?)]) async {
    if store is ServerStore, syncContacts {
      await editProfiles(links.map { l in
        (l.key, l.contact.map { c in ["kind": .string("person"), "name": .string(c.name), "contact": .string(c.name), "photo": ContactBook.dataURL(c.thumbnail).map(JSONValue.string) ?? .null] } ?? ["contact": .null])
      })
      for l in links { localProfiles[l.key] = nil }
      saveLocal()
    } else if store is ServerStore {
      for l in links {
        localProfiles[l.key] = l.contact.map { PayeeProfile(key: l.key, name: $0.name, kind: "person", photo: ContactBook.dataURL($0.thumbnail), contact: $0.name) }
      }
      saveLocal()
    } else {
      await editProfiles(links.map { l in
        (l.key, l.contact.map { c in ["kind": .string("person"), "name": .string(c.name), "contact": .string(c.name), "photo": ContactBook.dataURL(c.thumbnail).map(JSONValue.string) ?? .null] } ?? ["contact": .null])
      })
    }
  }

  /// Contacts kept only on this device go to the server (the user turned «Guardar en tu servidor» on).
  func uploadLocalContacts() async {
    guard store is ServerStore else { return }
    let local = localProfiles.values.filter { $0.contact != nil }
    await editProfiles(local.map { p in (p.key, ["kind": .string("person"), "name": .string(p.name), "contact": .string(p.contact ?? p.name), "photo": p.photo.map(JSONValue.string) ?? .null]) })
    for p in local { localProfiles[p.key] = nil }
    saveLocal()
  }

  /// Each payee that is a person in the contacts, by name (on the device: ContactBook.match), linked. → how many.
  func matchContacts() async -> Int? {
    guard await ContactBook.authorized() else { return nil }
    let people = await ContactBook.all().filter { !$0.organization }
    var seen = Set<String>()
    var links: [(key: String, contact: ContactInfo?)] = []
    for t in countedTransactions {
      let key = payeeKey(t)
      guard !key.isEmpty, seen.insert(key).inserted else { continue }
      let p = profile(key)
      if p?.contact != nil || (p?.person == false && p?.source == "user") { continue }
      if let c = ContactBook.match(p?.name ?? payeeOf(t), in: people) ?? ContactBook.match(payeeOf(t), in: people) { links.append((key, c)) }
    }
    await linkContacts(links)
    return links.count
  }

  /// The payee keys a page shows (shared/utils/profiles.ts profileKeys): this one and every one with its contact or website.
  func profileKeys(_ key: String) -> Set<String> {
    guard let p = profile(key) else { return [key] }
    let all = Set(payeeProfiles.keys).union(localProfiles.keys)
    return all.filter { k in
      guard let x = profile(k) else { return false }
      if let c = p.contact { return x.contact?.lowercased() == c.lowercased() }
      return p.domain != nil && x.domain == p.domain && x.kind == p.kind
    }.union([key])
  }
}

// MARK: - Contacts

struct ContactInfo: Identifiable, Sendable {
  let id: String
  let name: String
  let organization: Bool
  let thumbnail: Data?
}

enum ContactBook {
  /// Asks the first time; limited access counts (only the contacts the user shared).
  static func authorized() async -> Bool {
    switch CNContactStore.authorizationStatus(for: .contacts) {
    case .authorized, .limited: true
    case .notDetermined: (try? await CNContactStore().requestAccess(for: .contacts)) ?? false
    default: false
    }
  }

  /// Every contact with a name, A to Z: a person's, or a company's.
  static func all() async -> [ContactInfo] {
    guard await authorized() else { return [] }
    return await Task.detached(priority: .userInitiated) {
      let keys = [CNContactGivenNameKey, CNContactMiddleNameKey, CNContactFamilyNameKey, CNContactOrganizationNameKey, CNContactThumbnailImageDataKey] as [CNKeyDescriptor]
      var out: [ContactInfo] = []
      try? CNContactStore().enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { c, _ in
        let person = [c.givenName, c.middleName, c.familyName].filter { !$0.isEmpty }.joined(separator: " ")
        let name = person.isEmpty ? c.organizationName : person
        if !name.isEmpty { out.append(ContactInfo(id: c.identifier, name: name, organization: person.isEmpty, thumbnail: c.thumbnailImageData)) }
      }
      return out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }.value
  }

  /// The one contact with the payee's name: every word of one name in the other, two words at least, accents and case
  /// aside ("MARCOS SANCHEZ BUENO" is Marcos Sánchez). Two or more such contacts: none.
  static func match(_ payee: String, in contacts: [ContactInfo]) -> ContactInfo? {
    let p = words(payee)
    guard p.count >= 2 else { return nil }
    let hits = contacts.filter { c in
      let w = words(c.name)
      return w.count >= 2 && (w.isSubset(of: p) || p.isSubset(of: w))
    }
    return hits.count == 1 ? hits[0] : nil
  }

  static func words(_ s: String) -> Set<String> {
    Set(s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count > 1 })
  }

  /// A contact's photo as a small JPEG data URL (96 px), for the server and the file.
  static func dataURL(_ data: Data?) -> String? {
    guard let data, let src = CGImageSourceCreateWithData(data as CFData, nil),
          let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 96, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
    else { return nil }
    let out = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
    return CGImageDestinationFinalize(dest) ? "data:image/jpeg;base64," + (out as Data).base64EncodedString() : nil
  }

  static func image(_ data: Data?) -> Image? {
    guard let data, let src = CGImageSourceCreateWithData(data as CFData, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
    return Image(decorative: img, scale: 1)
  }

  /// A data URL's picture.
  static func image(dataURL: String?) -> Image? {
    image(dataURL.flatMap { $0.split(separator: ",", maxSplits: 1).last }.flatMap { Data(base64Encoded: String($0)) })
  }
}

/// "Juan Pérez García" → "JP", "Mercadona" → "ME" (shared/utils/profiles.ts payeeInitials).
func payeeInitials(_ name: String) -> String {
  let w = name.split { !$0.isLetter && !$0.isNumber }
  return (w.count > 1 ? String(w[0].prefix(1) + w[1].prefix(1)) : String((w.first ?? "?").prefix(2))).uppercased()
}

// MARK: - The avatar

/// A payee's picture: a person's photo, a business's logo, a person's initials, else the category's icon.
struct PayeeAvatar: View {
  let key: String
  var icon = "circle-dashed"
  var tint: Color = .accentColor
  var size: CGFloat = 34
  /// A website, for one with no profile (a subscription the user added).
  var domain: String?
  @Environment(AppModel.self) private var model

  var body: some View {
    let p = model.profile(key) ?? domain.map { d in
      var x = PayeeProfile(key: key, name: "", domain: d)
      x.logo = logoURL(d, key: model.logoKey)?.absoluteString
      return x
    }
    Group {
      if let photo = ContactBook.image(dataURL: p?.photo) {
        photo.resizable().scaledToFill().frame(width: size, height: size).clipShape(.circle)
      } else if let logo = p?.logo.flatMap(URL.init(string:)) {
        AsyncImage(url: logo) { phase in
          if let image = phase.image {
            image.resizable().scaledToFit().padding(size * 0.08).frame(width: size, height: size).background(.white, in: .rect(cornerRadius: size * 0.26))
              .overlay(RoundedRectangle(cornerRadius: size * 0.26).strokeBorder(.quaternary))
          } else {
            fallback(p)
          }
        }
      } else {
        fallback(p)
      }
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }

  @ViewBuilder func fallback(_ p: PayeeProfile?) -> some View {
    if let p, p.person {
      Text(verbatim: payeeInitials(p.name)).font(.system(size: size * 0.36, weight: .semibold)).foregroundStyle(tint)
        .frame(width: size, height: size).background(tint.opacity(0.14), in: .circle)
    } else {
      IconBadge(lucide: icon, tint: tint).scaleEffect(size / 34)
    }
  }
}

// MARK: - Editing one

/// A payee's name, whether it's a business (its website, for the logo) or a person (a contact), its own categories (and
/// whether its movements, past and to come, get them), and going back to the bank's text. Under them, what it adds up
/// to (PayeeHistoryCards), its movements, and a question about it for the Asistente.
struct ProfileEditor: View, @MainActor Identifiable {
  let key: String
  var id: String { key }
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @State private var person = false
  @State private var domain = ""
  @State private var contact: ContactInfo?
  @State private var unlink = false
  @State private var picking = false
  @State private var results: [JSONValue] = []
  @State private var searching = false
  @State private var saving = false
  @State private var loaded = false
  /// Its categories: "" is none (then no secondary ones, and nothing goes to its movements).
  @State private var category = ""
  /// The category most of its movements have, shown when it has none of its own.
  @State private var usual = ""
  @State private var subcategories: [String] = []
  @State private var applyAll = false
  /// Its movements and what they add up to.
  @State private var page: PayeePage?

  var body: some View {
    let p = model.profile(key)
    let bank = model.bankName(key)
    NavigationStack {
      Form {
        Section {
          TextField("Nombre", text: $name)
          Picker("Es", selection: $person) {
            Label("Un comercio o empresa", systemImage: "storefront").tag(false)
            Label("Una persona", systemImage: "person").tag(true)
          }
        } footer: {
          Text("En el banco: \(bank)")
        }
        if person {
          Section {
            if let c = contact ?? (unlink ? nil : p?.contact.map { ContactInfo(id: "", name: $0, organization: false, thumbnail: nil) }) {
              HStack {
                (ContactBook.image(c.thumbnail) ?? ContactBook.image(dataURL: p?.photo) ?? Image(systemName: "person.crop.circle.fill"))
                  .resizable().scaledToFill().frame(width: 40, height: 40).clipShape(.circle).foregroundStyle(.secondary)
                Text(verbatim: c.name)
                Spacer()
                Button("Quitar", role: .destructive) { contact = nil; unlink = true }.buttonStyle(.borderless)
              }
            }
            Button("Elegir de tus contactos", systemImage: "person.crop.circle.badge.plus") { picking = true }
          } header: {
            Text("Contacto")
          } footer: {
            Text(model.store is ServerStore && model.syncContacts
                 ? "Su nombre y su foto se guardan en tu servidor, para verlos también en la web. Puedes cambiarlo en Ajustes."
                 : "Su nombre y su foto se quedan en este dispositivo.")
          }
        } else {
          Section {
            HStack(spacing: 12) {
              PreviewLogo(url: logoURL(domain.trimmingCharacters(in: .whitespaces).lowercased(), key: model.logoKey))
              TextField("Su web, p. ej. mercadona.es", text: $domain)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never).keyboardType(.URL)
                #endif
            }
            if model.profileSupport.search {
              Button {
                Task { await search() }
              } label: {
                if searching { ProgressView() } else { Label("Buscar «\(name)» en logo.dev", systemImage: "magnifyingglass") }
              }
              .disabled(name.count < 2)
              ForEach(Array(results.enumerated()), id: \.offset) { _, r in
                Button {
                  domain = r["domain"]?.string ?? ""
                } label: {
                  HStack(spacing: 12) {
                    PreviewLogo(url: logoURL(r["domain"]?.string ?? "", key: model.logoKey))
                    VStack(alignment: .leading) {
                      Text(verbatim: r["name"]?.string ?? "")
                      Text(verbatim: r["domain"]?.string ?? "").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if r["pick"]?.bool == true { Image(systemName: "sparkles").foregroundStyle(.tint).accessibilityLabel("Con IA") }
                    if domain == r["domain"]?.string { Image(systemName: "checkmark").foregroundStyle(.tint) }
                  }
                  .contentShape(.rect)
                }
                .buttonStyle(.plain)
              }
            }
          } header: {
            Text("Logo")
          } footer: {
            if model.logoKey.isEmpty { Text("Los logos necesitan una clave de logo.dev en tu servidor.") }
          }
        }
        Section {
          Picker("Categoría", selection: $category) {
            Text("Sin categoría").tag("")
            ForEach(model.allCategories) { Label(model.categoryName($0.id), systemImage: LucideSymbols.symbol($0.icon)).tag($0.id) }
          }
          if !category.isEmpty {
            NavigationLink { SecondaryPicker(selection: $subcategories, main: category) } label: {
              let subs = subcategories.filter { $0 != category }
              LabeledContent("Categorías secundarias") { Text(subs.isEmpty ? String(localized: "Ninguna") : model.categoryNames(subs)) }
            }
            Toggle(isOn: $applyAll) {
              Text("Aplicar a todos sus movimientos")
              Text("Los de antes y los que lleguen. Los que ya tienen categoría la conservan y suman estas como secundarias.")
            }
          }
        }
        if let page, page.history.count > 0 {
          Section {
            PayeeHistoryCards(h: page.history)
          }
          .listRowInsets(EdgeInsets())
          .listRowBackground(Color.clear)
          Section {
            AskAboutButton(about: model.question(about: page.history, key: key), dismissAlso: dismiss)
            ForEach(page.txns.prefix(30)) { t in
              NavigationLink { TxnDetailView(id: t.id) } label: { TxnRow(t: t, account: model.store.accounts.first { $0.id == t.account }?.shownName) }
            }
          } header: {
            Text("Sus movimientos")
          } footer: {
            if page.txns.count > 30 { Text("Los 30 últimos de \(page.history.count)") }
          }
        }
        if p != nil {
          Section {
            Button("Volver a lo que pone el banco", role: .destructive) {
              Task { await model.editProfiles([(key, ["reset": true])]); await model.linkContacts([(key, nil)]); dismiss() }
            }
          }
        }
      }
      .formStyle(.grouped)
      .navigationTitle(person ? "Persona" : "Comercio")
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Guardar") { Task { await save() } }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || saving)
        }
      }
      .sheet(isPresented: $picking) {
        ContactPicker { c in contact = c; unlink = false; name = c.name }
      }
      .task { page = try? await model.payeePage(key) }
      .onAppear {
        guard !loaded else { return }
        loaded = true
        name = p?.name ?? bank
        person = p?.person ?? false
        domain = p?.domain ?? ""
        let theirs = model.store.transactions.filter { payeeKey($0) == key }.compactMap(\.category).filter { !$0.isEmpty }
        usual = Dictionary(grouping: theirs) { $0 }.max { $0.value.count < $1.value.count }?.key ?? ""
        category = p?.categories?.first ?? usual
        subcategories = Array((p?.categories ?? []).dropFirst())
        applyAll = p?.applyAll == true
        if !person, domain.isEmpty, model.profileSupport.search, name.count >= 2 { Task { await search() } }
      }
    }
  }

  /// logo.dev's businesses by that name; the server's AI marks the one this payee is (`pick`) when it's fairly sure, and
  /// that fills in the website. A business without one gets it as the editor opens.
  func search() async {
    guard let s = model.store as? ServerStore else { return }
    searching = true
    defer { searching = false }
    let enc = { (x: String) in x.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "" }
    do {
      results = try await s.web("GET", "/api/profiles/search?q=\(enc(name))&key=\(enc(key))").array ?? []
      if let pick = results.first(where: { $0["pick"]?.bool == true })?["domain"]?.string { domain = pick }
    } catch {
      model.toast = Toast(text: error.localizedDescription, isError: true)
    }
  }

  func save() async {
    saving = true
    defer { saving = false }
    let d = domain.trimmingCharacters(in: .whitespaces).lowercased()
    var edit: [String: JSONValue] = ["name": .string(name.trimmingCharacters(in: .whitespaces)), "kind": .string(person ? "person" : "business")]
    edit["domain"] = person || d.isEmpty ? .null : .string(d)
    // Its movements' category, left as it was, isn't the user's choice: it isn't saved.
    let chosen = model.profile(key)?.categories != nil || category != usual || !subcategories.isEmpty || applyAll
    edit["categories"] = category.isEmpty || !chosen ? .null : .array(([category] + subcategories.filter { $0 != category }).map(JSONValue.string))
    edit["applyAll"] = .bool(!category.isEmpty && applyAll)
    if let filed = await model.editProfiles([(key, edit)]), filed > 0 { model.toast = Toast(text: String(localized: "\(filed) movimientos actualizados")) }
    if let contact {
      await model.linkContacts([(key, ContactInfo(id: contact.id, name: name.trimmingCharacters(in: .whitespaces), organization: false, thumbnail: contact.thumbnail))])
    } else if unlink || !person {
      if model.profile(key)?.contact != nil { await model.linkContacts([(key, nil)]) }
    }
    dismiss()
  }
}

private struct PreviewLogo: View {
  let url: URL?
  var body: some View {
    AsyncImage(url: url) { phase in
      if let image = phase.image {
        image.resizable().scaledToFit().padding(3).background(.white, in: .rect(cornerRadius: 8))
      } else {
        Image(systemName: "storefront").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity).background(.quaternary, in: .rect(cornerRadius: 8))
      }
    }
    .frame(width: 36, height: 36)
    .accessibilityHidden(true)
  }
}

/// The user's contacts, to pick one: searchable, with their photos.
struct ContactPicker: View {
  let pick: (ContactInfo) -> Void
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL
  @State private var contacts: [ContactInfo]?
  @State private var query = ""

  var body: some View {
    NavigationStack {
      Group {
        if let contacts, contacts.isEmpty {
          ContentUnavailableView {
            Label("Sin contactos", systemImage: "person.crop.circle.badge.questionmark")
          } description: {
            Text("FinBites no puede ver tus contactos. Dale acceso en Ajustes › Privacidad › Contactos.")
          } actions: {
            #if os(iOS)
            Button("Abrir Ajustes") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
            #endif
          }
        } else if let contacts {
          let q = ContactBook.words(query)
          List(contacts.filter { q.isEmpty || q.isSubset(of: ContactBook.words($0.name)) || $0.name.localizedCaseInsensitiveContains(query) }) { c in
            Button {
              pick(c)
              dismiss()
            } label: {
              HStack(spacing: 12) {
                Group {
                  if let img = ContactBook.image(c.thumbnail) {
                    img.resizable().scaledToFill()
                  } else {
                    Text(verbatim: payeeInitials(c.name)).font(.caption.weight(.semibold)).frame(maxWidth: .infinity, maxHeight: .infinity).background(.quaternary)
                  }
                }
                .frame(width: 36, height: 36).clipShape(.circle)
                Text(verbatim: c.name)
              }
              .contentShape(.rect)
            }
            .buttonStyle(.plain)
          }
          .searchable(text: $query)
        } else {
          ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }
      .navigationTitle("Contactos")
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } } }
      .task { contacts = await ContactBook.all() }
    }
    .frame(minWidth: 360, minHeight: 480)
  }
}

/// Ajustes › Contactos: keeping them on the server, and matching the people of the movements to the contacts.
struct ContactsSection: View {
  @Environment(AppModel.self) private var model
  @AppStorage("syncContacts") private var sync = true
  @State private var busy = false

  var body: some View {
    Section {
      if model.store is ServerStore, !model.isDemo {
        Toggle(isOn: $sync) {
          Text("Guardar en tu servidor")
          Text("El nombre y la foto de los contactos que asignes, para verlos también en la web")
        }
        .onChange(of: sync) { _, on in if on { Task { await model.uploadLocalContacts() } } }
      }
      Button {
        Task {
          busy = true
          let n = await model.matchContacts()
          busy = false
          model.toast = Toast(text: n == nil ? String(localized: "FinBites no puede ver tus contactos: dale acceso en Ajustes.") : String(localized: "\(n ?? 0) personas emparejadas con tus contactos"), isError: n == nil)
        }
      } label: {
        HStack {
          Label("Emparejar con tus contactos", systemImage: "person.crop.circle.badge.checkmark")
          if busy { Spacer(); ProgressView() }
        }
      }
      .disabled(busy || model.isDemo)
    } header: {
      Text("Contactos")
    } footer: {
      Text("Busca en tus contactos, en este dispositivo, a las personas de tus movimientos por su nombre, y les pone su foto. Puedes elegir otro desde la página de cada uno.")
    }
  }
}
