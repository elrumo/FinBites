import FinanceCore
import FinanceData
import FinanceUI
import SwiftUI

// The user's own categories: making one, changing its name, icon or colour, deleting it (NewCategory.vue), and the
// dropdowns movements and payees pick theirs from.

extension AppModel {
  /// Keeps the user's categories (on the server, or in iCloud) as `list` → whether it saved.
  func saveCategories(_ list: [TxnCategory]) async -> Bool {
    let json = JSONValue.array(list.map(\.json))
    do {
      if let s = store as? ServerStore {
        userCategories = cleanCategories(try await s.web("PUT", "/api/categories", json: json))
      } else {
        userCategories = cleanCategories(json)
        settings.categories = JSONValue.array(userCategories.map(\.json)).stringify()
      }
      return true
    } catch {
      toast = Toast(text: error.localizedDescription, isError: true)
      return false
    }
  }

  /// «Nueva categoría…»: kept with the others, then its id.
  func addCategory(_ label: String, icon: String = "i-lucide-tag", color: String? = nil) async -> String? {
    guard await saveCategories(userCategories + [TxnCategory(id: "", label: label, icon: icon, color: color)]) else { return nil }
    let key = categoryId(label)
    return userCategories.first { $0.id == key || categoryId($0.label) == key }?.id
  }

  /// Whether `label` names a category already, the app's or another of the user's than `except`.
  func categoryTaken(_ label: String, except: String? = nil) -> Bool {
    let key = categoryId(label)
    return TXN_CATEGORIES.contains { $0.id == key } || userCategories.contains { $0.id != except && ($0.id == key || categoryId($0.label) == key) }
  }
}

extension TxnCategory {
  /// As stored (money.ts UserCategory); a new one has no id yet: it gets its name's.
  var json: JSONValue {
    .object(JSONObject([("id", id.isEmpty ? nil : .string(id)), ("label", .string(label)), ("icon", .string(icon)), ("color", color.map(JSONValue.string))]))
  }
  /// Its colour; the app's own and the ones without one, the accent.
  var tint: Color { .category(color) }
}

extension Color {
  /// A category's colour (CATEGORY_COLORS) → the system's; none, the accent.
  static func category(_ name: String?) -> Color {
    switch name {
    case "red": .red
    case "orange": .orange
    case "yellow": .yellow
    case "green": .green
    case "mint": .mint
    case "teal": .teal
    case "cyan": .cyan
    case "blue": .blue
    case "indigo": .indigo
    case "purple": .purple
    case "pink": .pink
    case "brown": .brown
    case "gray": .gray
    default: .accentColor
    }
  }
}

/// The icons a category of the user's may have: the web's (NewCategory.vue), then the app's own categories'.
let CATEGORY_ICONS = ["tag", "paw-print", "baby", "graduation-cap", "gift", "dumbbell", "shirt", "book-open", "gamepad-2", "music",
                      "coffee", "wrench", "briefcase", "heart", "smartphone", "scissors", "fuel", "hand-heart", "house", "car",
                      "utensils", "shopping-bag", "shopping-basket", "ticket", "plane", "heart-pulse", "piggy-bank", "landmark",
                      "store", "credit-card"].map { "i-lucide-" + $0 }

/// A colour's name, for VoiceOver.
private func colorName(_ c: String?) -> String {
  switch c {
  case "red": String(localized: "Rojo")
  case "orange": String(localized: "Naranja")
  case "yellow": String(localized: "Amarillo")
  case "green": String(localized: "Verde")
  case "mint": String(localized: "Menta")
  case "teal": String(localized: "Verde azulado")
  case "cyan": String(localized: "Cian")
  case "blue": String(localized: "Azul")
  case "indigo": String(localized: "Índigo")
  case "purple": String(localized: "Morado")
  case "pink": String(localized: "Rosa")
  case "brown": String(localized: "Marrón")
  case "gray": String(localized: "Gris")
  default: String(localized: "El de la app")
  }
}

/// A category of the user's: a new one (`editing` nil; `created` gets its id) or one to rename, give another icon or
/// colour, or delete. Its movements keep it through a new name: its id stays.
struct CategoryEditor: View {
  var editing: TxnCategory?
  var created: (String) -> Void = { _ in }
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var label = ""
  @State private var icon = CATEGORY_ICONS[0]
  @State private var color: String?
  @State private var busy = false
  @State private var deleting = false

  var body: some View {
    let name = label.trimmed
    let taken = !name.isEmpty && model.categoryTaken(name, except: editing?.id)
    NavigationStack {
      Form {
        Section {
          HStack(spacing: 12) {
            IconBadge(lucide: icon, tint: .category(color))
            TextField("Nombre", text: $label, prompt: Text("Mascotas"))
              .autocorrectionDisabled()
              .onChange(of: label) { if label.count > 40 { label = String(label.prefix(40)) } }
              .onSubmit(save)
          }
        } footer: {
          if taken { Text("Ya hay una categoría con ese nombre.").foregroundStyle(.red) }
        }
        Section("Icono") {
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 6)], spacing: 6) {
            ForEach(CATEGORY_ICONS, id: \.self) { i in
              let on = icon == i
              Button { icon = i } label: {
                Image(systemName: LucideSymbols.symbol(i)).font(.title3)
                  .foregroundStyle(on ? Color.category(color) : Color.primary)
                  .frame(width: 44, height: 44)
                  .background(on ? Color.category(color).opacity(0.15) : .clear, in: .rect(cornerRadius: 10))
                  .contentShape(.rect)
              }
              .buttonStyle(.plain)
              .accessibilityLabel(Text(verbatim: String(i.dropFirst(9))))
              .accessibilityAddTraits(on ? .isSelected : [])
            }
          }
          .padding(.vertical, 4)
        }
        Section("Color") {
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 36), spacing: 8)], spacing: 10) {
            ForEach([nil] + CATEGORY_COLORS.map(Optional.some), id: \.self) { (c: String?) in
              let on = color == c
              Button { color = c } label: {
                Circle().fill(Color.category(c)).frame(width: 30, height: 30)
                  .overlay { if on { Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(.white) } }
                  .padding(3)
                  .overlay { if on { Circle().strokeBorder(Color.category(c), lineWidth: 2) } }
                  .contentShape(.circle)
              }
              .buttonStyle(.plain)
              .accessibilityLabel(Text(colorName(c)))
              .accessibilityAddTraits(on ? .isSelected : [])
            }
          }
          .padding(.vertical, 4)
        }
        if editing != nil {
          Section {
            Button("Eliminar categoría", systemImage: "trash", role: .destructive) { deleting = true }.foregroundStyle(.red)
          }
        }
      }
      .formStyle(.grouped)
      .navigationTitle(editing == nil ? "Nueva categoría" : "Editar categoría")
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button(editing == nil ? "Crear" : "Guardar", action: save).disabled(name.isEmpty || taken || busy)
        }
      }
      .deleteCategoryAlert(editing, isPresented: $deleting) { dismiss() }
    }
    .macSheet(width: 440, height: 600)
    .onAppear {
      guard let editing else { return }
      label = editing.label; icon = editing.icon; color = editing.color
    }
  }

  func save() {
    let name = label.trimmed
    guard !name.isEmpty, !busy, !model.categoryTaken(name, except: editing?.id) else { return }
    busy = true
    Task {
      defer { busy = false }
      if let editing {
        let c = TxnCategory(id: editing.id, label: name, icon: icon, color: color)
        if await model.saveCategories(model.userCategories.map { $0.id == editing.id ? c : $0 }) { dismiss() }
      } else if let id = await model.addCategory(name, icon: icon, color: color) {
        dismiss()
        created(id)
      }
    }
  }
}

extension View {
  /// «¿Eliminar la categoría?», then gone from the list; its movements keep it until they're filed again.
  func deleteCategoryAlert(_ c: TxnCategory?, isPresented: Binding<Bool>, done: @escaping () -> Void = {}) -> some View {
    modifier(DeleteCategory(category: c, isPresented: isPresented, done: done))
  }
}

private struct DeleteCategory: ViewModifier {
  let category: TxnCategory?
  @Binding var isPresented: Bool
  let done: () -> Void
  @Environment(AppModel.self) private var model

  func body(content: Content) -> some View {
    content.alert(Text("¿Eliminar «\(category?.label ?? "")»?"), isPresented: $isPresented) {
      Button("Eliminar", role: .destructive) {
        guard let id = category?.id else { return }
        Task { if await model.saveCategories(model.userCategories.filter { $0.id != id }) { done() } }
      }
      Button("Cancelar", role: .cancel) {}
    } message: {
      Text("Sus movimientos no se borran: la siguen teniendo hasta que los pases a otra.")
    }
  }
}

/// The user's own categories: one to change, «Nueva categoría…», and a swipe (or right click) to delete.
struct CategoriesSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var editing: TxnCategory?
  @State private var creating = false
  @State private var deleting: TxnCategory?

  var body: some View {
    NavigationStack {
      List {
        Section {
          ForEach(model.userCategories) { c in
            Button { editing = c } label: {
              HStack(spacing: 12) {
                IconBadge(lucide: c.icon, tint: c.tint)
                Text(verbatim: c.label).foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
              }
              .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .swipeActions { Button("Eliminar", systemImage: "trash", role: .destructive) { deleting = c } }
            .contextMenu {
              Button("Editar…", systemImage: "pencil") { editing = c }
              Button("Eliminar", systemImage: "trash", role: .destructive) { deleting = c }
            }
          }
        } footer: {
          Text(model.userCategories.isEmpty ? "Aún no has creado ninguna. Las de la app no se pueden cambiar." : "Las de la app no se pueden cambiar.")
        }
        Section { Button("Nueva categoría…", systemImage: "plus") { creating = true } }
      }
      .navigationTitle("Tus categorías")
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
      .sheet(item: $editing) { CategoryEditor(editing: $0) }
      .sheet(isPresented: $creating) { CategoryEditor() }
      .deleteCategoryAlert(deleting, isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }))
    }
    .macSheet(width: 440, height: 520)
    .task { if model.userCategories.isEmpty { await model.loadCategories() } }
  }
}

// MARK: - Picking them

/// What a category dropdown offers past the categories: '+' makes one, '~' lists the user's to change.
enum CategoryAction { static let new = "+", edit = "~" }

/// The main category's choices for a Picker: none, every category, then «Nueva categoría…» and «Editar categorías…»
/// (tags CategoryAction's: pick them through `categoryChoice`).
struct CategoryChoices: View {
  @Environment(AppModel.self) private var model
  var body: some View {
    Text("Sin categoría").tag("")
    ForEach(model.allCategories) { Label(model.categoryName($0.id), systemImage: LucideSymbols.symbol($0.icon)).tag($0.id) }
    Divider()
    Label("Nueva categoría…", systemImage: "plus").tag(CategoryAction.new)
    Label("Editar categorías…", systemImage: "pencil").tag(CategoryAction.edit)
  }
}

/// A Picker's selection over CategoryChoices: the two actions open their sheet (categorySheets) and keep the choice.
func categoryChoice(_ selection: Binding<String>, sheet: Binding<CategorySheet?>) -> Binding<String> {
  Binding(get: { selection.wrappedValue }, set: {
    switch $0 {
    case CategoryAction.new: sheet.wrappedValue = .new
    case CategoryAction.edit: sheet.wrappedValue = .edit
    default: selection.wrappedValue = $0
    }
  })
}

enum CategorySheet: Identifiable {
  case new, edit
  var id: Self { self }
}

extension View {
  /// The sheets a category dropdown opens: «Nueva categoría» (`created` gets its id) and the user's categories.
  func categorySheets(_ sheet: Binding<CategorySheet?>, created: @escaping (String) -> Void) -> some View {
    self.sheet(item: sheet) {
      switch $0 {
      case .new: CategoryEditor(created: created)
      case .edit: CategoriesSheet()
      }
    }
  }
}

/// Secondary categories as a dropdown, like the main one: any but the main one, ticked or not (it stays open to tick
/// several), «Nueva categoría…» (made and ticked) and «Editar categorías…». `tinted` like a Picker outside a Form.
struct SecondaryMenu: View {
  @Binding var selection: [String]
  let main: String
  var tinted = false
  @Environment(AppModel.self) private var model
  @State private var sheet: CategorySheet?

  var body: some View {
    let subs = selection.filter { $0 != main }
    Menu {
      ForEach(model.allCategories.filter { $0.id != main }) { c in
        Toggle(isOn: Binding(get: { selection.contains(c.id) }, set: { on in
          if on { selection.append(c.id) } else { selection.removeAll { $0 == c.id } }
        })) {
          Label(model.categoryName(c.id), systemImage: LucideSymbols.symbol(c.icon))
        }
        .keepsMenuOpen()
      }
      Divider()
      Button("Nueva categoría…", systemImage: "plus") { sheet = .new }
      Button("Editar categorías…", systemImage: "pencil") { sheet = .edit }
    } label: {
      HStack(spacing: 4) {
        Text(subs.isEmpty ? String(localized: "Ninguna") : model.categoryNames(subs)).multilineTextAlignment(.trailing)
        Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.medium)).accessibilityHidden(true)
      }
      .foregroundStyle(tinted ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text("Categorías secundarias"))
    .accessibilityValue(Text(subs.isEmpty ? String(localized: "Ninguna") : model.categoryNames(subs)))
    .categorySheets($sheet) { id in if !selection.contains(id) { selection.append(id) } }
  }
}

extension View {
  /// Keeps the menu open after this item, to tick several (iOS; a Mac's menu closes).
  @ViewBuilder func keepsMenuOpen() -> some View {
    #if os(iOS)
    menuActionDismissBehavior(.disabled)
    #else
    self
    #endif
  }
}
