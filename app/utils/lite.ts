// Lite mode (LITE=1 build, see nuxt.config.ts): the payslips live in this browser and nowhere else.
// Their data in localStorage; their PDFs in IndexedDB, since localStorage holds ~5 MB and a few years
// of PDFs don't fit. The server reads a PDF with the user's own AI (/api/lite/extract) and keeps nothing.

export type AiSettings = { provider: 'openai' | 'anthropic' | 'litellm' | 'chatgpt' | 'bob', url: string, key: string, models: string[] }
type Stored = Payslip & { sha256?: string }

const PAYSLIPS = 'fb:payslips'
// Demo mode: example payslips under their own key, which every read and write uses while it exists.
// The user's own stay as they are; uploads made during the demo go with it when it ends.
const DEMO = 'fb:demo'
const AI = 'fb:ai'
const json = <T>(key: string, fallback: T): T => {
  try { return JSON.parse(localStorage.getItem(key) || 'null') ?? fallback } catch { return fallback }
}
const inDemo = () => localStorage.getItem(DEMO) !== null
const readLocal = () => json<Stored[]>(inDemo() ? DEMO : PAYSLIPS, [])
const writeLocal = (ps: Stored[]) => localStorage.setItem(inDemo() ? DEMO : PAYSLIPS, JSON.stringify(ps))

export const readAi = (): AiSettings => ({ provider: 'openai', url: '', key: '', models: [], ...json<Partial<AiSettings>>(AI, {}) })
export const writeAi = (s: AiSettings) => localStorage.setItem(AI, JSON.stringify(s))
/** The user's AI, sent with each lite request; the server uses it for that request only (ChatGPT: its sign-in, kept there). */
export const aiHeaders = (s = readAi()) => ({ 'x-ai-provider': s.provider, 'x-ai-url': s.url, 'x-ai-key': s.key })

let db: Promise<IDBDatabase> | undefined
function idb<T = unknown>(store: 'pdfs' | 'chatFiles', mode: IDBTransactionMode, op: (s: IDBObjectStore) => IDBRequest): Promise<T> {
  db ??= new Promise((resolve, reject) => {
    const open = indexedDB.open('financeBites', 2) // 2: chatFiles
    open.onupgradeneeded = () => {
      for (const s of ['pdfs', 'chatFiles']) if (!open.result.objectStoreNames.contains(s)) open.result.createObjectStore(s)
    }
    open.onsuccess = () => {
      open.result.onversionchange = () => { open.result.close(); db = undefined } // a newer version in another tab: let it upgrade, reopen later
      resolve(open.result)
    }
    open.onerror = () => reject(open.error)
  })
  return db.then(d => new Promise<T>((resolve, reject) => {
    const req = op(d.transaction(store, mode).objectStore(store))
    req.onsuccess = () => resolve(req.result)
    req.onerror = () => reject(req.error)
  }))
}
const pdfs = <T = unknown>(mode: IDBTransactionMode, op: (s: IDBObjectStore) => IDBRequest) => idb<T>('pdfs', mode, op)
/** The contents of the assistant's attachments (useChats), by key: { url } or { text }. */
export const chatFiles = <T = unknown>(mode: IDBTransactionMode, op: (s: IDBObjectStore) => IDBRequest) => idb<T>('chatFiles', mode, op)

/** The payslips, as shared state that `refresh` reloads after a change. */
export function useLocalPayslips() {
  const data = useState<Payslip[]>('payslips', readLocal)
  const demo = useState('demo', inDemo)
  return { data, demo, status: ref('success' as const), refresh: async () => { data.value = readLocal(); demo.value = inDemo() } }
}

/** Remove every payslip and PDF (the AI settings stay). In the demo, the demo's only, which ends it. */
export const clearLocal = () => locked(async () => {
  if (!inDemo()) {
    await pdfs('readwrite', s => s.clear())
    return localStorage.removeItem(PAYSLIPS)
  }
  for (const p of readLocal()) if (p.hasPdf) await pdfs('readwrite', s => s.delete(p.id))
  localStorage.removeItem('fb:demo:renta') // what the renta wizard was told during the demo (useRenta)
  localStorage.removeItem('fb:demo:memories') // and the assistant (useMemories)
  localStorage.removeItem(DEMO)
})

/** Demo mode: `on`, and switching it. */
export function useDemo() {
  const { demo: on, refresh } = useLocalPayslips()
  return {
    on,
    start: () => locked(async () => localStorage.setItem(DEMO, JSON.stringify(demoPayslips()))).then(refresh),
    stop: () => clearLocal().then(refresh)
  }
}

const fail = (statusCode: number, statusMessage: string) => createError({ statusCode, statusMessage })
const newId = () => Date.now().toString(36) + Math.random().toString(36).slice(2, 8)

// Store changes run one at a time (three uploads run in parallel), so none overwrites another's.
// ponytail: per tab; two tabs uploading at once can still lose one write.
let queue: Promise<unknown> = Promise.resolve()
function locked<T>(change: () => Promise<T>): Promise<T> {
  const run = queue.then(change)
  queue = run.catch(() => {})
  return run
}

function update(id: string, change: (p: Stored) => Stored) {
  const ps = readLocal()
  const i = ps.findIndex(p => p.id === id)
  if (i < 0) throw fail(404, 'Nómina no encontrada')
  ps[i] = change(ps[i]!)
  writeLocal(ps)
  return ps[i]!
}

/**
 * PDF → the payslips in it, read by the server with the user's AI. `except`: the payslip this PDF is for, when it has
 * one. `onStep` hears how far the reading has gone.
 */
async function extract(file: Blob, name: string, model?: string, except?: string, onStep?: (p: Partial<Progress>) => void, signal?: AbortSignal) {
  const ps = readLocal().filter(p => p.id !== except)
  const body = new FormData()
  body.append('file', file, name)
  if (model) body.append('model', model)
  body.append('known', ps.map(p => p.sha256).filter(Boolean).join(','))
  const example = ps.findLast(p => p.status === 'ok')
  if (example) body.append('example', JSON.stringify(example))
  return postWithProgress<{ data: ReturnType<typeof clean>[], sha256: string }>('/api/lite/extract', body, onStep, aiHeaders(), signal)
}

/** A payslip with a new PDF: its data becomes the PDF's reading, unless the stored data adds up and the reading doesn't. */
const withPdf = (p: Stored, data: ReturnType<typeof clean>, file: File, sha256: string): Stored => ({
  ...(p.status === 'ok' && check(data) ? p : { ...p, ...checked(data) }),
  hasPdf: true, fileName: file.name.slice(0, 200), sha256
})

/** The same operations as the server's /api/payslips routes (see serverApi), on this browser's storage. */
export const localApi = {
  /** Every payslip in the PDF goes on the one stored for it, or becomes a new one; one that already has a PDF is left alone. */
  /** `signal`: its «Cancelar», which stops it before anything is stored. */
  async upload(file: File, model?: string, onStep?: (p: Partial<Progress>) => void, signal?: AbortSignal): Promise<Payslip[]> {
    const { data, sha256 } = await extract(file, file.name, model, undefined, onStep, signal)
    signal?.throwIfAborted()
    onStep?.({ stage: 'save' })
    return locked(async () => {
      const ps = readLocal() // read after the extraction: parallel uploads saved meanwhile
      if (ps.some(p => p.sha256 === sha256)) throw fail(409, 'Este PDF ya está subido')
      const todo = data.map(d => ({ d, same: sameSlip(ps, d) })).filter(r => !r.same?.hasPdf)
      if (!todo.length) throw fail(409, `${periodsLabel(data)} ya ${data.length > 1 ? 'tienen' : 'tiene'} PDF`)
      const saved = todo.map(({ d, same }) => withPdf(same || { id: newId(), createdAt: new Date().toISOString(), ...checked(d) }, d, file, sha256))
      // ponytail: each payslip of a shared PDF keeps its own copy; key the store by sha256 if browser storage gets tight.
      for (const p of saved) await pdfs('readwrite', s => s.put(file, p.id))
      const known = new Set(ps.map(p => p.id))
      writeLocal([...ps.map(x => saved.find(p => p.id === x.id) ?? x), ...saved.filter(p => !known.has(p.id))])
      return saved
    })
  },

  /** The original "Mi nómina" JSON ({ years: { "2025": [ … ] } }) or this app's export (an array). Same period and amounts = skipped. */
  importRows: (body: unknown) => locked(async () => {
    const rows: unknown[] = Array.isArray(body) ? body : Object.values((body as any)?.years || {}).flat()
    if (!rows.length) throw fail(400, 'No hay nóminas en el JSON')
    const key = (p: { year: number, month: number, gross: number, net: number }) => `${p.year}-${p.month}-${p.gross}-${p.net}`
    const ps = readLocal()
    const seen = new Set(ps.map(key))
    for (const row of rows) {
      const data = clean(row)
      if (seen.has(key(data))) continue
      ps.push({ id: newId(), createdAt: new Date().toISOString(), ...checked(data) })
      seen.add(key(data))
    }
    const imported = ps.length - readLocal().length
    writeLocal(ps)
    return { imported, skipped: rows.length - imported }
  }),

  remove: (id: string) => locked(async () => {
    writeLocal(readLocal().filter(p => p.id !== id))
    await pdfs('readwrite', s => s.delete(id))
  }),

  /** Read the stored PDF again, with another model, say. */
  async reparse(id: string, model?: string) {
    const p = readLocal().find(x => x.id === id)
    const pdf = await pdfs<Blob | undefined>('readonly', s => s.get(id))
    if (!p || !pdf) throw fail(400, 'Esta nómina no tiene PDF')
    const { data } = await extract(pdf, p.fileName || 'nomina.pdf', model, id)
    // A PDF with several payslips: this one's. With one, whatever it reads (the period may be what was misread).
    const d = data.length === 1 ? data[0] : readingFor(data, p)
    if (!d) throw fail(422, `En su PDF no está la nómina de ${periodLabel(p)} (trae ${periodsLabel(data)})`)
    return locked(async () => update(id, x => ({ ...x, ...checked(d) })))
  },

  /** Replace (or add) a payslip's PDF; it must be for the same period. */
  async replacePdf(id: string, file: File, model?: string) {
    const p = readLocal().find(x => x.id === id)
    if (!p) throw fail(404, 'Nómina no encontrada')
    const { data, sha256 } = await extract(file, file.name, model, id)
    const d = readingFor(data, p)
    if (!d) throw fail(422, `Este PDF es de ${periodsLabel(data)}, no de ${periodLabel(p)}`)
    return locked(async () => {
      await pdfs('readwrite', s => s.put(file, id))
      return update(id, x => withPdf(x, d, file, sha256))
    })
  },

  /** A blob: URL for the stored PDF ('' when there is none). Revoke it when done. */
  async pdfUrl(id: string) {
    const pdf = await pdfs<Blob | undefined>('readonly', s => s.get(id))
    return pdf ? URL.createObjectURL(pdf) : ''
  }
}
