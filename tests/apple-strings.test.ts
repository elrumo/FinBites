import { expect, test } from 'bun:test'
import { readFileSync } from 'node:fs'

// Every translation in the native app's String Catalogs must take the same arguments, of the same kind, as its key.
// A mismatch isn't a typo on screen: Foundation reads the wrong argument, and an integer read as `%@` crashes the app
// (Análisis did: "%#@arg1@ · %@ %%" read the movement count as the percentage's string).
const CATALOGS = ['apple/App/Resources/Localizable.xcstrings', 'apple/Widgets/Localizable.xcstrings', 'apple/Share/Localizable.xcstrings']

type Kind = 'int' | 'float' | 'object' | 'cstring'
const SPEC = /%(?:(\d+)\$)?[-+ 0#]*\d*(?:\.\d+)?(lld|llu|ld|lu|d|i|u|lf|f|e|g|@|s)/g
const kind = (conv: string): Kind =>
  conv === '@' ? 'object' : conv === 's' ? 'cstring' : /^(lf|f|e|g)$/.test(conv) ? 'float' : 'int'

interface Unit { stringUnit?: { value?: string } }
interface Substitution { argNum?: number, formatSpecifier?: string, variations?: Record<string, Record<string, Unit>> }
interface Localization extends Unit {
  variations?: Record<string, Record<string, Unit & { variations?: Localization['variations'] }>>
  substitutions?: Record<string, Substitution>
}

/** The arguments a format reads: number → kind. Plural tokens (`%#@name@`) take their substitution's argument and,
 *  like Foundation, don't move the count the plain specifiers after them use. */
function args(format: string, subs: Record<string, Substitution> = {}): { reads: Map<number, Kind>, problems: string[] } {
  const reads = new Map<number, Kind>()
  const problems: string[] = []
  const put = (n: number, k: Kind) => {
    if (reads.has(n) && reads.get(n) !== k) problems.push(`argument ${n} read as ${reads.get(n)} and ${k}`)
    reads.set(n, k)
  }
  for (const [, name] of format.matchAll(/%#@(\w+)@/g)) {
    const s = subs[name!]
    if (!s?.argNum || !s.formatSpecifier) { problems.push(`plural ${name} has no argNum or formatSpecifier`); continue }
    put(s.argNum, kind(s.formatSpecifier.replace(/^%/, '')))
  }
  let next = 1
  for (const m of format.replaceAll('%%', '').replace(/%#@\w+@/g, '').matchAll(SPEC)) put(m[1] ? Number(m[1]) : next++, kind(m[2]!))
  return { reads, problems }
}

test('String Catalog translations read the same arguments as their keys', () => {
  const bad: string[] = []
  for (const path of CATALOGS) {
    const catalog = JSON.parse(readFileSync(path, 'utf8')) as { strings: Record<string, { localizations?: Record<string, Localization> }> }
    for (const [key, entry] of Object.entries(catalog.strings)) {
      const want = args(key).reads
      // A key without arguments is shown as written, never formatted: a "15 %" in it is just text.
      if (!want.size) continue
      for (const [lang, loc] of Object.entries(entry.localizations ?? {})) {
        const values: string[] = []
        if (loc.stringUnit?.value) values.push(loc.stringUnit.value)
        for (const cases of Object.values(loc.variations ?? {})) {
          for (const c of Object.values(cases)) if (c.stringUnit?.value) values.push(c.stringUnit.value)
        }
        for (const value of values) {
          const { reads, problems } = args(value, loc.substitutions)
          for (const [n, k] of reads) if (want.get(n) !== k) problems.push(`reads argument ${n} as ${k}, the key has ${want.get(n) ?? 'none'}`)
          for (const p of problems) bad.push(`${path.split('/')[1]} ${lang} ${JSON.stringify(key)} → ${JSON.stringify(value)}: ${p}`)
        }
      }
    }
  }
  expect(bad).toEqual([])
})
