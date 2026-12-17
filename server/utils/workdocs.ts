import { createError, getHeader, readBody, readMultipartFormData, type H3Event } from 'h3'
import { getDocumentProxy } from 'unpdf'
import { cleanDoc, DOC_KINDS, searchDocs, type WorkDoc } from '../../shared/utils/workdocs'
import type { Tool } from './litellm'

// The user's work documents (shared/utils/workdocs.ts) in the Parse class `WorkDocument`, owned like a payslip
// (pointer + owner-only ACL, read with the master key, so every query filters by owner). Only their text is kept,
// with IBANs and ids taken out: the assistant searches it (buscar_documentos) to answer about the contract, the
// collective agreement or the pay.

const owner = (userId: string) => ({ __type: 'Pointer', className: '_User', objectId: userId })
const toDoc = (o: any): WorkDoc => ({ id: o.objectId, kind: o.kind in DOC_KINDS ? o.kind : 'otro', name: o.name || '', text: o.text || '', createdAt: o.createdAt })

/** The user's documents, oldest first: without their text (a list), or with it (the assistant). */
export async function listDocs(userId: string, withText = false) {
  const list = (await ownedAll('WorkDocument', userId, {}, withText ? undefined : 'kind,name,chars,createdAt', 'createdAt'))
  return list.map(o => withText ? toDoc(o) : { ...toDoc(o), text: '', chars: Number(o.chars) || 0 })
}

/** Store one: `{ kind, name, text }` (cleanDoc). ponytail: up to 20 a user. */
export async function saveDoc(userId: string, x: unknown) {
  const d = cleanDoc(x)
  const where = encodeURIComponent(JSON.stringify({ owner: owner(userId) }))
  const { count } = await parseRequest<{ count: number }>(`/classes/WorkDocument?where=${where}&count=1&limit=0`, { master: true })
  if (count >= 20) throw createError({ statusCode: 409, statusMessage: 'Ya tienes 20 documentos: borra alguno antes de subir otro' })
  const text = redactIds(d.text)
  const saved = await parseRequest<{ objectId: string, createdAt: string }>('/classes/WorkDocument', {
    method: 'POST', master: true, body: { ...d, text, chars: text.length, owner: owner(userId), ACL: { [userId]: { read: true, write: true } } }
  })
  return { id: saved.objectId, kind: d.kind, name: d.name, text: '', chars: text.length, createdAt: saved.createdAt }
}

export async function dropDoc(userId: string, id: string) {
  await ownedObject('WorkDocument', userId, id, 'Documento no encontrado')
  await parseRequest(`/classes/WorkDocument/${id}`, { method: 'DELETE', master: true })
  return { ok: true }
}

/** A PDF's text, page by page, with the columns' runs of spaces made one. */
// Not exported: Nitro would auto-import it over imports.ts's pdfText.
async function docPdfText(data: Uint8Array) {
  const pages = await layoutPages(await getDocumentProxy(new Uint8Array(data)))
  return pages.join('\n\n').replace(/ {2,}/g, ' ')
}

/** The assistant's tool to read the documents: the passages that best match what it's looking for. */
export function docsTool(docs: WorkDoc[]): Tool {
  return {
    name: 'buscar_documentos',
    description: 'Busca en los documentos del trabajo que subió la persona (su contrato, su convenio colectivo, su retribución y beneficios…) los fragmentos que hablan de algo, y devuelve los más relevantes con el documento del que salen.',
    parameters: {
      type: 'object',
      properties: { consulta: { type: 'string', description: 'Qué buscar, con las palabras que usaría el documento, p. ej. "vacaciones días laborables" o "plus transporte"' } },
      required: ['consulta']
    },
    async run({ consulta }) {
      const found = searchDocs(docs, String(consulta ?? ''))
      return found.length ? { resultados: found.map(f => ({ documento: f.doc, tipo: DOC_KINDS[f.kind].label, texto: f.text })) } : { resultados: [], nota: 'No hay nada sobre eso en sus documentos' }
    }
  }
}

/** A document as uploaded: multipart `file` (PDF ≤ 20 MB, or text) + `kind` + `name`, or JSON { kind, name, text }. */
export async function readDocUpload(event: H3Event) {
  if (!String(getHeader(event, 'content-type') || '').startsWith('multipart/')) return await readBody(event).catch(() => ({}))
  const form = await readMultipartFormData(event)
  const file = form?.find(f => f.name === 'file')
  const field = (n: string) => form?.find(f => f.name === n)?.data.toString() || ''
  if (!file?.data.length) throw createError({ statusCode: 400, statusMessage: 'Sube un PDF o un archivo de texto' })
  if (file.data.length > 20_000_000) throw createError({ statusCode: 413, statusMessage: 'El archivo supera 20 MB' })
  const pdf = file.type === 'application/pdf' || /\.pdf$/i.test(file.filename || '')
  const text = pdf ? await docPdfText(file.data) : file.data.toString('utf8')
  return { kind: field('kind'), name: field('name') || (file.filename || '').replace(/\.[a-z0-9]+$/i, ''), text }
}
