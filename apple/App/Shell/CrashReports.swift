import Foundation
#if canImport(MetricKit)
import MetricKit
#endif

/// Crashes and hangs go to Bugsink (HelpBites' FinBites project) as Sentry events, with no SDK (AGENTS.md).
///
/// MetricKit hands them over only when the person shares analytics with app developers (Ajustes › Privacidad y
/// seguridad › Análisis y mejoras), on the next launch. They carry stack addresses, the device model and the OS, never
/// payslip data: an Objective-C exception sends its format string, not its values. A build with no
/// `FB_BUGSINK_DSN` (Config/Local.xcconfig) sends nothing.
enum CrashReports {
  static func start() {
    #if canImport(MetricKit)
    // ponytail: 26.x sends nothing (MetricManager is 27+); MXMetricManager's payloads if those users matter.
    guard #available(iOS 27, macOS 27, *),
      let dsn = Bundle.main.object(forInfoDictionaryKey: "FBBugsinkDSN") as? String,
      let url = URL(string: dsn), let key = url.user(percentEncoded: false), let project = url.pathComponents.last,
      var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
    else { return }
    parts.user = nil
    parts.path = "/api/\(project)/envelope/"
    guard let endpoint = parts.url else { return }
    Task.detached(priority: .utility) {
      for await report in MetricManager().diagnosticReports {
        guard let event = event(report), let body = try? envelope(event, dsn: dsn) else { continue }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Sentry sentry_version=7, sentry_key=\(key), sentry_client=finbites/1", forHTTPHeaderField: "X-Sentry-Auth")
        request.httpBody = body
        // ponytail: offline, the report is lost (MetricKit delivers it once); keep it in a file to retry if that bites.
        _ = try? await URLSession.shared.data(for: request)
      }
    }
    #endif
  }

  /// One envelope with one event: what `/api/<project>/envelope/` takes.
  static func envelope(_ event: [String: Any], dsn: String) throws -> Data {
    let body = try JSONSerialization.data(withJSONObject: event)
    let header = try JSONSerialization.data(withJSONObject: ["event_id": event["event_id"] ?? "", "dsn": dsn])
    let item = try JSONSerialization.data(withJSONObject: ["type": "event", "length": body.count])
    return [header, item, body].reduce(Data()) { $0 + $1 + Data("\n".utf8) }
  }

  #if canImport(MetricKit)
  @available(iOS 27, macOS 27, *)
  static func event(_ report: DiagnosticReport) -> [String: Any]? {
    let level: String, type: String, value: String, tree: CallStackTree
    switch report.result {
    case .crash(let crash):
      level = "fatal"
      type = crash.exceptionReason?.exceptionName ?? crash.terminationCategory?.description ?? "Crash"
      value = crash.exceptionReason?.formatString ?? crash.terminationReason?.description
        ?? "signal \(crash.signal.map(String.init) ?? "?"), exception type \(crash.exceptionType.map(String.init) ?? "?")"
      tree = crash.callStackTree
    case .hang(let hang):
      level = "error"
      type = "Hang"
      value = "Main thread blocked for \(String(format: "%.1f", hang.hangDuration.converted(to: .seconds).value)) s"
      tree = hang.callStackTree
    default:
      return nil  // ponytail: CPU, disk-write, memory and launch reports stay on the device; add a case if they matter.
    }
    let env = report.environment
    #if DEBUG
    let environment = "development"
    #else
    let environment = env.isTestFlightApp ? "testflight" : "production"
    #endif
    return [
      "event_id": UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(),
      "timestamp": report.timeRange.end.timeIntervalSince1970,
      "platform": "native",
      "level": level,
      "release": "\(env.bundleIdentifier)@\(env.applicationVersion)+\(env.applicationBuildVersion)",
      "environment": environment,
      "contexts": [
        "os": ["name": env.osVersion.platform, "version": env.osVersion.number, "build": env.osVersion.buildNumber],
        "device": ["model": env.deviceType, "arch": env.platformArchitecture],
      ],
      "exception": ["values": [[
        "type": type, "value": value,
        "mechanism": ["type": "MetricKit", "handled": false],
        "stacktrace": ["frames": frames(tree)],
      ]]],
    ]
  }

  /// The crashed thread (the first one when none is marked) from its top frame down, reversed: Sentry wants the
  /// caller first. Unsymbolicated: binary + offset, which `atos` with the build's dSYM turns into a line.
  @available(iOS 27, macOS 27, *)
  static func frames(_ tree: CallStackTree) -> [[String: Any]] {
    let app = Bundle.main.object(forInfoDictionaryKey: "CFBundleExecutable") as? String
    let thread = tree.callStackThreads.first { $0.threadAttributed == true } ?? tree.callStackThreads.first
    var frames: [[String: Any]] = []
    var frame = thread?.rootFrames.first
    while let f = frame {
      let binary = f.binaryName(from: tree) ?? "?"
      frames.append([
        "package": binary,
        "function": "\(binary) + \(f.offsetIntoBinaryTextSegment ?? 0)",
        "instruction_addr": "0x" + String(f.address ?? 0, radix: 16),
        "in_app": binary == app,
      ])
      frame = f.subFrames.first
    }
    return frames.reversed()
  }
  #endif
}
