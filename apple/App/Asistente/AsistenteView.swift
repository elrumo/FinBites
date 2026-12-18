import FinanceAI
import FinanceCore
import FinanceUI
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// Asistente (asistente.vue): ask about your payslips, shares or exchange rates; answers in Markdown with charts.
struct AsistenteView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.isCompact) private var compact
  @State private var showHistory = false
  #if os(macOS)
  @AppStorage("asistenteListWidth") private var listWidth = 260.0
  #endif

  var session: ChatSession { model.chatSession }

  var body: some View {
    // iPad and Mac: the conversations as a sidebar; iPhone: a sheet.
    if compact {
      conversation.sheet(isPresented: $showHistory) { ChatHistory() }
    } else {
      #if os(macOS)
      // Side by side, not a NavigationSplitView: an AppKit split inside a section lays out at the window's corner
      // (MacRootView keeps each section in a compositing group). The list's own header holds «Nueva conversación»,
      // since the window keeps the same toolbar on every section.
      HStack(spacing: 0) {
        ChatList(inSheet: false)
          .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
              Text("Conversaciones").font(.headline)
              Spacer()
              newChat.labelStyle(.iconOnly).buttonStyle(.borderless)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
          }
          .frame(width: listWidth)
        Divider().overlay { ResizeHandle(value: $listWidth, range: 220...340, reset: 260) }
        conversation
      }
      #else
      NavigationSplitView {
        ChatList(inSheet: false)
          .sectionTitle("Conversaciones")
          .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 340)
      } detail: {
        conversation
      }
      #endif
    }
  }

  var newChat: some View {
    Button("Nueva conversación", systemImage: "square.and.pencil") { session.new() }
      .disabled(session.messages.isEmpty)
      .help("Nueva conversación")
  }

  var conversation: some View {
    TabStack(tab: .asistente) {
      Group {
        if model.store.payslips.isEmpty {
          NoDataView()
        } else {
          Conversation()
        }
      }
      .sectionTitle(verbatim: session.chat.messages.isEmpty ? String(localized: "Asistente") : session.chat.title.isEmpty ? (session.messages.first?.content ?? String(localized: "Asistente")) : session.chat.title)
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      #if os(iOS)
      .toolbar {
        // iPhone: Tableros is pushed from here; the conversations open as a sheet.
        if compact {
          ToolbarItemGroup(placement: .topBarLeading) {
            NavigationLink(value: AppTab.tableros) { Label("Tableros", systemImage: "square.grid.2x2") }
              .help("Tableros")
            Button("Conversaciones", systemImage: "clock.arrow.circlepath") { showHistory = true }
              .help("Conversaciones")
          }
        }
        ToolbarItem { newChat }
      }
      #endif
      .accountButton()
      .onChange(of: model.newChatRequest) { session.new() }
    }
  }
}

private struct Conversation: View {
  @Environment(AppModel.self) private var model
  var session: ChatSession { model.chatSession }

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 18) {
        if session.messages.isEmpty {
          Suggestions { session.send($0) }
        }
        ForEach(Array(session.messages.enumerated()), id: \.element.id) { i, m in
          if m.role == "user" {
            UserBubble(turn: m)
          } else {
            AnswerView(turn: m, live: session.streaming && i == session.messages.count - 1)
          }
        }
        if let error = session.error {
          Label(error, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.red)
        }
      }
      .padding()
      .frame(maxWidth: 820)
      .frame(maxWidth: .infinity)
    }
    .defaultScrollAnchor(.bottom)
    .scrollDismissesKeyboard(.interactively)
    .safeAreaInset(edge: .bottom) { PromptBar() }
  }
}

private struct Suggestions: View {
  let ask: (String) -> Void
  /// Shown and sent in the person's language: the AI reads every one.
  var items: [(String, String)] {
    [("building.columns", String(localized: "Ayúdame a preparar mi renta \(String(RentaPrompts.rentaYear())): ¿qué deducciones o ingresos me faltan?")),
     ("trophy", String(localized: "¿Cuánto he cobrado en incentivos cada año?")),
     ("chart.bar", String(localized: "Compara mi líquido medio mensual entre años")),
     ("percent", String(localized: "¿Qué mes tuvo la retención de IRPF más alta y por qué?")),
     ("chart.bar.xaxis", String(localized: "¿Cuánto valen hoy mis acciones ESPP y RSU?"))]
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("¿Qué quieres saber de tu dinero?").font(.title2.bold()).padding(.top, 24)
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 10)], spacing: 10) {
        ForEach(items, id: \.1) { symbol, text in
          Button { ask(text) } label: {
            HStack(alignment: .top, spacing: 10) {
              Image(systemName: symbol).foregroundStyle(.tint)
              Text(text).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .background(Color.card, in: .rect(cornerRadius: 14))
          }
          .buttonStyle(.plain)
        }
      }
    }
  }
}

private struct UserBubble: View {
  let turn: ChatTurn
  var body: some View {
    HStack {
      Spacer(minLength: 48)
      VStack(alignment: .trailing, spacing: 6) {
        ForEach(turn.files, id: \.name) { f in Label(f.name, systemImage: f.url != nil ? "photo" : "doc.text").font(.caption).foregroundStyle(.secondary) }
        if !turn.content.isEmpty {
          Text(turn.content)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.tint, in: .rect(cornerRadius: 18))
            .foregroundStyle(.white)
            .textSelection(.enabled)
            .privateAmount()
        }
      }
    }
  }
}

private struct AnswerView: View {
  let turn: ChatTurn
  let live: Bool
  @Environment(AppModel.self) private var model

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      StepsView(steps: turn.steps?.array ?? [], thinking: live && turn.content.isEmpty)
      if !turn.content.isEmpty {
        MarkdownView(turn.content, streaming: live).privateAmount()
      }
    }
    .contextMenu {
      Button("Copiar", systemImage: "doc.on.doc") { Pasteboard.copy(turn.content) }
      ShareLink(item: turn.content)
      Button("Volver a generar", systemImage: "arrow.clockwise") { model.chatSession.regenerate() }.disabled(model.chatSession.streaming)
    }
  }
}

/// The floating prompt bar: attach, text, send / stop, and which engine answers.
private struct PromptBar: View {
  @Environment(AppModel.self) private var model
  @State private var text = ""
  @State private var files: [ChatFile] = []
  @State private var picking = false
  @FocusState private var focused: Bool

  var session: ChatSession { model.chatSession }

  var body: some View {
    VStack(spacing: 6) {
      if !files.isEmpty {
        ScrollView(.horizontal) {
          HStack {
            ForEach(Array(files.enumerated()), id: \.offset) { i, f in
              HStack(spacing: 4) {
                Image(systemName: f.url != nil ? "photo" : "doc.text")
                Text(f.name).lineLimit(1)
                Button { files.remove(at: i) } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).accessibilityLabel("Quitar \(f.name)")
              }
              .font(.caption).padding(.horizontal, 8).padding(.vertical, 4).background(.quaternary, in: .capsule)
            }
          }
        }
        .scrollIndicators(.hidden)
      }
      HStack(alignment: .bottom, spacing: 8) {
        Button { picking = true } label: { Image(systemName: "paperclip").font(.title3) }
          .buttonStyle(.plain).accessibilityLabel("Adjuntar").help("Adjuntar")
          .frame(width: 36, height: 36)
        TextField("Pregunta sobre tus nóminas, acciones o divisas…", text: $text, axis: .vertical)
          .lineLimit(1...6)
          .focused($focused)
          .textFieldStyle(.plain)
          .padding(.vertical, 8)
          .onSubmit(send)
        if session.streaming {
          Button { session.stop() } label: { Image(systemName: "stop.circle.fill").font(.title) }
            .buttonStyle(.plain).accessibilityLabel("Detener").help("Detener")
        } else {
          Button(action: send) { Image(systemName: "arrow.up.circle.fill").font(.title) }
            .buttonStyle(.plain).disabled(text.trimmed.isEmpty && files.isEmpty)
            .accessibilityLabel("Enviar").help("Enviar")
        }
      }
      .padding(.horizontal, 10).padding(.vertical, 4)
      // A fixed radius, so a question of several lines is a rounded box, not a stretched pill.
      .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22))
      EngineLine()
    }
    .padding(.horizontal)
    .padding(.bottom, 8)
    .fileImporter(isPresented: $picking, allowedContentTypes: [.image, .pdf, .plainText, .commaSeparatedText, .json], allowsMultipleSelection: true) { result in
      guard case .success(let urls) = result else { return }
      files += urls.prefix(10 - files.count).compactMap(Self.read)
    }
  }

  func send() {
    let t = text.trimmed
    guard !t.isEmpty || !files.isEmpty else { return }
    session.send(t, files: files)
    text = ""
    files = []
  }

  /// An attachment as the web keeps it: images as a scaled JPEG data: URL, documents as their text.
  static func read(_ url: URL) -> ChatFile? {
    let ok = url.startAccessingSecurityScopedResource()
    defer { if ok { url.stopAccessingSecurityScopedResource() } }
    let name = url.lastPathComponent
    let type = UTType(filenameExtension: url.pathExtension) ?? .data
    if type.conforms(to: .pdf) {
      guard let doc = PDFDocument(url: url) else { return nil }
      return ChatFile(name: name, type: "application/pdf", text: String((doc.string ?? "").prefix(50_000)))
    }
    if type.conforms(to: .image), let data = try? Data(contentsOf: url), let jpeg = ImageScaler.jpeg(data, longSide: 1568) {
      return ChatFile(name: name, type: "image/jpeg", url: "data:image/jpeg;base64," + jpeg.base64EncodedString())
    }
    guard let s = try? String(contentsOf: url, encoding: .utf8) else { return nil }
    return ChatFile(name: name, type: type.preferredMIMEType ?? "text/plain", text: String(s.prefix(50_000)))
  }
}

/// The AI that answers this conversation, as a menu: tap it to pick another engine (and, on the server, its model)
/// for this conversation only. A new conversation starts with the one chosen in Ajustes.
private struct EngineLine: View {
  @Environment(AppModel.self) private var model
  @State private var options: [(id: EngineID, name: String)] = []
  @State private var serverModels: [String] = []

  private var session: ChatSession { model.chatSession }
  private var current: EngineID? { session.engine ?? options.first?.id }

  var body: some View {
    Menu {
      ForEach(options, id: \.id) { o in
        if o.id == .server, serverModels.count > 1 {
          Menu(o.name) {
            Button { pick(.server, nil) } label: { check(current == .server && session.serverModel == nil, String(localized: "El de siempre")) }
            ForEach(serverModels, id: \.self) { m in
              Button { pick(.server, m) } label: { check(current == .server && session.serverModel == m, m) }
            }
          }
        } else {
          Button { pick(o.id, nil) } label: { check(current == o.id, o.name) }
        }
      }
      Divider()
      Text("Solo para esta conversación")
    } label: {
      HStack(spacing: 3) {
        Text(label)
        if options.count > 1 || serverModels.count > 1 { Image(systemName: "chevron.up.chevron.down").imageScale(.small) }
      }
      .font(.caption2).foregroundStyle(.secondary)
      .contentShape(.rect)
    }
    .menuStyle(.button).buttonStyle(.plain)
    .disabled(options.count < 2 && serverModels.count < 2)
    .accessibilityLabel(Text("IA: \(label)"))
    .task(id: model.ai) { await load() }
  }

  private var label: String {
    guard let id = current, let name = options.first(where: { $0.id == id })?.name else { return String(localized: "Elige una IA en Ajustes") }
    if id == .server, let m = session.serverModel { return "\(name) · \(m)" }
    return name
  }

  @ViewBuilder private func check(_ on: Bool, _ text: String) -> some View {
    if on { Label(text, systemImage: "checkmark") } else { Text(text) }
  }

  private func pick(_ id: EngineID, _ m: String?) {
    session.engine = id
    session.serverModel = m
  }

  /// The engines this device can use now, the usual one first.
  private func load() async {
    // The on-device model is small: it reads the data well but often gets sums and comparisons wrong.
    #if os(macOS)
    let onDevice = String(localized: "Apple Intelligence · en tu Mac · comprueba sus cuentas")
    #else
    let onDevice = String(localized: "Apple Intelligence · en tu iPhone · comprueba sus cuentas")
    #endif
    var list: [(id: EngineID, name: String)] = []
    let first = model.ai.primary == .server ? .server : await model.router(preferring: nil).engines(for: .ask).first?.id
    for (id, e) in model.engines.sorted(by: { $0.key.rawValue < $1.key.rawValue }) where await e.availability() == .ready {
      let name = id == .server ? String(localized: "La IA de tu servidor") : id == .appleOnDevice ? onDevice : e.displayName
      if id == first { list.insert((id, name), at: 0) } else { list.append((id, name)) }
    }
    options = list
    if let s = model.server, list.contains(where: { $0.id == .server }),
       case .array(let ms)? = try? await s.web("GET", "/api/native/v1/models?for=ask") {
      serverModels = ms.compactMap(\.string)
    }
  }
}

/// The conversations, newest first: open, delete (swipe or context menu), new.
private struct ChatHistory: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      ChatList(inSheet: true)
        .navigationTitle("Conversaciones")
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } }
          ToolbarItem(placement: .primaryAction) {
            Button("Nueva conversación", systemImage: "square.and.pencil") { model.chatSession.new(); dismiss() }
          }
        }
    }
    .macSheet(width: 380, height: 440)
  }
}

/// The saved conversations, newest first. In the sheet, opening one closes it.
private struct ChatList: View {
  let inSheet: Bool
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var deleting: ChatSummary?

  var body: some View {
    List {
      ForEach(model.store.chats) { c in
        Button {
          Task { await model.chatSession.open(c.id) }
          if inSheet { dismiss() }
        } label: {
          VStack(alignment: .leading, spacing: 2) {
            Text(c.title).lineLimit(2).privateAmount()
            Text(c.updatedAt.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(.secondary)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowBackground(!inSheet && model.chatSession.chat.id == c.id ? Color.accentColor.opacity(0.15) : nil)
        .accessibilityAddTraits(model.chatSession.chat.id == c.id ? .isSelected : [])
        .swipeActions { Button("Eliminar", systemImage: "trash", role: .destructive) { deleting = c } }
        .contextMenu { Button("Eliminar", systemImage: "trash", role: .destructive) { deleting = c } }
      }
    }
    .overlay { if model.store.chats.isEmpty { ContentUnavailableView("Sin conversaciones", systemImage: "bubble.left", description: Text("Las que empieces aparecerán aquí.")) } }
    .confirmationDialog("¿Eliminar «\(deleting?.title ?? "")»? No se puede deshacer.", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
      Button("Eliminar", role: .destructive) {
        guard let c = deleting else { return }
        Task {
          await model.run { try await model.store.delete(chat: c.id) }
          if model.chatSession.chat.id == c.id { model.chatSession.new() }
        }
      }
    }
  }
}
