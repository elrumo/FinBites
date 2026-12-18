import { createHash, randomUUID } from 'node:crypto'
import { readMultipartFormData, type H3Event } from 'h3'
import { getDocumentProxy } from 'unpdf'
import { check, clean, periodLabel, periodsLabel, readingFor, sameSlip } from '../../shared/utils/payroll'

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
 * Store the PDF (or a statement's CSV: `type`, `ext`) → the fields that point a payslip (or an import) at it: `pdfKey` in the S3 bucket chosen in /setup, else
 * `file` in Parse files (GridFS, or Parse's own S3 when PARSE_FILES=s3). Each payslip keeps where its PDF
 * went, so turning S3 on or off later leaves the PDFs stored before readable.
 */
export async function storePdf(file: { data: Buffer, filename?: string }, sha256: string, type = 'application/pdf', ext = 'pdf') {
  const meta = { fileName: (file.filename || '').slice(0, 200), sha256 }
  const s3 = s3Client((await settings()).s3)
  if (s3) {
    const key = `pdfs/${randomUUID()}.${ext}`
    await s3.write(key, file.data, { type }).catch(() => { throw createError({ statusCode: 502, statusMessage: 'No se pudo guardar el PDF en S3' }) })
    return { pdfKey: key, file: null, ...meta }
  }
  const stored = await parseUploadFile(`${sha256.slice(0, 20)}.${ext}`, file.data, type)
  return { file: { __type: 'File', name: stored.name }, pdfKey: null, ...meta }
}

/** A stored file (storePdf's fields) deleted from S3 or Parse. Best effort: a file already gone is no error. */
export async function dropStoredFile(o: { pdfKey?: string | null, file?: { name: string } | null }) {
  if (o.pdfKey) await s3Client((await settings()).s3)?.delete(o.pdfKey).catch(() => {})
  else if (o.file?.name) {
    await fetch(`${parseEndpoints()[0]}/files/${encodeURIComponent(o.file.name)}`, {
      method: 'DELETE', headers: { 'X-Parse-Application-Id': process.env.PARSE_ID || '', 'X-Parse-Master-Key': process.env.PARSE_MASTER_KEY || '' }
    }).catch(() => {})
  }
}

/** Put a PDF on a stored payslip. Its data becomes the PDF's reading, unless the stored data adds up and the reading doesn't. */
export async function attachPdf(userId: string, p: Pick<Payslip, 'id' | 'status'>, data: ReturnType<typeof clean>, pdf: Record<string, unknown>) {
  // ponytail: a replaced PDF stays in GridFS, like a deleted payslip's; delete the old file if storage matters.
  if (p.status === 'ok' && check(data)) return parseRequest(`/classes/Payslip/${p.id}`, { method: 'PUT', body: pdf, master: true })
  return savePayslip(userId, data, pdf, p.id)
}

/**
 * One uploaded PDF and the payslips read from it, by this server's AI or (the native app) on the device, stored: each
 * reading goes on the stored payslip for it (sameSlip) when that one has no PDF yet, else becomes a new payslip.
 * 409 when the PDF is stored already or every payslip in it has one. → the Parse objects, as stored.
 */
export async function saveReadings(userId: string, file: { data: Buffer, filename?: string }, sha256: string, readings: ReturnType<typeof clean>[]) {
  if (!readings.length) throw createError({ statusCode: 422, statusMessage: 'No se encontró ninguna nómina en el PDF' })
  await assertNewPdf(userId, sha256) // ponytail: again after a minutes-long extraction; a unique (owner, sha256) index if two uploads race within ms
  const stored = await listPayslips(userId) // listed now: parallel uploads saved meanwhile
  const todo = readings.map(data => ({ data, same: sameSlip(stored, data) })).filter(r => !r.same?.hasPdf)
  if (!todo.length) throw createError({ statusCode: 409, statusMessage: readings.length > 1 ? `${periodsLabel(readings)} ya tienen PDF` : `${periodsLabel(readings)} ya tiene PDF` })

  const pdf = await storePdf(file, sha256) // once; every payslip in it points at the same file
  const ids: string[] = []
  for (const { data, same } of todo) {
    if (same) await attachPdf(userId, same, data, pdf)
    ids.push(same?.id ?? (await savePayslip(userId, data, pdf)).objectId)
  }
  return Promise.all(ids.map(id => getOwned(userId, id)))
}

/** A new PDF for stored payslip `p`, with what was read from it: the reading of p's period (422 without one) goes on p (see attachPdf). */
export async function replacePdf(userId: string, p: Payslip, file: { data: Buffer, filename?: string }, sha256: string, readings: ReturnType<typeof clean>[]) {
  const data = readingFor(readings, p)
  if (!data) throw createError({ statusCode: 422, statusMessage: readings.length ? `Este PDF es de ${periodsLabel(readings)}, no de ${periodLabel(p)}` : `Este PDF es de otro periodo, no de ${periodLabel(p)}` })
  await attachPdf(userId, p, data, await storePdf(file, sha256))
  return getOwned(userId, p.id)
}

/**
 * Bulk import: the original "Mi nómina" JSON ({ years: { "2025": [ … ] } }) or this app's export (an array).
 * Idempotent: a payslip with the same period and amounts is skipped.
 */
export async function importPayslips(userId: string, body: any) {
  const rows: any[] = Array.isArray(body) ? body : Object.values(body?.years || {}).flat()
  if (!rows.length || rows.length > 600) throw createError({ statusCode: 400, statusMessage: 'No hay nóminas en el JSON' })
  const key = (p: { year: number, month: number, gross: number, net: number }) => `${p.year}-${p.month}-${p.gross}-${p.net}`
  const seen = new Set((await listPayslips(userId)).map(key))
  let imported = 0
  for (const row of rows) {
    const data = clean(row)
    if (seen.has(key(data))) continue
    await savePayslip(userId, data)
    seen.add(key(data))
    imported++
  }
  return { imported, skipped: rows.length - imported }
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

/** The reader's instructions (system prompt), with an earlier payslip that added up as `example` (JSON) when there is one. */
export const PAYSLIP_PROMPT = (example: string) => `Extraes los datos de una nómina española (recibo individual de salarios) a partir del texto de su PDF. Puede ser de cualquier empresa, convenio o programa de nóminas.
El texto conserva la maquetación: cada línea es una fila del documento y las columnas quedan alineadas con espacios, así que la posición de un importe dice en qué columna está (devengo o deducción). Los rótulos de columnas y casillas pueden faltar (a veces van impresos como imagen): dedúcelos por la posición y por cómo cuadran las sumas. Una nómina puede ocupar varias páginas con la cabecera repetida. Si el documento trae varias nóminas (la ordinaria y la paga extra, varios meses…), extráelas todas, cada una por separado y en orden.

Responde SOLO con un objeto JSON, sin explicaciones ni markdown, con una entrada por nómina en "payslips" y esta forma:
{"payslips":[{"year":2025,"month":3,"kind":"Ordinaria","items":[["Salario Base",1708.4,0,"fixed"],["Retención IRPF",0,276.33,"tax"]],"employer":[["Contingencias comunes",403.18]],"gross":0,"ded":0,"net":0,"rate":0,"ssbase":0,"ssacc":0,"taxbaseacc":0,"taxacc":0,"pensionMonthly":0}]}

Reglas:
- year/month: el periodo liquidado ("Del 1 al 31 de marzo de 2025", "Periodo 01/03/2025 a 31/03/2025", "MARZO 2025"), no la fecha de pago ni de emisión. Si abarca varios meses (una paga extra, unos atrasos), su último mes.
- kind: "Ordinaria", o "Paga extra", "Atrasos", "Complementaria", "Finiquito"… si el documento lo indica.
- items: cada concepto que suma al total devengado o al total de deducciones, como [concepto, devengo, deducción, tipo]; la columna que no usa va a 0. El concepto tal y como aparece, sin el código ni el número de línea de delante. Las cantidades, precios, bases y porcentajes que acompañan a un concepto no son su importe. Un importe negativo (regularización, devolución) va con su signo. Si un concepto lleva el mismo importe en las dos columnas (p. ej. el ingreso a cuenta de IRPF de una retribución en especie que no se repercute), ponlo en las dos.
- No pongas en items lo que no suma a los totales: bases de cotización, desgloses, apartados informativos, salario de referencia, cotizaciones o aportaciones de la empresa.
- tipo, según la columna:
  devengos: "fixed" (salario base, complementos fijos o de convenio, antigüedad, pagas extra prorrateadas o no), "variable" (incentivos, bonus, comisiones, horas extra, productividad, objetivos, guardias, pagas de beneficios), "prior" (variable de un año anterior al de la nómina), "arrears" (atrasos de meses anteriores), "kind" (retribución en especie: seguro médico o de vida, coche, vivienda…), "shares" (acciones recibidas: RSU, stock awards), "allowance" (percepciones no salariales: dietas, kilometraje, plus transporte, indemnizaciones, suplidos), "tax" (ingreso a cuenta de IRPF no repercutido), "other".
  deducciones: "tax" (retenciones e ingresos a cuenta de IRPF), "ss" (cotización del trabajador a la Seguridad Social: contingencias comunes, desempleo, formación profesional, MEI, horas extra, solidaridad), "shares" (compra de acciones de la empresa: ESPP), "advance" (anticipos), "kind" (descuento del valor de la retribución en especie), "other" (resto: plan de pensiones del trabajador, seguros, retribución flexible, cuota sindical, embargos, préstamos…).
- employer: lo que cotiza la empresa a la Seguridad Social, concepto a concepto, como [concepto, importe]; [] si no aparece.
- gross = total devengado, ded = total a deducir, net = líquido total a percibir. Deben cumplir gross − ded = net y coincidir con la suma de cada columna de items.
- rate: porcentaje de retención de IRPF del mes. ssbase: base de cotización por contingencias comunes del mes (también puede ir en el pie sin rótulo).
- ssacc, taxbaseacc, taxacc: acumulados del año (cotización del trabajador, base sujeta a IRPF, retención de IRPF). Suelen ir en el pie, a menudo sin rótulo: reconócelos por su tamaño (la cotización acumulada ronda la del mes por los meses transcurridos del año; la base y la retención acumuladas son al menos las del mes). 0 solo si la nómina no los trae.
- pensionMonthly: aportación de la empresa al plan de pensiones del trabajador este mes (suele ir en informativos o en especie); 0 si no aparece.
- Importes como números con punto decimal: "1.234,56" es 1234.56. Si un dato no aparece, 0.
${example ? `\nUna nómina anterior de esta persona ya extraída y que cuadra. Si el documento es de la misma empresa y plantilla, usa sus mismos nombres de concepto y tipos; si no, guíate solo por el documento:\n${example}` : ''}`

// pdf.js text matrix × the page's view (which applies its rotation): where an item sits on the page as shown.
const mul = (a: number[], b: number[]) => [a[0]! * b[0]! + a[2]! * b[1]!, a[1]! * b[0]! + a[3]! * b[1]!, a[0]! * b[2]! + a[2]! * b[3]!, a[1]! * b[2]! + a[3]! * b[3]!, a[0]! * b[4]! + a[2]! * b[5]! + a[4]!, a[1]! * b[4]! + a[3]! * b[5]! + a[5]!]

/**
 * Each page's text as laid out on it (like pdftotext -layout), headed `--- Página n ---`: a line per row, columns kept
 * apart by spaces (1 character = 4 points), so the model sees which column an amount sits in. Plain extraction runs
 * a row's cells together, and a devengo and a deducción read the same.
 */
export async function layoutPages(pdf: Awaited<ReturnType<typeof getDocumentProxy>>) {
  const pages: string[] = []
  for (let n = 1; n <= pdf.numPages; n++) {
    const page = await pdf.getPage(n)
    const view = page.getViewport({ scale: 1 }).transform
    const rows: { y: number, cells: { x: number, end: number, size: number, s: string }[] }[] = []
    const side: string[] = [] // vertical text (margin notes): after the page
    for (const it of (await page.getTextContent()).items) {
      if (!('str' in it) || !it.str.trim()) continue
      const [a, b, , , x, y] = mul(view, it.transform) as [number, number, number, number, number, number]
      if (Math.abs(b) > Math.abs(a)) { side.push(it.str.trim()); continue }
      const size = Math.hypot(a, b) || 8
      let row = rows.find(r => Math.abs(r.y - y) < size * 0.4)
      if (!row) rows.push(row = { y, cells: [] })
      row.cells.push({ x, end: x + it.width, size, s: it.str })
    }
    const lines = rows.sort((p, q) => p.y - q.y).map((r) => {
      let line = '', end = -Infinity
      for (const c of r.cells.sort((p, q) => p.x - q.x)) {
        const gap = c.x - end
        // Pieces of one phrase: joined (a space if there's room for one). The next column: at its place.
        line = gap < c.size ? line + (gap > c.size * 0.15 && !line.endsWith(' ') ? ' ' : '') : line.padEnd(Math.max(Math.round(c.x / 4), line.length + 1))
        line += c.s
        end = c.end
      }
      return line.trimEnd()
    })
    pages.push(`--- Página ${n} ---\n${lines.join('\n')}${side.length ? `\n${side.join(' ')}` : ''}`)
  }
  return pages
}

/** A long document's first call: which pages make each payslip (the user message: each page's start and end). */
export const PAYSLIP_SPLIT_PROMPT = `Recibes el principio y el final de cada página de un PDF con nóminas españolas. Di qué páginas forman cada nómina: una nómina puede ocupar varias páginas (la cabecera se repite y los totales van en la última), y las páginas que no son una nómina (portada, resumen anual, certificado) se quedan fuera.
Responde SOLO con JSON, sin explicaciones, con la primera y la última página de cada nómina, en orden. Por ejemplo: {"payslips":[[1,3],[4,6],[7,7]]}`

/** Account numbers and personal ids, out of the text before it leaves the app. */
export const redactIds = (text: string) => text
  .replace(/\bES\d{2}(?: {0,3}[\d*]{4}){5}/g, '[IBAN]')
  .replace(/\b\d{8} ?-?[A-Z]\b|\b[XYZ] ?-?\d{7} ?-?[A-Z]\b/g, '[DNI]')
  .replace(/\b\d{2}[ /-]?\d{8}[ /-]?\d{2}\b/g, '[NAF]')

/** The JSON in a model's answer: from its first { or [ to its last } or ]. Throws when there's none. */
const json = (answer: string) => JSON.parse(answer.slice(answer.search(/[[{]/), Math.max(answer.lastIndexOf('}'), answer.lastIndexOf(']')) + 1))

/** The payslips in a model's answer ({ payslips: […] }, an array, or one payslip), cleaned, and what's wrong with any. */
export function readAnswer(answer: string) {
  const data: ReturnType<typeof clean>[] = [], problems: string[] = []
  let list: unknown[] = []
  try {
    const j = json(answer)
    list = Array.isArray(j) ? j : Array.isArray(j?.payslips) ? j.payslips : [j]
  } catch {
    problems.push('La respuesta no es un JSON válido con la forma pedida')
  }
  for (const x of list) {
    try {
      const d = clean(x)
      data.push(d)
      const note = check(d)
      if (note) problems.push(`${periodLabel(d)}: ${note}`)
    } catch (e: any) {
      problems.push(String(e?.statusMessage || e?.message))
    }
  }
  if (!list.length && !problems.length) problems.push('No hay ninguna nómina en la respuesta')
  return { data, problems }
}

/** The split call's answer → each payslip's [first, last] page, in order, within the document and not overlapping. */
export function pageRanges(answer: string, pages: number): [number, number][] {
  let list: unknown
  try {
    const j = json(answer)
    list = Array.isArray(j) ? j : j?.payslips
  } catch { return [] }
  const ranges = (Array.isArray(list) ? list : [])
    .filter((r): r is [number, number] => Array.isArray(r) && Number.isInteger(r[0]) && Number.isInteger(r[1]) && r[0] >= 1 && r[0] <= r[1] && r[1] <= pages)
    .sort((a, b) => a[0] - b[0])
  return ranges.filter((r, i) => i === 0 || r[0] > ranges[i - 1]![1])
}

/** `fn` over `xs`, `n` at a time, the results in order. */
export async function inTurns<T, R>(xs: T[], n: number, fn: (x: T) => Promise<R>): Promise<R[]> {
  const out: R[] = []
  let next = 0
  await Promise.all(Array.from({ length: Math.min(n, xs.length) }, async () => {
    while (next < xs.length) { const i = next++; out[i] = await fn(xs[i]!) }
  }))
  return out
}

/** An earlier payslip that added up, as the reader's prompt shows it: its lines carry their tags (guessed for payslips read before tags), so the model sees them in use. */
export const payslipExample = (example: Omit<Payslip, 'id' | 'status'>) => JSON.stringify({
  year: example.year, month: example.month, kind: example.kind, items: example.items.map(x => [x[0], x[1], x[2], tagOf(x)]),
  employer: example.employer, ...Object.fromEntries(NUMBERS.map(k => [k, example[k]]))
})

/** The second go at a reading that didn't parse or add up: what's wrong, and how to read again. */
export const PAYSLIP_RETRY = (problems: string[]) => `${problems.join('\n')}\nVuelve a leer el documento (columnas, signos, líneas que faltan o sobran, totales del pie) y responde SOLO con el JSON completo corregido, con todas las nóminas.`

/** The payslips in some pages' text (or a whole PDF). A reading that doesn't parse or add up gets one more try, told what's wrong. */
async function readPayslips(content: ChatMessage['content'], system: string, options: LlmOptions, step: (p: Partial<Progress>) => void) {
  const messages: ChatMessage[] = [{ role: 'system', content: system }, { role: 'user', content }]
  const ask = async (msgs: ChatMessage[]) => {
    const { text: answer } = await llmChat(msgs, options)
    return { answer, ...readAnswer(answer) }
  }
  const first = await ask(messages)
  if (!first.problems.length) return first.data
  step({ retry: first.problems })
  const second = await ask([...messages, { role: 'assistant', content: first.answer || '(sin respuesta)' }, {
    role: 'user', content: PAYSLIP_RETRY(first.problems)
  }]).catch(() => undefined)
  step({ retry: [] })
  // The retry wins when it reads something and the first didn't, or as many payslips with fewer problems.
  const best = second?.data.length && (!first.data.length || (second.data.length >= first.data.length && second.problems.length < first.problems.length)) ? second : first
  // data: every problem, and the start of the answer, for the upload dialog's details.
  if (!best.data.length) throw createError({ statusCode: 502, statusMessage: `El modelo no devolvió una nómina válida (${best.problems[0]})`, data: { problems: best.problems, answer: best.answer.slice(0, 2000) } })
  return best.data
}

/**
 * PDF → the payslips in it (usually one; a PDF can hold the ordinaria and the paga extra, or a whole year), via
 * LiteLLM or the user's own AI (`ai`). Account numbers and ids are removed before the text leaves the app; a PDF with
 * no text (scanned, photographed) goes whole, unredacted, for the model to read (the upload dialog says so).
 * `step` hears how far it has gone (the upload dialog shows it).
 */
export async function extractPayslips(bytes: Uint8Array, example?: Omit<Payslip, 'id' | 'status'>, model?: string, ai?: UserAi, step: (p: Partial<Progress>) => void = () => {}) {
  if (!ai) model ||= process.env.LITELLM_PAYSLIP_MODEL || undefined
  step({ stage: 'text' })
  const pdf = await getDocumentProxy(bytes.slice()).catch(() => { throw createError({ statusCode: 422, statusMessage: 'No se puede abrir: no es un PDF o está dañado' }) })
  const pages = (await layoutPages(pdf)).map(redactIds)
  const scanned = pages.join('').replace(/--- Página \d+ ---|\s/g, '').length < 80
  step({ stage: 'ai', pages: pages.length })
  const sample = example && payslipExample(example)
  // Temperature 0 for stable extraction (litellm.ts leaves it out for Claude).
  // maxTokens covers hidden reasoning too. Low effort: on a 3-page IBM payslip mimo thinks 4k tokens (86 s), not 12k (252 s),
  // and reads it the same. ponytail: a gateway model that refuses reasoning_effort fails here; LiteLLM's drop_params fixes that.
  const options: LlmOptions = { model, ai, temperature: 0, maxTokens: 16_000, reasoning: 'low' }
  // ponytail: a scan is read in one call, however many pages (no text to split it by).
  if (scanned) {
    step({ parts: 1, read: 0 })
    const file = { type: 'pdf' as const, url: `data:application/pdf;base64,${Buffer.from(bytes).toString('base64')}`, name: 'nomina.pdf' }
    const data = await readPayslips([file, { type: 'text', text: 'Este PDF no tiene capa de texto (está escaneado): lee las nóminas del documento adjunto.' }], PAYSLIP_PROMPT(sample || ''), options, step).catch((e) => {
      // A provider or model that takes no PDF refuses it: say why the PDF can't be read (and, from one's own AI, its reason).
      if ([400, 413, 415, 422].includes(e?.data?.status)) throw createError({ statusCode: 422, statusMessage: ai ? `El PDF no tiene texto legible (¿está escaneado?) y el modelo no aceptó el PDF (${e.statusMessage})` : 'El PDF no tiene texto legible (¿está escaneado?) y el modelo no aceptó el PDF' })
      throw e
    })
    step({ read: 1 })
    return data
  }
  // A long document (a year in one file) is split into its payslips first, so no one answer has to hold them all.
  // ponytail: past 6 pages; a split that comes back empty reads the whole document at once, which may miss some.
  let ranges: [number, number][] = []
  if (pages.length > 6) {
    step({ split: true })
    const brief = (page: string) => { const l = page.split('\n'); return l.length > 30 ? [...l.slice(0, 20), '[…]', ...l.slice(-8)].join('\n') : page }
    const { text } = await llmChat([{ role: 'system', content: PAYSLIP_SPLIT_PROMPT }, { role: 'user', content: pages.map(brief).join('\n\n').slice(0, 60_000) }], options)
    ranges = pageRanges(text, pages.length)
  }
  const parts = ranges.length ? ranges.map(([a, b]) => pages.slice(a - 1, b).join('\n\n')) : [pages.join('\n\n')]
  let read = 0
  step({ split: false, parts: parts.length, read })
  return (await inTurns(parts, 3, async (part) => {
    const data = await readPayslips(part.slice(0, 60_000), PAYSLIP_PROMPT(sample || ''), options, step)
    step({ read: ++read })
    return data
  })).flat()
}
