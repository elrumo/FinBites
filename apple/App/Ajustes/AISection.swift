import FinanceAI
import FinanceServer
import SwiftUI

/// The AI choice: onboarding's step 4 and Ajustes › Inteligencia (AI.md, "In onboarding and Ajustes").
struct AIChoice: View {
  @Environment(AppModel.self) private var model
  @State private var apple = EngineAvailability.hidden
  @State private var pcc = EngineAvailability.hidden
  @State private var editingCustom = false

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if apple != .hidden {
        ChoiceCard(symbol: "apple.intelligence", title: "Apple Intelligence", text: appleText, selected: model.ai.primary == .appleOnDevice,
                   disabled: { if case .unavailable = apple { return true }; return false }()) { model.ai.primary = .appleOnDevice }
      }
      if model.storage == .server, model.serverInfo?.serverAI == true {
        ChoiceCard(symbol: "server.rack", title: "La IA de tu servidor", text: Text("La que configuraste en el servidor."),
                   selected: model.ai.primary == .server) { model.ai.primary = .server }
      }
      ChoiceCard(symbol: "key", title: "Tu propia IA",
                 text: model.ai.custom.map { c in
                   Text(verbatim: "\(c.provider == .anthropic ? "Anthropic" : String(localized: "Compatible con OpenAI")) · \(c.model)")
                 } ?? Text("OpenAI, Anthropic, Ollama, LM Studio u otra compatible, con tu clave."),
                 selected: model.ai.primary == .custom) { editingCustom = true }
    }
    .task {
      apple = await AppleOnDevice().availability()
      #if FB_PCC
      pcc = await ApplePrivateCloud().availability()
      #endif
    }
    .task { await model.loadServerInfo() }
    .sheet(isPresented: $editingCustom) { CustomAIForm() }
  }

  var appleText: Text {
    switch apple {
    case .downloading: Text("Descargándose en tu dispositivo. Podrás usarla en cuanto termine.")
    case .unavailable(let why): Text(why)
    default: pcc == .ready ? Text("Con Private Cloud Compute de Apple, que no guarda nada. Sin conexión, en tu iPhone.")
      : Text("En tu iPhone, privado. Si hace falta, con Private Cloud Compute de Apple.")
    }
  }
}

/// Tu propia IA: provider, URL, key, "Probar conexión" and the model (the web's AiForm).
struct CustomAIForm: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var provider = CustomEndpointConfig.Provider.openAI
  @State private var url = ""
  @State private var key = ""
  @State private var models: [String] = []
  @State private var chosen = ""
  @State private var error: String?
  @State private var testing = false

  var config: CustomEndpointConfig { CustomEndpointConfig(provider: provider, url: url.trimmingCharacters(in: .whitespaces), model: chosen) }

  var body: some View {
    NavigationStack {
      Form {
        Picker("Proveedor", selection: $provider) {
          Text("Compatible con OpenAI").tag(CustomEndpointConfig.Provider.openAI)
          Text(verbatim: "Anthropic").tag(CustomEndpointConfig.Provider.anthropic)
        }
        TextField("URL de la API (opcional)", text: $url, prompt: Text(verbatim: provider == .anthropic ? "https://api.anthropic.com/v1" : "https://api.openai.com/v1"))
          .autocorrectionDisabled()
          #if os(iOS)
          .keyboardType(.URL).textInputAutocapitalization(.never)
          #endif
        SecureField("Clave de API", text: $key)
        Section {
          Button(testing ? "Probando…" : "Probar conexión") { test() }.disabled(testing)
          if let error { Text(error).foregroundStyle(.red) }
          if !models.isEmpty {
            Picker("Modelo", selection: $chosen) { ForEach(models, id: \.self) { Text($0).tag($0) } }
          }
        } footer: {
          Text("Tu clave se guarda en el llavero de iCloud. Lo que lee la IA (sin tu IBAN ni tu DNI) se envía a ese proveedor.")
        }
      }
      .formStyle(.grouped)
      .navigationTitle("Tu propia IA")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Guardar") {
            Keychain.set(key, Keychain.ai, AppModel.keyAccount(config))
            model.ai.custom = config
            model.ai.primary = .custom
            dismiss()
          }
          .disabled(chosen.isEmpty)
        }
      }
      .onAppear {
        if let c = model.ai.custom {
          provider = c.provider; url = c.url; chosen = c.model; models = [c.model]
          key = Keychain.get(Keychain.ai, AppModel.keyAccount(c)) ?? ""
        }
      }
    }
    .macSheet(width: 420, height: 420)
  }

  func test() {
    testing = true; error = nil
    Task {
      defer { testing = false }
      do {
        models = try await CustomEndpoint.models(config, key: key)
        if !models.contains(chosen) { chosen = models.first ?? "" }
        if models.isEmpty { error = String(localized: "La API no devolvió ningún modelo") }
      } catch {
        self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
      }
    }
  }
}
