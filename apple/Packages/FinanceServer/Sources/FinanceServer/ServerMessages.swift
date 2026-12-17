import FinanceCore
import Foundation

/// The server answers errors in Spanish, and that text is the key in the app's String Catalog, as everywhere else
/// (docs/I18N.md). The same as the web's app/utils/serverErrors.ts; tests/server-errors.test.ts fails on a message
/// neither app can translate. The keys are added to the catalog by hand: they are only known at run time.
public enum ServerMessages {
  /// The few messages the server writes in English, and the Spanish key each is shown with.
  static let english: [String: String] = [
    "Invalid email or password": "El email o la contraseña no son correctos",
    "Email is required": "Escribe tu email",
    "Password is required": "Escribe tu contraseña",
    "Email and password are required": "Escribe el email y la contraseña",
    "An account with this email already exists": "Ya hay una cuenta con ese email",
    "Your session has expired, sign in again": "Tu sesión ha caducado: vuelve a entrar",
    "Sign in required": "Inicia sesión de nuevo",
    "Sign-ups are closed": "Este servidor no admite cuentas nuevas",
    "Sign-ups are invite only": "Este servidor solo admite cuentas con invitación",
    "Enter a valid email address": "Escribe un email válido",
    "Password must be 8 to 200 characters": "La contraseña debe tener entre 8 y 200 caracteres",
    "New password must be 8 to 200 characters": "La contraseña nueva debe tener entre 8 y 200 caracteres",
    "Too many requests": "Demasiados intentos: espera un poco",
    "Request to the account service failed": "No se pudo consultar la base de datos de cuentas",
    "Service unavailable on every server": "El servicio no responde en ningún servidor",
    "Parse is not configured (PARSE_URL, PARSE_ID)": "La base de datos no está configurada (PARSE_URL, PARSE_ID)",
    "File upload failed": "No se pudo guardar el archivo",
    "PARSE_MASTER_KEY is not set": "Falta PARSE_MASTER_KEY en la configuración del servidor",
    "S3 needs the Bun runtime": "S3 necesita que el servidor funcione con Bun",
    "LiteLLM is not configured (LITELLM_API_BASE_URL)": "LiteLLM no está configurado en el servidor (LITELLM_API_BASE_URL)",
    "The AI service rejected the request": "La IA rechazó la petición",
    "The AI service failed": "La IA ha fallado",
    "Something went wrong": "Algo ha fallado",
  ]

  /// Messages built with values in them: each `%@` is a value, in the order the Spanish has them. The first that
  /// matches wins, so a narrower one goes before a wider one.
  static let patterns = [
    "%@ no es un PDF",
    "%@ supera 10 MB",
    "%@ ya tienen PDF",
    "%@ ya tiene PDF",
    "Este PDF es de otro periodo, no de %@",
    "Este PDF es de %@, no de %@",
    "En su PDF no está la nómina de %@ (trae %@)",
    "El modelo no devolvió una nómina válida (%@)",
    "El PDF no tiene texto legible (¿está escaneado?) y el modelo no aceptó el PDF (%@)",
    "el PDF tiene más de %@ páginas: descárgalo por meses",
    "No hay nóminas de %@",
    "La IA no devolvió una tarjeta válida (%@): prueba otra vez o con otro modelo",
    "No se pudo conectar con %@",
    "Tu IA respondió %@",
    "Respuesta incompleta (%@)",
    "No hay versión para %@: usa el comando",
    "Yahoo Finance respondió %@",
    "Yahoo Finance no tiene precio para %@",
    "Fecha no válida: %@ (YYYY-MM-DD)",
    "No se pudieron guardar todos los cambios (%@)",
    "El conector de Trade Republic respondió %@",
  ]

  /// A server's error message in the app's language: as a key, as one of `patterns`, as a key that starts in lower case
  /// (how the server's PDF reading writes them after a file's name), or after a name ("extracto.pdf: …"); anything
  /// else as it came.
  public static func localized(_ message: String) -> String {
    let m = english[message] ?? message
    let exact = lookup(m)
    if exact != m { return exact }
    let whole = NSRange(m.startIndex..., in: m)
    for p in patterns {
      let parts = p.components(separatedBy: "%@").map(NSRegularExpression.escapedPattern(for:))
      let regex = try! NSRegularExpression(pattern: "^" + parts.joined(separator: "(.*)") + "$", options: .dotMatchesLineSeparators)
      guard let caught = regex.firstMatch(in: m, range: whole) else { continue }
      let values: [CVarArg] = (1..<caught.numberOfRanges).map { value(String(m[Range(caught.range(at: $0), in: m)!])) }
      return String(format: lookup(p), arguments: values)
    }
    let lower = m.prefix(1).lowercased() + m.dropFirst()
    if lower != m {
      let s = localized(lower)
      if s != lower { return s.prefix(1).uppercased() + s.dropFirst() }
    }
    if let colon = m.range(of: ": "), colon.lowerBound > m.startIndex {
      let rest = String(m[colon.upperBound...])
      let s = localized(rest)
      if s != rest { return String(m[..<colon.lowerBound]) + ": " + s }
    }
    return m
  }

  /// The app's text for a key, or the key: the catalog holds them, so Bundle's lookup and not `String(localized:)`,
  /// which would format a pattern with no values.
  private static func lookup(_ key: String) -> String { Bundle.main.localizedString(forKey: key, value: key, table: nil) }

  /// A value in a message: a message itself, or months and years ("Marzo 2026, Abril 2026").
  private static func value(_ v: String) -> String {
    let s = localized(v)
    let monthYear = try! NSRegularExpression(pattern: "\\b(\(MONTHS.joined(separator: "|"))) (\\d{4})\\b")
    var out = ""
    var last = s.startIndex
    for match in monthYear.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
      let range = Range(match.range, in: s)!
      out += s[last..<range.lowerBound]
      let month = lookup(String(s[Range(match.range(at: 1), in: s)!])), year = String(s[Range(match.range(at: 2), in: s)!])
      out += String(format: lookup("%@ %@"), month, year)
      last = range.upperBound
    }
    return out + s[last...]
  }
}
