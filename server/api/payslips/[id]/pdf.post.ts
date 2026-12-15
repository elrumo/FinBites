// Replace (or add) one payslip's PDF by hand. The new PDF is read too, and must be for the same period.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`upload:${user.objectId}`, 500, 3600)
  const p = toPayslip(await getOwned(user.objectId, getRouterParam(event, 'id')!))
  const { file, model, sha256 } = await readPdfUpload(event)
  await assertNewPdf(user.objectId, sha256, p.id)

  const example = (await listPayslips(user.objectId)).findLast(x => x.status === 'ok' && x.id !== p.id)
  const readings = await extractPayslips(new Uint8Array(file.data), example, model)
  const data = readingFor(readings, p)
  if (!data) throw createError({ statusCode: 422, statusMessage: `Este PDF es de ${periodsLabel(readings)}, no de ${periodLabel(p)}` })
  await attachPdf(user.objectId, p, data, await storePdf(file, sha256))
  return toPayslip(await getOwned(user.objectId, p.id))
})
