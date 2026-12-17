// The server answers errors in Spanish, and that text is the key, as everywhere else (docs/I18N.md). This is what the
// web needs on top of `t` to show one in the person's language; the Apple app has the same in ServerMessages.swift.
// tests/server-errors.test.ts fails on a message neither app can translate.

/** The few messages the server writes in English, and the Spanish key each is shown with. */
export const SERVER_ENGLISH: Record<string, string> = {
  'Invalid email or password': 'El email o la contraseña no son correctos',
  'Email is required': 'Escribe tu email',
  'Password is required': 'Escribe tu contraseña',
  'Email and password are required': 'Escribe el email y la contraseña',
  'An account with this email already exists': 'Ya hay una cuenta con ese email',
  'Your session has expired, sign in again': 'Tu sesión ha caducado: vuelve a entrar',
  'Sign in required': 'Inicia sesión de nuevo',
  'Sign-ups are closed': 'Este servidor no admite cuentas nuevas',
  'Sign-ups are invite only': 'Este servidor solo admite cuentas con invitación',
  'Enter a valid email address': 'Escribe un email válido',
  'Password must be 8 to 200 characters': 'La contraseña debe tener entre 8 y 200 caracteres',
  'New password must be 8 to 200 characters': 'La contraseña nueva debe tener entre 8 y 200 caracteres',
  'Too many requests': 'Demasiados intentos: espera un poco',
  'Request to the account service failed': 'No se pudo consultar la base de datos de cuentas',
  'Service unavailable on every server': 'El servicio no responde en ningún servidor',
  'Parse is not configured (PARSE_URL, PARSE_ID)': 'La base de datos no está configurada (PARSE_URL, PARSE_ID)',
  'File upload failed': 'No se pudo guardar el archivo',
  'PARSE_MASTER_KEY is not set': 'Falta PARSE_MASTER_KEY en la configuración del servidor',
  'S3 needs the Bun runtime': 'S3 necesita que el servidor funcione con Bun',
  'LiteLLM is not configured (LITELLM_API_BASE_URL)': 'LiteLLM no está configurado en el servidor (LITELLM_API_BASE_URL)',
  'The AI service rejected the request': 'La IA rechazó la petición',
  'The AI service failed': 'La IA ha fallado',
  'Something went wrong': 'Algo ha fallado'
}

/**
 * Messages built with values in them: each `{name}` is a value, put back in the translation (a month and year in the
 * person's words). The first that matches wins, so a narrower one goes before a wider one.
 */
export const SERVER_PATTERNS = [
  '{file} no es un PDF',
  '{file} supera 10 MB',
  '{periods} ya tienen PDF',
  '{periods} ya tiene PDF',
  'Este PDF es de otro periodo, no de {period}',
  'Este PDF es de {found}, no de {period}',
  'En su PDF no está la nómina de {period} (trae {found})',
  'El modelo no devolvió una nómina válida ({why})',
  'El PDF no tiene texto legible (¿está escaneado?) y el modelo no aceptó el PDF ({why})',
  'el PDF tiene más de {n} páginas: descárgalo por meses',
  'No hay nóminas de {year}',
  'La IA no devolvió una tarjeta válida ({why}): prueba otra vez o con otro modelo',
  'No se pudo conectar con {url}',
  'Tu IA respondió {status}',
  'Respuesta incompleta ({why})',
  'No hay versión para {arch}: usa el comando',
  'Yahoo Finance respondió {status}',
  'Yahoo Finance no tiene precio para {symbol}',
  'Fecha no válida: {day} (YYYY-MM-DD)',
  'No se pudieron guardar todos los cambios ({n})',
  'El conector de Trade Republic respondió {status}'
]

const escape = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
/** A pattern's text, its values caught. */
export const patternRegex = (p: string) => new RegExp(`^${p.split(/\{\w+\}/).map(escape).join('(.*)')}$`, 's')
const names = (p: string) => [...p.matchAll(/\{(\w+)\}/g)].map(m => m[1]!)

const MONTH_YEAR = /\b(Enero|Febrero|Marzo|Abril|Mayo|Junio|Julio|Agosto|Septiembre|Octubre|Noviembre|Diciembre) (\d{4})\b/g

type T = (key: string, params?: Record<string, string | number>) => string

/**
 * A server's error message in the person's language: as a key, as one of SERVER_PATTERNS, as a key that starts in
 * lower case (how the server's PDF reading writes them after a file's name), or after a name ("extracto.pdf: …");
 * anything else as it came.
 */
export function serverText(message: string, t: T): string {
  const m = SERVER_ENGLISH[message] ?? message
  const exact = t(m)
  if (exact !== m) return exact
  for (const p of SERVER_PATTERNS) {
    const caught = patternRegex(p).exec(m)
    if (caught) return t(p, Object.fromEntries(names(p).map((name, i) => [name, value(caught[i + 1]!, t)])))
  }
  const lower = m.charAt(0).toLowerCase() + m.slice(1)
  if (lower !== m) {
    const s = serverText(lower, t)
    if (s !== lower) return s.charAt(0).toUpperCase() + s.slice(1)
  }
  const colon = m.indexOf(': ')
  if (colon > 0) {
    const rest = m.slice(colon + 2)
    const s = serverText(rest, t)
    if (s !== rest) return `${m.slice(0, colon)}: ${s}`
  }
  return m
}

/** A value in a message: a message itself, or months and years ("Marzo 2026, Abril 2026"). */
const value = (v: string, t: T) =>
  serverText(v, t).replace(MONTH_YEAR, (_, month: string, year: string) => t('{month} {year}', { month: t(month), year }))
