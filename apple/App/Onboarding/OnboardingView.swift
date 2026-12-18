import FinanceCore
import FinanceData
import FinanceServer
import SwiftUI

/// First launch (DESIGN.md, "Onboarding"): Bienvenida → where the data lives → iCloud or a server → add payslips.
/// The AI choice joins in M4. Nothing is kept until the last step.
struct OnboardingView: View {
  @Environment(AppModel.self) private var model
  @State private var path: [Step] = []

  enum Step: Hashable { case place, icloud, server, ai(skipAdd: Bool), add }

  var body: some View {
    NavigationStack(path: $path) {
      Welcome { path.append(.place) }
        .navigationDestination(for: Step.self) { step in
          switch step {
          case .place: PlaceStep { path.append($0 ? .server : .icloud) }
          case .icloud: ICloudStep { model.useDevice(); path.append(.ai(skipAdd: false)) }
          case .server: ServerStep { hasData in path.append(.ai(skipAdd: hasData)) }
          case .ai(let skipAdd): AIStep { if skipAdd { model.onboarded = true } else { path.append(.add) } }
          case .add: AddStep()
          }
        }
    }
    .interactiveDismissDisabled()
  }
}

/// A step's layout: content scrolling, the main button at the bottom.
private struct StepPage<Content: View>: View {
  let title: LocalizedStringKey
  var button: LocalizedStringKey?
  var enabled = true
  var busy = false
  var action: () -> Void = {}
  @ViewBuilder let content: Content

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        Text(title).font(.largeTitle.bold()).fixedSize(horizontal: false, vertical: true)
        content
      }
      .padding(24)
      .frame(maxWidth: 560, alignment: .leading)
      .frame(maxWidth: .infinity)
    }
    .safeAreaInset(edge: .bottom) {
      if let button {
        Button(action: action) {
          Group { if busy { ProgressView() } else { Text(button) } }.frame(maxWidth: 480)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(!enabled || busy)
        .padding()
      }
    }
  }
}

private struct Welcome: View {
  let next: () -> Void
  var body: some View {
    ScrollView {
      VStack(spacing: 28) {
        Image("Logo").resizable().frame(width: 96, height: 96).clipShape(.rect(cornerRadius: 22)).accessibilityHidden(true)
        VStack(spacing: 8) {
          Text(verbatim: "FinBites").font(.largeTitle.bold())
          Text("Entiende a dónde va cada euro de tu sueldo").font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        VStack(alignment: .leading, spacing: 20) {
          row("doc.badge.arrow.up", "Sube tus nóminas en PDF", "Los PDF que te da tu empresa, todos a la vez.")
          row("sparkles", "La IA las lee", "Saca cada concepto e importe, sin tu IBAN ni tu DNI, y comprueba que cuadra.")
          row("chart.pie", "Entiende tu dinero", "A dónde va tu bruto, cómo cambia cada año y cuánto te devolverá la renta.")
        }
        .frame(maxWidth: 440)
      }
      .padding(.top, 48).padding(24)
      .frame(maxWidth: .infinity)
    }
    .safeAreaInset(edge: .bottom) {
      Button(action: next) { Text("Empezar").frame(maxWidth: 480) }
        .buttonStyle(.borderedProminent).controlSize(.large).padding()
    }
  }

  func row(_ symbol: String, _ title: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
    HStack(alignment: .top, spacing: 14) {
      Image(systemName: symbol).font(.title2).foregroundStyle(.tint).frame(width: 36)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.headline)
        Text(text).font(.subheadline).foregroundStyle(.secondary)
      }
    }
    .accessibilityElement(children: .combine)
  }
}

/// A large selectable card (onboarding's choices).
struct ChoiceCard: View {
  let symbol: String, title: LocalizedStringKey, text: Text
  let selected: Bool
  var disabled = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(alignment: .top, spacing: 14) {
        Image(systemName: symbol).font(.title2).foregroundStyle(.tint).frame(width: 36)
        VStack(alignment: .leading, spacing: 4) {
          Text(title).font(.headline)
          text.font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 0)
        Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
      }
      .padding()
      .background(Color.card, in: .rect(cornerRadius: 16))
      .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), lineWidth: selected ? 2 : 1))
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .disabled(disabled)
    .opacity(disabled ? 0.5 : 1)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

private struct PlaceStep: View {
  let next: (_ server: Bool) -> Void
  @State private var server: Bool?

  var body: some View {
    StepPage(title: "¿Dónde guardamos tus datos?", button: "Continuar", enabled: server != nil, action: { next(server ?? false) }) {
      ChoiceCard(symbol: "icloud", title: "En este dispositivo",
                 text: Text("Tus nóminas se guardan en tu iPhone y se sincronizan con iCloud en tus otros dispositivos. Sin cuentas ni servidores."),
                 selected: server == false) { server = false }
      ChoiceCard(symbol: "server.rack", title: "En mi servidor de FinBites",
                 text: Text("Conéctate al servidor que ya usas en la web y verás las nóminas que ya tienes."), selected: server == true) { server = true }
      Text("Puedes cambiarlo después en Ajustes › Datos.").font(.footnote).foregroundStyle(.secondary)
    }
  }
}

/// iCloud's state, without touching CloudKit (an unsigned build has no container, and asking traps).
private struct ICloudStep: View {
  let next: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.openURL) private var openURL

  var body: some View {
    let localOnly = { if case .localOnly = model.store.status { return true }; return false }()
    let signedIn = FileManager.default.ubiquityIdentityToken != nil
    StepPage(title: "iCloud", button: signedIn && !localOnly ? "Continuar" : "Continuar así", action: next) {
      if localOnly {
        Label("Esta versión de la app no puede usar iCloud: tus datos se guardarán solo en este dispositivo.", systemImage: "internaldrive")
      } else if signedIn {
        Label("Se sincronizará con iCloud.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
      } else {
        Label("No has iniciado sesión en iCloud. Tus datos se guardarán solo en este dispositivo hasta que lo hagas.", systemImage: "icloud.slash")
        #if os(iOS)
        Button("Abrir Ajustes") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
        #endif
      }
    }
  }
}

struct ServerStep: View {
  let done: (_ hasData: Bool) -> Void
  /// Instead of switching to the server (Ajustes › Cambiar…: the move does it).
  var onSignedIn: ((APIClient, ServerUser) async -> Void)?
  @Environment(AppModel.self) private var model
  @State private var address = "https://finance.eliasruiz.com"
  @State private var client: APIClient?
  @State private var info: ServerInfo?
  @State private var error: String?
  @State private var busy = false
  @State private var signedIn: ServerUser?

  var body: some View {
    if let signedIn {
      let ps = model.store.payslips
      let years = ps.map(\.year)
      StepPage(title: "Hola, \(signedIn.name.isEmpty ? signedIn.email : signedIn.name)", button: "Continuar", action: { done(!ps.isEmpty) }) {
        if let lo = years.min(), let hi = years.max() {
          Text(lo == hi ? "Tienes \(nominas(ps.count)) de \(String(lo))." : "Tienes \(nominas(ps.count)) de \(String(lo)) a \(String(hi)).")
            .font(.title3).foregroundStyle(.secondary)
        } else {
          Text("Aún no tienes nóminas en este servidor.").font(.title3).foregroundStyle(.secondary)
        }
      }
    } else if let client, let info {
      SignInForm(client: client, info: info) { user in
        if let onSignedIn { await onSignedIn(client, user); return }
        await model.useServer(client, user: user)
        signedIn = user
      }
    } else {
      StepPage(title: "Tu servidor", button: "Conectar", enabled: !address.trimmingCharacters(in: .whitespaces).isEmpty, busy: busy, action: connect) {
        TextField("Dirección del servidor", text: $address, prompt: Text(verbatim: "https://nominas.ejemplo.es"))
          .textFieldStyle(.roundedBorder)
          .autocorrectionDisabled()
          #if os(iOS)
          .keyboardType(.URL)
          .textInputAutocapitalization(.never)
          .textContentType(.URL)
          #endif
          .onSubmit(connect)
        if let error { Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red) }
        if let info, info.setupNeeded, let c = client {
          Link("Abrir \(c.base.absoluteString)/setup", destination: c.base.appending(path: "setup"))
        }
      }
    }
  }

  func connect() {
    busy = true; error = nil
    Task {
      defer { busy = false }
      do {
        let base = try APIClient.normalize(address)
        let i = try await APIClient.info(base)
        if let p = i.problem(base: base, build: appBuild) {
          error = p
          if i.setupNeeded { info = i; client = APIClient(base: base) }
          return
        }
        client = APIClient(base: base); info = i
      } catch {
        self.error = (error as? APIError)?.message ?? String(localized: "No encuentro un servidor de FinBites en esa dirección.")
      }
    }
  }
}

/// Entrar / Crear cuenta on a server (onboarding, and again after a 401 with the email filled in).
struct SignInForm: View {
  let client: APIClient
  let info: ServerInfo?
  var email = ""
  let signedIn: (ServerUser) async -> Void
  @State private var creating = false
  @State private var name = ""
  @State private var mail = ""
  @State private var password = ""
  @State private var error: String?
  @State private var busy = false

  var body: some View {
    StepPage(title: creating ? "Crear cuenta" : "Iniciar sesión", button: creating ? "Crear cuenta" : "Entrar",
             enabled: !mail.isEmpty && password.count >= (creating ? 8 : 1), busy: busy, action: submit) {
      Text(client.base.host() ?? client.base.absoluteString).font(.subheadline).foregroundStyle(.secondary)
      VStack(spacing: 12) {
        if creating {
          TextField("Nombre", text: $name)
            #if os(iOS)
            .textContentType(.name)
            #endif
        }
        TextField("Email", text: $mail)
          .textContentType(.username)
          .autocorrectionDisabled()
          #if os(iOS)
          .keyboardType(.emailAddress)
          .textInputAutocapitalization(.never)
          #endif
        SecureField("Contraseña", text: $password, prompt: Text(creating ? "Mínimo 8 caracteres" : "Contraseña"))
          .textContentType(creating ? .newPassword : .password)
          .onSubmit(submit)
      }
      .textFieldStyle(.roundedBorder)
      if let error { Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red) }
      if let info, info.signup != .closed {
        Button(creating ? "¿Ya tienes cuenta? Entrar" : info.signup == .invite ? "Crear cuenta (solo con invitación)" : "¿No tienes cuenta? Crear cuenta") {
          creating.toggle(); error = nil
        }
        .buttonStyle(.borderless)
      }
    }
    .onAppear { if mail.isEmpty { mail = email } }
  }

  func submit() {
    guard !busy, !mail.isEmpty, !password.isEmpty else { return }
    busy = true; error = nil
    Task {
      defer { busy = false }
      do {
        let user = creating ? try await client.signup(name: name, email: mail, password: password)
                            : try await client.login(email: mail, password: password)
        await signedIn(user)
      } catch {
        self.error = (error as? APIError)?.message ?? error.localizedDescription
      }
    }
  }
}

private struct AIStep: View {
  let next: () -> Void
  @Environment(AppModel.self) private var model
  var body: some View {
    StepPage(title: "¿Qué IA lee tus nóminas?", button: "Continuar", enabled: model.ai.primary != nil, action: next) {
      AIChoice()
      Button("Ahora no") { next() }.buttonStyle(.borderless)
      Text("Podrás elegirla después en Ajustes.").font(.footnote).foregroundStyle(.secondary)
    }
  }
}

private struct AddStep: View {
  @Environment(AppModel.self) private var model
  @State private var importing = false
  @State private var picking = false

  var body: some View {
    StepPage(title: "Añade tus nóminas") {
      Text("Sube los PDF de tus nóminas, o empieza con una copia o con la demo.").foregroundStyle(.secondary)
      VStack(spacing: 12) {
        Button { picking = true } label: { Label("Elegir PDF", systemImage: "doc").frame(maxWidth: .infinity) }
          .buttonStyle(.borderedProminent)
        Button { importing = true } label: { Label("Importar copia JSON", systemImage: "curlybraces").frame(maxWidth: .infinity) }
          .buttonStyle(.bordered)
        Button { model.startDemo(); model.onboarded = true } label: { Label("Ver una demo", systemImage: "flask").frame(maxWidth: .infinity) }
          .buttonStyle(.bordered)
        Button("Más tarde") { model.onboarded = true }.buttonStyle(.borderless).padding(.top, 4)
      }
      .controlSize(.large)
    }
    .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
      if case .success(let url) = result {
        Task {
          await model.importJSON(url)
          if !model.store.payslips.isEmpty { model.onboarded = true }
        }
      }
    }
    .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
      guard case .success(let urls) = result, !urls.isEmpty else { return }
      model.uploads.add(urls.compactMap { url in
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        return (try? Data(contentsOf: url)).map { (url.lastPathComponent, $0) }
      })
      model.onboarded = true
      model.tab = .nominas
      model.uploads.showSheet = true
    }
  }
}

/// After a 401: the same server and email, the password again.
struct SignInAgainSheet: View {
  @Environment(AppModel.self) private var model
  var body: some View {
    if let a = model.account, let s = model.server {
      NavigationStack {
        VStack(spacing: 0) {
          Label("Tu sesión ha caducado: vuelve a entrar para sincronizar.", systemImage: "lock")
            .font(.subheadline).foregroundStyle(.secondary).padding([.horizontal, .top])
          SignInForm(client: s.client, info: nil, email: a.user.email) { user in await model.useServer(s.client, user: user) }
        }
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("Ahora no") { model.needsSignIn = false } }
          ToolbarItem(placement: .destructiveAction) { Button("Cerrar sesión") { Task { await model.signOut() } } }
        }
      }
      .frame(minWidth: 380, minHeight: 420)
    }
  }
}
