import { extractText, getDocumentProxy } from 'unpdf'

// Payslips live in the Parse class `Payslip`, one object per document, owned by
// a user (pointer + owner-only ACL). The app talks to Parse with the master key,
// so every query here filters by owner: that filter is the access control.

const owner = (userId: string) => ({ __type: 'Pointer', className: '_User', objectId: userId })
const num = (v: unknown) => { const n = Number(v); return Number.isFinite(n) ? Math.round(n * 100) / 100 : 0 }
const str = (v: unknown, max = 120) => String(v ?? '').trim().slice(0, max)
const NUMBERS = ['gross', 'ded', 'net', 'rate', 'ssbase', 'ssacc', 'taxbaseacc', 'taxacc', 'pensionMonthly'] as const

export const toPayslip = (o: any): Payslip => ({
  id: o.objectId, year: o.year, month: o.month, kind: o.kind || '', items: o.items || [], employer: o.employer || [],
  ...Object.fromEntries(NUMBERS.map(k => [k, o[k] || 0])) as Record<typeof NUMBERS[number], number>,
  status: o.status, note: o.note || '', fileName: o.fileName || '', hasPdf: Boolean(o.file), createdAt: o.createdAt
})

/** Untrusted input (LLM output, an imported JSON) → the fields we store. */
export function clean(i: any) {
  const year = Math.trunc(Number(i?.year)), month = Math.trunc(Number(i?.month))
  if (!(year >= 1990 && year <= 2100 && month >= 1 && month <= 12)) throw createError({ statusCode: 422, statusMessage: 'No se reconoce el periodo de la nómina' })
  const items = (Array.isArray(i.items) ? i.items : []).slice(0, 200)
    .filter((x: any) => Array.isArray(x) && x[0]).map((x: any) => [str(x[0]), num(x[1]), num(x[2])] as Item)
  const employer = (Array.isArray(i.employer) ? i.employer : []).slice(0, 50)
    .filter((x: any) => Array.isArray(x) && x[0]).map((x: any) => [str(x[0]), num(x[1])] as [string, number])
  return { year, month, kind: str(i.kind, 40), items, employer, ...Object.fromEntries(NUMBERS.map(k => [k, num(i[k])])) as Record<typeof NUMBERS[number], number> }
}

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
  const note = check(data)
  const body = { ...data, status: note ? 'review' : 'ok', note: note || '', ...extra }
  if (id) return parseRequest(`/classes/Payslip/${id}`, { method: 'PUT', body, master: true })
  return parseRequest<{ objectId: string }>('/classes/Payslip', {
    body: { ...body, owner: owner(userId), ACL: { [userId]: { read: true, write: true } } }, master: true
  })
}

export const deletePayslip = (id: string) => parseRequest(`/classes/Payslip/${id}`, { method: 'DELETE', master: true })

/** The stored PDF, read from Parse over the private network (GridFS by default). */
export async function payslipPdf(o: any): Promise<Response> {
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

/** PDF → structured payslip, via LiteLLM. Account numbers and ids are removed before the text leaves the app. */
export async function extractPayslip(bytes: Uint8Array, example?: Payslip, model?: string) {
  const { text } = await extractText(await getDocumentProxy(bytes.slice()), { mergePages: true })
  if (text.replace(/\s/g, '').length < 80) throw createError({ statusCode: 422, statusMessage: 'El PDF no tiene texto legible (¿está escaneado?)' })
  const redacted = text.replace(/\bES\d{2}[\d *]{10,}/g, '[IBAN]').replace(/\b\d{8}[A-Z]\b|\b[XYZ]\d{7}[A-Z]\b/g, '[DNI]')
  const sample = example && JSON.stringify({ year: example.year, month: example.month, kind: example.kind, items: example.items, employer: example.employer, ...Object.fromEntries(NUMBERS.map(k => [k, example[k]])) })
  // ponytail: Claude 5.5 rejects temperature 0 (only 1); others get 0 for stable extraction.
  // maxTokens covers hidden reasoning too (mimo spends ~2-3k before answering).
  const { text: answer } = await llmChat([
    { role: 'system', content: PROMPT(sample || '') },
    { role: 'user', content: redacted.slice(0, 30_000) }
  ], { model, temperature: model?.startsWith('anthropic/') ? undefined : 0, maxTokens: 16_000 })
  try {
    return clean(JSON.parse(answer.slice(answer.indexOf('{'), answer.lastIndexOf('}') + 1)))
  } catch (e: any) {
    throw e?.statusCode ? e : createError({ statusCode: 502, statusMessage: 'El modelo no devolvió una nómina válida' })
  }
}
