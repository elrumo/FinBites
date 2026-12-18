import FinanceCore
import FinanceData
import SwiftUI
import UserNotifications

/// Pagos periódicos › Avisos de pagos (shared/utils/reminders.ts): a notification and an email, `days` before each
/// recurring payment, for every one (those to come too) or only those picked. The settings live on the server
/// (`reminders` in GET /api/recurring, PUT /api/recurring/reminders), so the web and every device agree; the server
/// sends the emails, and each device schedules its own local notifications from `upcoming` (ReminderScheduler).
struct RemindersSheet: View {
  let r: JSONValue
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var app: Bool
  @State private var email: Bool
  @State private var days: Int
  @State private var all: Bool
  @State private var keys: [String]
  @State private var saving = false
  @State private var denied = false

  init(r: JSONValue) {
    self.r = r
    let s = r["reminders"]
    _app = State(initialValue: s?["app"]?.bool == true)
    _email = State(initialValue: s?["email"]?.bool == true)
    _days = State(initialValue: Int(s?["days"]?.number ?? 2))
    _all = State(initialValue: s?["all"]?.bool != false)
    _keys = State(initialValue: (s?["keys"]?.array ?? []).compactMap(\.string))
  }

  var body: some View {
    let canEmail = r["reminders"]?["canEmail"]?.bool == true
    let items = r["items"]?.array ?? []
    NavigationStack {
      Form {
        Section {
          Toggle(isOn: $app) {
            Text("Notificaciones en la app")
            Text("En tu iPhone, iPad y Mac con la app de FinBites.")
          }
          Toggle(isOn: $email) {
            Text("Por email")
            if canEmail { Text("A la dirección de tu cuenta.") } else { Text("Este servidor no envía emails.") }
          }
          .disabled(!canEmail && !email)
        } footer: {
          if app && denied { Text("Las notificaciones de FinBites están desactivadas en los ajustes del sistema.") }
        }
        Section {
          Stepper(value: $days, in: 0...30) {
            LabeledContent("Días antes") { Text(days, format: .number) }
          }
        } footer: {
          if days == 0 { Text("El mismo día del pago.") } else { Text("Te avisamos antes de cada pago periódico, por la mañana.") }
        }
        Section {
          Picker("De qué pagos", selection: $all) {
            Text("Todos los pagos periódicos").tag(true)
            Text("Solo los que elija").tag(false)
          }
          .pickerStyle(.inline)
          if !all {
            if items.isEmpty { Text("Aún no hay pagos periódicos: márcalos desde el calendario o añade uno con +.").foregroundStyle(.secondary) }
            ForEach(Array(items.enumerated()), id: \.offset) { _, i in
              let key = i["key"]?.string ?? ""
              Toggle(isOn: Binding(get: { keys.contains(key) }, set: { on in keys = on ? keys + [key] : keys.filter { $0 != key } })) {
                Text(verbatim: model.payeeName(key: key, i["payee"]?.string ?? ""))
              }
            }
          }
        } footer: {
          if all { Text("También los que aparezcan más adelante.") }
        }
      }
      .formStyle(.grouped)
      .navigationTitle("Avisos de pagos")
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Guardar") { Task { await save() } }.disabled(saving)
        }
      }
    }
    .frame(minWidth: 380, minHeight: 520)
    .task(id: app) { denied = await RecurringReminders.denied() }
  }

  func save() async {
    guard let s = model.store as? ServerStore else { return }
    saving = true
    defer { saving = false }
    do {
      if app { await RecurringReminders.ask() }
      _ = try await s.web("PUT", "/api/recurring/reminders", json: .object(JSONObject([
        ("app", .bool(app)), ("email", .bool(email)), ("days", .number(Double(days))), ("all", .bool(all)), ("keys", .array(keys.map(JSONValue.string)))
      ])))
      model.recurringChanges += 1
      dismiss()
    } catch {
      model.toast = Toast(text: error.localizedDescription, isError: true)
    }
  }
}

/// «Avisarme» in a recurring payment's menu while reminders are on: this one on or off (PUT /api/recurring/reminders).
struct ReminderToggle: View {
  let key: String
  /// GET /api/recurring's answer.
  let r: JSONValue
  @Environment(AppModel.self) private var model
  var body: some View {
    let s = r["reminders"]
    if s?["app"]?.bool == true || s?["email"]?.bool == true {
      let on = s?["all"]?.bool != false || (s?["keys"]?.array ?? []).contains { $0.string == key }
      Divider()
      Toggle("Avisarme", systemImage: "bell", isOn: Binding(get: { on }, set: { v in Task { await model.remind(key, v) } }))
    }
  }
}

extension AppModel {
  /// One recurring payment's reminders on or off; the screens and this device's notifications then follow.
  func remind(_ key: String, _ on: Bool) async {
    guard let s = store as? ServerStore else { return }
    do {
      _ = try await s.web("PUT", "/api/recurring/reminders", json: .object(JSONObject([("key", .string(key)), ("on", .bool(on))])))
      recurringChanges += 1
    } catch {
      toast = Toast(text: error.localizedDescription, isError: true)
    }
  }
}

/// Keeps this device's notifications in step with the server's reminders: on signing in or out, when the app comes to the
/// front (at most every 15 minutes) and after any recurring payment or reminder changes. With no server there are none.
struct ReminderScheduler: ViewModifier {
  @Environment(AppModel.self) private var model
  @Environment(\.scenePhase) private var phase
  @State private var last = Date.distantPast

  func body(content: Content) -> some View {
    content
      .task(id: phase) {
        UNUserNotificationCenter.current().delegate = ReminderPresenter.shared
        ReminderPresenter.model = model
        if phase == .active && Date.now.timeIntervalSince(last) > 15 * 60 { await refresh() }
      }
      .onChange(of: model.recurringChanges) { Task { await refresh() } }
      .onChange(of: model.account) { Task { await refresh() } }
  }

  func refresh() async {
    guard let s = model.store as? ServerStore else { return await RecurringReminders.schedule(nil, model: model) }
    // The server unreachable or signed out: the ones already scheduled stay, and the next time to the front tries again.
    guard let r = try? await s.web("GET", "/api/recurring") else { return }
    last = .now
    await RecurringReminders.schedule(r, model: model)
  }
}

/// Reminders show while the app is open too (on the Mac it often is), and tapping one opens Pagos periódicos, on Inicio.
/// The apps set it as the delegate when they start, so a tap that opens the app reaches it; one that comes before the
/// model is known waits for it.
final class ReminderPresenter: NSObject, UNUserNotificationCenterDelegate, Sendable {
  static let shared = ReminderPresenter()
  @MainActor static weak var model: AppModel? { didSet { if pending { open() } } }
  @MainActor private static var pending = false

  func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
    [.banner, .list, .sound]
  }

  func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
    guard response.notification.request.identifier.hasPrefix(RecurringReminders.prefix) else { return }
    await MainActor.run { Self.pending = true; Self.open() }
  }

  @MainActor private static func open() {
    guard let model else { return }
    pending = false
    model.tab = .inicio
    model.showRecurring = true
  }
}

enum RecurringReminders {
  static let prefix = "recurring."

  /// Asks to show notifications, the first time.
  static func ask() async {
    _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
  }

  static func denied() async -> Bool {
    await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
  }

  /// This device's reminders, all replaced by those `r` (GET /api/recurring's answer) asks for: each payment picked from
  /// `upcoming`, `days` before it at 9:00, the soonest 60 (iOS keeps 64). None whose time has passed, so opening the app
  /// again never repeats one. Amounts stay out while «Ocultar cifras» is on.
  @MainActor static func schedule(_ r: JSONValue?, model: AppModel) async {
    let center = UNUserNotificationCenter.current()
    center.removePendingNotificationRequests(withIdentifiers: await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) })
    guard let r, let s = r["reminders"], s["app"]?.bool == true else { return }
    if await center.notificationSettings().authorizationStatus == .notDetermined { await ask() }
    let days = Int(s["days"]?.number ?? 2), all = s["all"]?.bool != false
    let keys = Set((s["keys"]?.array ?? []).compactMap(\.string))
    let cal = Calendar.current
    let now = Date.now
    let due: [(Date, UNNotificationRequest)] = (r["upcoming"]?.array ?? []).compactMap { u in
      guard let day = u["date"]?.string, let key = u["key"]?.string, all || keys.contains(key),
            let d = parseISODate("\(day)T12:00:00.000Z"),
            let before = cal.date(byAdding: .day, value: -days, to: d),
            let fire = cal.date(bySettingHour: 9, minute: 0, second: 0, of: before), fire > now else { return nil }
      let content = UNMutableNotificationContent()
      content.title = model.payeeName(key: key, u["payee"]?.string ?? "")
      content.subtitle = String(localized: "Pago periódico")
      let when = when(day, today: localDay(fire))
      content.body = model.hideAmounts ? when : "\(when) · \(fmtMoney(Int(u["amount"]?.number ?? 0)))"
      content.sound = .default
      content.threadIdentifier = "recurring"
      let trigger = UNCalendarNotificationTrigger(dateMatching: cal.dateComponents([.year, .month, .day, .hour, .minute], from: fire), repeats: false)
      return (fire, UNNotificationRequest(identifier: "\(prefix)\(key)|\(day)", content: content, trigger: trigger))
    }
    for (_, req) in due.sorted(by: { $0.0 < $1.0 }).prefix(60) { try? await center.add(req) }
  }
}

/// Pagos periódicos' bell: the reminders' settings.
struct RemindersButton: View {
  /// GET /api/recurring's answer.
  let r: JSONValue
  @State private var open = false
  var body: some View {
    let on = r["reminders"]?["app"]?.bool == true || r["reminders"]?["email"]?.bool == true
    Button("Avisos de pagos", systemImage: on ? "bell.badge" : "bell") { open = true }
      .sheet(isPresented: $open) { RemindersSheet(r: r) }
  }
}
