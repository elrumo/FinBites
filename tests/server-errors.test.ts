import { expect, test } from 'bun:test'
import { readdirSync, readFileSync } from 'node:fs'
import { join } from 'node:path'
import { SERVER_ENGLISH, SERVER_PATTERNS, patternRegex, serverText } from '../app/utils/serverErrors'

// Every error message the server writes reaches the person in their language: the web looks it up in
// app/locales/<lang>.json and the Apple app in its String Catalog (docs/I18N.md). A message is its Spanish text; one
// built with values in it needs a pattern (app/utils/serverErrors.ts and the same one, with %@, in APIClient.swift).
const LANGS = ['ca', 'en', 'eu', 'gl', 'oc'] as const
const WEB = Object.fromEntries(LANGS.map(l => [l, JSON.parse(readFileSync(`app/locales/${l}.json`, 'utf8'))])) as Record<string, Record<string, unknown>>
const CATALOG = JSON.parse(readFileSync('apple/App/Resources/Localizable.xcstrings', 'utf8')).strings as Record<string, { localizations?: Record<string, { stringUnit?: { state?: string, value?: string } }> }>
const SWIFT = readFileSync('apple/Packages/FinanceServer/Sources/FinanceServer/ServerMessages.swift', 'utf8')

// Messages with no words of their own: a name and what another service said.
const NEUTRAL = new Set(['S3: {}', 'Enable Banking: {}'])

// Where a message is written: `statusMessage: …`, a PDF's `scanned` text, and the argument (index) of the helpers
// that throw with one.
const FIELDS = /\b(statusMessage|scanned|PLAN_LIMIT)\s*[:=]\s*/g
const CALLS: Record<string, number> = { httpError: 1, bad: 0, say: 0, TrError: 1, ownedObject: 3, lockedOr409: 3 }
const CALL = new RegExp(`\\b(${Object.keys(CALLS).join('|')})\\s*(?:<[^>()]*>)?\\(`, 'g')

function sources(dir: string): string[] {
  return readdirSync(dir, { withFileTypes: true }).flatMap(e =>
    e.isDirectory() ? sources(join(dir, e.name)) : e.name.endsWith('.ts') ? [join(dir, e.name)] : [])
}

/** Index just past the string or template literal that starts at `i`. */
function skipLiteral(s: string, i: number): number {
  const q = s[i]
  for (let j = i + 1; j < s.length; j++) {
    if (s[j] === '\\') j++
    else if (s[j] === q) return j + 1
    else if (q === '`' && s[j] === '$' && s[j + 1] === '{') j = skipExpression(s, j + 2, '}') // past the closing brace
  }
  return s.length
}

/** Index of the first `stops` character at depth 0 from `i` (strings and brackets skipped). */
function skipExpression(s: string, i: number, stops: string): number {
  let depth = 0
  for (let j = i; j < s.length; j++) {
    const c = s[j]!
    if (c === '\'' || c === '"' || c === '`') { j = skipLiteral(s, j) - 1; continue }
    if (depth === 0 && stops.includes(c)) return j
    if ('([{'.includes(c)) depth++
    else if (')]}'.includes(c)) depth--
  }
  return s.length
}

/** The string literals in an expression, templates with `{}` for each value, and those inside the values too. */
function literals(expr: string): string[] {
  const out: string[] = []
  for (let i = 0; i < expr.length; i++) {
    const q = expr[i]
    if (q !== '\'' && q !== '"' && q !== '`') continue
    const end = skipLiteral(expr, i)
    let text = ''
    for (let j = i + 1; j < end - 1; j++) {
      if (expr[j] === '\\') { text += expr[++j]; continue }
      if (q === '`' && expr[j] === '$' && expr[j + 1] === '{') {
        const close = skipExpression(expr, j + 2, '}')
        out.push(...literals(expr.slice(j + 2, close)))
        text += '{}'
        j = close
        continue
      }
      text += expr[j]
    }
    out.push(text)
    i = end - 1
  }
  return out
}

/** Every message the server can answer an error with, and where. */
function messages(): Map<string, string> {
  const found = new Map<string, string>()
  const add = (expr: string, where: string) => {
    for (const m of literals(expr)) if (/\p{L}/u.test(m.replaceAll('{}', '')) && !NEUTRAL.has(m)) found.set(m, where)
  }
  for (const file of sources('server')) {
    const src = readFileSync(file, 'utf8')
    for (const m of src.matchAll(FIELDS)) {
      const at = m.index! + m[0].length
      add(src.slice(at, skipExpression(src, at, ',})\n;')), file)
    }
    for (const m of src.matchAll(CALL)) {
      const open = m.index! + m[0].length
      const args: string[] = []
      for (let i = open; ;) {
        const end = skipExpression(src, i, ',)')
        args.push(src.slice(i, end))
        if (src[end] !== ',') break
        i = end + 1
      }
      const arg = args[CALLS[m[1]!]!]
      if (arg) add(arg, file)
    }
    // Parse's errors, by code: [status, message].
    for (const m of src.matchAll(/\[\s*[\d\s?:<>=.\w]*\d{3}\s*,\s*('[^']+')\s*\]/g)) add(m[1]!, file)
  }
  return found
}

const nativeKey = (pattern: string) => pattern.replace(/\{\w+\}/g, '%@')
const translated = (key: string) => ({
  web: LANGS.filter(l => typeof WEB[l]![key] !== 'string' || !(WEB[l]![key] as string).trim()),
  native: LANGS.filter(l => CATALOG[key]?.localizations?.[l]?.stringUnit?.state !== 'translated')
})

test('the server writes its error messages', () => {
  const found = messages()
  // The extraction itself: a few that must be there, of each kind.
  for (const m of ['Nómina no encontrada', 'Sign in required', 'Invalid email or password', '{} no es un PDF', 'Un archivo',
    'no se puede abrir: no es un PDF o está dañado', 'Cuenta no encontrada', 'Ya se está actualizando: espera un momento',
    'El conector de Trade Republic no responde', 'El banco no dio acceso']) expect([...found.keys()]).toContain(m)
  expect(found.size).toBeGreaterThan(130)
})

test('every server error message is translated, on the web and in the Apple app', () => {
  const missing: string[] = []
  for (const [m, file] of messages()) {
    if (m.includes('{}')) {
      const p = SERVER_PATTERNS.find(p => patternRegex(p).test(m))
      if (!p) { missing.push(`${file}: no pattern in app/utils/serverErrors.ts for ${JSON.stringify(m)}`); continue }
      continue // the patterns are checked below
    }
    const key = SERVER_ENGLISH[m] ?? m
    const { web, native } = translated(key)
    if (web.length) missing.push(`${file}: app/locales ${web.join(',')} lack ${JSON.stringify(key)}`)
    if (native.length) missing.push(`${file}: Localizable.xcstrings ${native.join(',')} lacks ${JSON.stringify(key)}`)
  }
  // The English ones, also those written where the extraction doesn't look ('Something went wrong' in sse.ts).
  for (const [m, key] of Object.entries(SERVER_ENGLISH)) {
    if (!SWIFT.includes(`"${m}": "${key}"`)) missing.push(`english: ServerMessages.swift doesn't map ${JSON.stringify(m)} to ${JSON.stringify(key)}`)
    const { web, native } = translated(key)
    if (web.length) missing.push(`english: app/locales ${web.join(',')} lack ${JSON.stringify(key)}`)
    if (native.length) missing.push(`english: Localizable.xcstrings ${native.join(',')} lacks ${JSON.stringify(key)}`)
  }
  for (const p of SERVER_PATTERNS) {
    const { web } = translated(p)
    const { native } = translated(nativeKey(p))
    if (web.length) missing.push(`pattern: app/locales ${web.join(',')} lack ${JSON.stringify(p)}`)
    if (native.length) missing.push(`pattern: Localizable.xcstrings ${native.join(',')} lacks ${JSON.stringify(nativeKey(p))}`)
    if (!SWIFT.includes(`"${nativeKey(p)}"`)) missing.push(`pattern: ServerMessages.swift lacks ${JSON.stringify(nativeKey(p))}`)
  }
  expect(missing).toEqual([])
})

test('the web shows a server message in the person\'s language', () => {
  const t = (lang: string) => (key: string, params?: Record<string, string | number>) => {
    const m = (WEB[lang]?.[key] as string | undefined) ?? key // es.json: no sentences of its own
    return params ? m.replace(/\{(\w+)\}/g, (s, k: string) => k in params ? String(params[k]) : s) : m
  }
  const en = t('en'), ca = t('ca')
  expect(serverText('Nómina no encontrada', en)).toBe('Payslip not found')
  expect(serverText('Sign in required', en)).toBe('Sign in again')
  expect(serverText('Sign in required', t('es'))).toBe('Inicia sesión de nuevo')
  expect(serverText('Marzo 2026, Abril 2026 ya tienen PDF', en)).toBe('March 2026, April 2026 already have a PDF')
  expect(serverText('Marzo 2026 ya tiene PDF', ca)).toBe('Març de 2026 ja té PDF')
  expect(serverText('Este PDF es de otro periodo, no de Mayo 2025', en)).toBe('This PDF is for another period, not May 2025')
  expect(serverText('Un archivo no es un PDF', en)).toBe('A file isn’t a PDF')
  expect(serverText('El PDF tiene más de 40 páginas: descárgalo por meses', en)).toBe('The PDF has more than 40 pages: download it by month')
  expect(serverText('extracto.pdf: no se puede abrir: no es un PDF o está dañado', en)).toBe('extracto.pdf: can’t open it: it isn’t a PDF or it’s damaged')
  expect(serverText('Tu IA respondió 400: model not found', en)).toBe('Your AI answered 400: model not found')
  expect(serverText('S3: Access Denied', en)).toBe('S3: Access Denied')
  expect(serverText('Algo que el servidor aún no dice', en)).toBe('Algo que el servidor aún no dice')
})
