import { createHash, randomUUID } from 'node:crypto'
import { readMultipartFormData, type H3Event } from 'h3'
import { extractText, getDocumentProxy } from 'unpdf'

// Payslips live in the Parse class `Payslip`, one object per document, owned by
// a user (pointer + owner-only ACL). The app talks to Parse with the master key,
// so every query here filters by owner: that filter is the access control.

const owner = (userId: string) => ({ __type: 'Pointer', className: '_User', objectId: userId })
export const toPayslip = (o: any): Payslip => ({
  id: o.objectId, year: o.year, month: o.month, kind: o.kind || '', items: o.items || [], employer: o.employer || [],
  ...Object.fromEntries(NUMBERS.map(k => [k, o[k] || 0])) as Record<typeof NUMBERS[number], number>,
  status: o.status, note: o.note || '', fileName: o.fileName || '', hasPdf: Boolean(o.file || o.pdfKey), createdAt: o.createdAt
})

export async function listPayslips(userId: string): Promise<Payslip[]> {
  const where = encodeURIComponent(JSON.stringify({ owner: owner(userId) }))
  // ponytail: one page of 1000 (~80 years of monthly slips); page with parseEach if anyone gets there.
  const { results } = await parseRequest<{ results: any[] }>(`/classes/Payslip?where=${where}&limit=1000&order=year,month,createdAt`, { master: true })
  return results.map(toPayslip)
}

export async function getOwned(userId: string, id: string) {
  const o = /^[\w-]{1,32}$/.test(id) ? await parseRequest(`/classes/Payslip/${id}`, { master: true }).catch(() => null) : null
  if (!o || o.owner?.objectId !== userId) throw createError({ statusCode: 404, statusMessage: 'Nómina no encontrada' })
  return o
}

/** Create (no id) or replace the data of a payslip. Status comes from the arithmetic check, never from the caller. */
export async function savePayslip(userId: string, data: ReturnType<typeof clean>, extra: Record<string, unknown> = {}, id?: string) {
  const body = { ...checked(data), ...extra }
  if (id) return parseRequest(`/classes/Payslip/${id}`, { method: 'PUT', body, master: true })
  return parseRequest<{ objectId: string }>('/classes/Payslip', {
    body: { ...body, owner: owner(userId), ACL: { [userId]: { read: true, write: true } } }, master: true
  })
}

export const deletePayslip = (id: string) => parseRequest(`/classes/Payslip/${id}`, { method: 'DELETE', master: true })

/** The PDF of a multipart upload (field `file`, optional `model`), validated, with its hash and the other fields. */
export async function readPdfUpload(event: H3Event) {
  const form = await readMultipartFormData(event)
  const file = form?.find(f => f.name === 'file')
  const model = form?.find(f => f.name === 'model')?.data.toString()
  if (!file?.data.length || !(file.type === 'application/pdf' || /\.pdf$/i.test(file.filename || ''))) throw createError({ statusCode: 400, statusMessage: 'Sube un PDF' })
  if (file.data.length > 10_000_000) throw createError({ statusCode: 413, statusMessage: 'El PDF supera 10 MB' })
  const field = (name: string) => form?.find(f => f.name === name)?.data.toString() || ''
  return { file, model, field, sha256: createHash('sha256').update(file.data).digest('hex') }
}

/** 409 when this user already stored the same PDF, on any payslip but `except`. */
export async function assertNewPdf(userId: string, sha256: string, except?: string) {
  const where = encodeURIComponent(JSON.stringify({ owner: owner(userId), sha256, ...(except && { objectId: { $ne: except } }) }))
  const { count } = await parseRequest<{ count: number }>(`/classes/Payslip?where=${where}&count=1&limit=0`, { master: true })
  if (count) throw createError({ statusCode: 409, statusMessage: 'Este PDF ya está subido' })
}

/**
 * Store the PDF → the fields that point a payslip at it: `pdfKey` in the S3 bucket chosen in /setup, else
 * `file` in Parse files (GridFS, or Parse's own S3 when PARSE_FILES=s3). Each payslip keeps where its PDF
 * went, so turning S3 on or off later leaves the PDFs stored before readable.
 */
export async function storePdf(file: { data: Buffer, filename?: string }, sha256: string) {
  const meta = { fileName: (file.filename || '').slice(0, 200), sha256 }
  const s3 = s3Client((await settings()).s3)
  if (s3) {
    const key = `pdfs/${randomUUID()}.pdf`
    await s3.write(key, file.data, { type: 'application/pdf' }).catch(() => { throw createError({ statusCode: 502, statusMessage: 'No se pudo guardar el PDF en S3' }) })
    return { pdfKey: key, file: null, ...meta }
  }
  const stored = await parseUploadFile(`${sha256.slice(0, 20)}.pdf`, file.data, 'application/pdf')
  return { file: { __type: 'File', name: stored.name }, pdfKey: null, ...meta }
}

/** Put a PDF on a stored payslip. Its data becomes the PDF's reading, unless the stored data adds up and the reading doesn't. */
export async function attachPdf(userId: string, p: Pick<Payslip, 'id' | 'status'>, data: ReturnType<typeof clean>, pdf: Record<string, unknown>) {
  // ponytail: a replaced PDF stays in GridFS, like a deleted payslip's; delete the old file if storage matters.
  if (p.status === 'ok' && check(data)) return parseRequest(`/classes/Payslip/${p.id}`, { method: 'PUT', body: pdf, master: true })
  return savePayslip(userId, data, pdf, p.id)
}

/** The stored PDF: from the S3 bucket, else from Parse over the private network (GridFS by default). 404 without one. */
export async function payslipPdf(o: any): Promise<Response> {
  if (o.pdfKey) {
    const s3 = s3Client((await settings()).s3)
    if (!s3) throw createError({ statusCode: 502, statusMessage: 'Este PDF está en S3, que ya no está configurado' })
    return new Response(await s3.file(o.pdfKey).arrayBuffer().catch(() => { throw createError({ statusCode: 502, statusMessage: 'No se pudo leer el PDF de S3' }) }))
  }
  if (!o.file) throw createError({ statusCode: 404, statusMessage: 'Esta nómina no tiene PDF' })
  const res = await fetch(`${parseEndpoints()[0]}/files/${process.env.PARSE_ID}/${encodeURIComponent(o.file.name)}`)
  if (!res.ok) throw createError({ statusCode: 502, statusMessage: 'No se pudo leer el PDF' })
  return res
}

const PROMPT = (example: string) => `Extraes los datos de una nómina española a partir del texto de su PDF.
Responde SOLO con un objeto JSON, sin explicaciones ni markdown, con esta forma:
{"year":2025,"month":3,"kind":"Ordinaria","items":[["Salario Base",1708.4,0],["Retención I.R.P.F.",0,1176.33]],"employer":[["Cot.Cont.Comun.Emp.(Informativo)",885.19]],"gross":0,"ded":0,"net":0,"rate":0,"ssbase":0,"ssacc":0,"taxbaseacc":0,"taxacc":0,"pensionMonthly":0}

Reglas:
- year/month: el periodo liquidado ("Del 1 al 31 de Marzo de 2025"), no la fecha de pago.
- kind: "Ordinaria", o "Complementaria", "Atrasos", "Paga extra"… si el documento lo indica.
- items: cada línea de la tabla de conceptos, como [concepto, devengo, deducción]; una de las dos columnas es 0. En plantillas con código, "1 -", "2 -" y "5 -" son devengos y "3 -" y "4 -" deducciones. Las líneas "Retención IRPF Pagos Esp. No Reperc." llevan el mismo importe en ambas columnas. Usa el nombre del concepto tal y como aparece, sin el código. No incluyas líneas informativas (sección "Informativos", desglose de complementos, "Sueldo Total/Mes Completo", "Total Salario Referencia", "Contribución Definida Cotización", cotizaciones de empresa).
- employer: las líneas "Cotizaciones Empresa. Informativo" como [concepto, importe].
- gross = total devengado, ded = total deducciones, net = líquido a percibir. Deben cumplir gross − ded = net y coincidir con la suma de las columnas de items.
- rate: porcentaje de retención IRPF del mes. ssbase: base de cotización por contingencias comunes del mes.
- ssacc, taxbaseacc, taxacc: acumulados del año en el pie (cotización del trabajador acumulada, base IRPF acumulada, retención IRPF acumulada).
- pensionMonthly: importe de "Contribución Definida Cotización" (plan de pensiones de empresa), 0 si no aparece.
- Importes como números con punto decimal. Si un dato no aparece, 0.
${example ? `\nEjemplo de una nómina de esta misma persona ya extraída correctamente (misma plantilla, mismos nombres de concepto):\n${example}` : ''}`

/** PDF → structured payslip, via LiteLLM or the user's own AI (`ai`). Account numbers and ids are removed before the text leaves the app. */
export async function extractPayslip(bytes: Uint8Array, example?: Omit<Payslip, 'id' | 'status'>, model?: string, ai?: UserAi) {
  const pdf = await getDocumentProxy(bytes.slice()).catch(() => { throw createError({ statusCode: 422, statusMessage: 'No se puede abrir: no es un PDF o está dañado' }) })
  const { text } = await extractText(pdf, { mergePages: true })
  if (text.replace(/\s/g, '').length < 80) throw createError({ statusCode: 422, statusMessage: 'El PDF no tiene texto legible (¿está escaneado?)' })
  const redacted = text.replace(/\bES\d{2}[\d *]{10,}/g, '[IBAN]').replace(/\b\d{8}[A-Z]\b|\b[XYZ]\d{7}[A-Z]\b/g, '[DNI]')
  const sample = example && JSON.stringify({ year: example.year, month: example.month, kind: example.kind, items: example.items, employer: example.employer, ...Object.fromEntries(NUMBERS.map(k => [k, example[k]])) })
  // ponytail: Claude 5.5 rejects temperature 0 (only 1); others get 0 for stable extraction.
  // maxTokens covers hidden reasoning too (mimo spends ~2-3k before answering).
  const { text: answer } = await llmChat([
    { role: 'system', content: PROMPT(sample || '') },
    { role: 'user', content: redacted.slice(0, 30_000) }
  ], { model, ai, temperature: model?.startsWith('anthropic/') ? undefined : 0, maxTokens: 16_000 })
  try {
    return clean(JSON.parse(answer.slice(answer.indexOf('{'), answer.lastIndexOf('}') + 1)))
  } catch (e: any) {
    throw e?.statusCode ? e : createError({ statusCode: 502, statusMessage: 'El modelo no devolvió una nómina válida' })
  }
}
