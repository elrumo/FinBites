import { importKey, type Account, type AccountImport, type Txn } from './money'
import type { DocKind } from './workdocs'

// Documentos: every file the user uploaded, from where each kind keeps it (server/utils/documents.ts reads them): a
// statement's or a broker's PDFs on the account they went into (Account.imports), a payslips' PDF on the payslips read
// from it (one PDF can hold several), and the work documents (only their text is kept). And where a movement came
// from: a bank's sync, or a document.

export type DocumentKind = 'statement' | 'broker' | 'payslip' | 'workdoc'

export type DocumentItem = {
  kind: DocumentKind
  /** A statement's or a broker's: its importKey; a payslips' PDF: its sha256; a work document: its id. */
  id: string
  name: string
  at: string
  /** The account a statement or a broker's PDFs went into. */
  account?: string
  /** What it brought that's still here: movements, or payslips. */
  count: number
  /** What it brought can be told apart (and seen, and removed with it). Not for older broker imports. */
  linked: boolean
  /** Its files' names, when they were kept: /api/documents/:kind/:id/file?n= opens each. */
  files: string[]
  /** A payslips' PDF: the payslips read from it, oldest first. */
  slips?: { id: string, year: number, month: number }[]
  /** A work document: which kind. */
  workKind?: DocKind
}

/** A payslip as Documentos reads it from Parse: only those with a PDF are documents. */
export type SlipFile = { objectId: string, year: number, month: number, fileName?: string, sha256?: string, pdfKey?: string | null, file?: { name: string } | null, createdAt: string }

/** One PDF's key among payslips: its hash, or where it is (older ones without a hash). */
export const slipKey = (o: SlipFile) => o.sha256 || o.pdfKey || o.file?.name || ''

/**
 * The documents, newest first, from the accounts' imports (`linked`: how many movements still carry each importId),
 * the payslips and the work documents.
 */
export function listedDocuments(accounts: Pick<Account, 'id' | 'imports'>[], linked: Map<string, number>, slips: SlipFile[], work: { id: string, kind: DocKind, name: string, createdAt?: string }[]): DocumentItem[] {
  const out: DocumentItem[] = []
  for (const a of accounts) {
    for (const i of a.imports ?? []) {
      out.push({
        // An import without an id is an older broker's (statements always had one).
        kind: i.broker || !i.id ? 'broker' : 'statement', id: importKey(i), name: i.fileName, at: i.at, account: a.id,
        count: i.id ? linked.get(i.id) ?? 0 : i.imported, linked: Boolean(i.id), files: i.stored?.map(f => f.fileName) ?? []
      })
    }
  }
  const byFile = new Map<string, SlipFile[]>()
  for (const o of slips) if (o.pdfKey || o.file) byFile.set(slipKey(o), [...byFile.get(slipKey(o)) ?? [], o])
  for (const [id, list] of byFile) {
    const first = list.reduce((a, b) => b.createdAt < a.createdAt ? b : a)
    const slips = list.map(o => ({ id: o.objectId, year: o.year, month: o.month })).sort((a, b) => a.year - b.year || a.month - b.month)
    out.push({ kind: 'payslip', id, name: first.fileName || '', at: first.createdAt, count: list.length, linked: true, files: [first.fileName || 'nomina.pdf'], slips })
  }
  for (const d of work) out.push({ kind: 'workdoc', id: d.id, name: d.name, at: d.createdAt || '', count: 0, linked: false, files: [], workKind: d.kind })
  return out.sort((a, b) => b.at.localeCompare(a.at))
}

/** How a movement got here: a bank's sync (its name), or a document (the import, when it's still there). */
export type TxnOrigin = { via: 'bank', institution?: string } | { via: 'import', broker: boolean, import?: AccountImport }

/** Undefined when it can't be told: an older movement of a bank that was disconnected. */
export function originOf(t: Pick<Txn, 'importId' | 'source'>, a?: Pick<Account, 'imports' | 'connection' | 'institution' | 'type'>): TxnOrigin | undefined {
  if (t.importId) {
    const i = a?.imports?.find(x => x.id === t.importId)
    return { via: 'import', broker: i ? Boolean(i.broker) : a?.type === 'brokerage', import: i }
  }
  if (t.source === 'bank' || a?.connection) return { via: 'bank', institution: a?.institution?.name }
  // A portfolio of the user's own only gets movements from a broker's PDFs (older imports had no importId).
  if (a?.type === 'brokerage') return { via: 'import', broker: true }
  return undefined
}
