// The person's work documents (their contract, what they're paid and its benefits, their collective agreement) as
// text, for the assistant to look things up in (server/utils/workdocs.ts buscar_documentos; the native app ports
// searchDocs: apple/docs/PARITY.md). Pure, so the server and the app find the same passages.

export type DocKind = 'contrato' | 'retribucion' | 'convenio' | 'otro'
export const DOC_KINDS: Record<DocKind, { label: string, icon: string }> = {
  contrato: { label: 'Contrato de trabajo', icon: 'i-lucide-file-signature' },
  retribucion: { label: 'Retribución y beneficios', icon: 'i-lucide-hand-coins' },
  convenio: { label: 'Convenio colectivo', icon: 'i-lucide-scale' },
  otro: { label: 'Otro documento', icon: 'i-lucide-file-text' }
}
export type WorkDoc = { id: string, kind: DocKind, name: string, text: string, createdAt?: string }
/** About 300 pages. ponytail: the text is kept whole; a longer convenio is cut here. */
export const MAX_DOC_CHARS = 600_000

/** A document as sent → what's stored, checked. Throws a 400 with what's wrong. */
export function cleanDoc(x: any): Pick<WorkDoc, 'kind' | 'name' | 'text'> {
  const bad = (m: string) => { throw Object.assign(new Error(m), { statusCode: 400, statusMessage: m }) }
  const kind = x?.kind in DOC_KINDS ? x.kind as DocKind : bad('Tipo de documento no válido')
  const name = String(x?.name ?? '').trim().slice(0, 120) || DOC_KINDS[kind].label
  const text = String(x?.text ?? '').replace(/\r\n?/g, '\n').replace(/[ \t]+\n/g, '\n').replace(/\n{3,}/g, '\n\n').trim().slice(0, MAX_DOC_CHARS)
  if (text.length < 20) bad('El documento no tiene texto: si es un escaneo, pásalo por un OCR o súbelo como texto')
  return { kind, name, text }
}

/** Lowercase, without accents. */
const plain = (s: string) => s.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase()
const STOP = new Set(['que', 'los', 'las', 'del', 'por', 'para', 'con', 'una', 'uno', 'unos', 'unas', 'como', 'mas', 'pero', 'sus', 'les', 'este', 'esta', 'estos', 'estas', 'ese', 'esa', 'son', 'hay', 'sin', 'sobre', 'entre', 'cuando', 'cual', 'cuanto', 'cuantos', 'cuanta', 'cuantas', 'donde', 'tiene', 'tengo', 'mis', 'mio', 'esto', 'eso', 'the', 'and', 'for', 'what', 'how', 'many', 'much', 'does', 'have', 'with'])
/** A word as searched: its first letters, so «vacaciones» finds «vacacional» (ponytail: a stem of a few letters, no real stemmer). */
const stem = (w: string) => w.length >= 6 ? w.slice(0, w.length - 2) : w
const words = (s: string) => plain(s).split(/[^a-z0-9]+/).filter(w => w.length >= 3 && !STOP.has(w))

/** A text in passages of about `size` characters, cut between paragraphs (or lines, for a long paragraph). */
export function passages(text: string, size = 1200): string[] {
  const out: string[] = []
  let cur = ''
  for (const para of text.split(/\n\s*\n/).flatMap(p => p.length > size ? p.split('\n') : [p])) {
    const p = para.trim()
    if (!p) continue
    if (cur && cur.length + p.length + 2 > size) { out.push(cur); cur = '' }
    cur = cur ? `${cur}\n\n${p}` : p.slice(0, size * 2)
  }
  if (cur) out.push(cur)
  return out
}

/**
 * The passages of the documents that best match a query: each query word (its stem) found in a passage counts by how
 * rare it is across all of them (idf) and how often it's there (up to 3 times), best first. Only passages with
 * something in common; up to `limit`.
 */
export function searchDocs(docs: Pick<WorkDoc, 'kind' | 'name' | 'text'>[], query: string, limit = 5) {
  const terms = [...new Set(words(query).map(stem))]
  const all = docs.flatMap(d => passages(d.text).map(text => ({ doc: d.name, kind: d.kind, text, ws: words(text).map(stem) })))
  if (!terms.length || !all.length) return []
  const df = new Map(terms.map(t => [t, all.filter(p => p.ws.some(w => w.startsWith(t))).length]))
  const scored = all.map((p, i) => {
    let score = 0
    for (const t of terms) {
      const n = p.ws.filter(w => w.startsWith(t)).length
      if (n) score += Math.min(n, 3) * Math.log(1 + all.length / df.get(t)!)
    }
    return { i, score, doc: p.doc, kind: p.kind, text: p.text }
  })
  return scored.filter(s => s.score > 0).sort((a, b) => b.score - a.score || a.i - b.i).slice(0, limit).map(({ doc, kind, text }) => ({ doc, kind, text }))
}

/** What the assistant reads about the documents (askPrompt.ts), nothing when there are none. */
export const docsPrompt = (docs: Pick<WorkDoc, 'kind' | 'name'>[]) => docs.length
  ? `DOCUMENTOS DEL TRABAJO (los subió la persona): ${docs.map(d => `${d.name} (${DOC_KINDS[d.kind].label})`).join('; ')}.
Antes de responder sobre su contrato, su convenio, su retribución o beneficios, sus derechos laborales (vacaciones, permisos, jornada, horas extra, pagas, despido) o qué es un concepto de su nómina, búscalo en ellos con buscar_documentos, y di de qué documento sale lo que cuentas. Si no está en ellos, dilo.`
  : ''
