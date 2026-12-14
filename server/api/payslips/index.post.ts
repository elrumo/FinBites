import { createHash } from 'node:crypto'

// One PDF per request (the page uploads several in parallel): extract with the LLM, store the PDF, save.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`upload:${user.objectId}`, 500, 3600) // ponytail: a first upload can be years of payslips; caps LLM spend per user
  const form = await readMultipartFormData(event)
  const file = form?.find(f => f.name === 'file')
  const model = form?.find(f => f.name === 'model')?.data.toString()
  if (!file?.data.length || !(file.type === 'application/pdf' || /\.pdf$/i.test(file.filename || ''))) throw createError({ statusCode: 400, statusMessage: 'Sube un PDF' })
  if (file.data.length > 10_000_000) throw createError({ statusCode: 413, statusMessage: 'El PDF supera 10 MB' })

  const sha256 = createHash('sha256').update(file.data).digest('hex')
  const where = encodeURIComponent(JSON.stringify({ owner: { __type: 'Pointer', className: '_User', objectId: user.objectId }, sha256 }))
  const noDupe = async () => {
    const { count } = await parseRequest<{ count: number }>(`/classes/Payslip?where=${where}&count=1&limit=0`, { master: true })
    if (count) throw createError({ statusCode: 409, statusMessage: 'Este PDF ya está subido' })
  }
  await noDupe()

  const example = (await listPayslips(user.objectId)).findLast(p => p.status === 'ok')
  const data = await extractPayslip(new Uint8Array(file.data), example, model)
  await noDupe() // ponytail: again after the minutes-long extraction; a unique (owner, sha256) index if two tabs race within ms
  const stored = await parseUploadFile(`${sha256.slice(0, 20)}.pdf`, file.data, 'application/pdf')
  const { objectId } = await savePayslip(user.objectId, data, { file: { __type: 'File', name: stored.name }, fileName: (file.filename || '').slice(0, 200), sha256 })
  return toPayslip(await getOwned(user.objectId, objectId))
})
