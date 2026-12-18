import { createError } from 'h3'
import { listedDocuments, slipKey, type DocumentItem, type SlipFile } from '../../shared/utils/documents'
import { importKey } from '../../shared/utils/money'

// Documentos (shared/utils/documents.ts): the user's uploaded files read from where each kind keeps them, each one's
// file, and removing one with what it brought (movements, payslips) or leaving that.

const notFound = () => createError({ statusCode: 404, statusMessage: 'Documento no encontrado' })
const slipFiles = (userId: string) => ownedAll('Payslip', userId, {}, 'year,month,fileName,sha256,pdfKey,file,createdAt') as Promise<SlipFile[]>

export async function listDocuments(userId: string): Promise<DocumentItem[]> {
  const [accounts, txns, slips, work] = await Promise.all([
    listAccounts(userId),
    ownedAll('Transaction', userId, { importId: { $exists: true } }, 'importId'),
    slipFiles(userId),
    listDocs(userId)
  ])
  const linked = new Map<string, number>()
  for (const t of txns) if (t.importId) linked.set(t.importId, (linked.get(t.importId) ?? 0) + 1)
  return listedDocuments(accounts, linked, slips, work)
}

/** An import of the user's, with the account it's on. */
async function findImport(userId: string, id: string) {
  for (const a of await listAccounts(userId)) {
    const i = a.imports?.find(x => importKey(x) === id)
    if (i) return { account: a, import: i }
  }
  throw notFound()
}

/** A document's `n`th file: its bytes, type and name. */
export async function documentFile(userId: string, kind: string, id: string, n = 0) {
  if (kind === 'statement' || kind === 'broker') {
    const { import: i } = await findImport(userId, id)
    const f = i.stored?.[n]
    if (!f) throw notFound()
    return { body: (await payslipPdf(f)).body, type: i.type || 'application/octet-stream', name: f.fileName }
  }
  if (kind === 'payslip') {
    const o = (await slipFiles(userId)).find(x => slipKey(x) === id && (x.pdfKey || x.file))
    if (!o) throw notFound()
    return { body: (await payslipPdf(o)).body, type: 'application/pdf', name: o.fileName || 'nomina.pdf' }
  }
  throw notFound()
}

/**
 * Remove a document and its files. `items`: what it brought goes too (its movements, or its payslips); else that stays
 * (a payslip keeps what was read from it, without the PDF). → how many movements or payslips went.
 */
export async function removeDocument(userId: string, kind: string, id: string, items: boolean) {
  if (kind === 'statement' || kind === 'broker') {
    const { account } = await findImport(userId, id)
    return undoImports(userId, account.id, [id], { keep: !items })
  }
  if (kind === 'payslip') {
    const list = (await slipFiles(userId)).filter(x => slipKey(x) === id && (x.pdfKey || x.file))
    if (!list.length) throw notFound()
    const drop = { __op: 'Delete' }
    await parseBatch(list.map(o => items
      ? { method: 'DELETE' as const, path: `/classes/Payslip/${o.objectId}` }
      : { method: 'PUT' as const, path: `/classes/Payslip/${o.objectId}`, body: { file: drop, pdfKey: drop, sha256: drop, fileName: drop } }))
    await dropStoredFile(list[0]!) // they all point at the same file
    return { removed: items ? list.length : 0 }
  }
  if (kind === 'workdoc') {
    await dropDoc(userId, id)
    return { removed: 0 }
  }
  throw notFound()
}
