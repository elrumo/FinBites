// Run the extraction again on the stored PDF, optionally with another model.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`upload:${user.objectId}`, 500, 3600)
  const o = await getOwned(user.objectId, getRouterParam(event, 'id')!)
  const { model } = await readBody<{ model?: string }>(event).catch(() => ({} as any)) || {}
  const bytes = new Uint8Array(await (await payslipPdf(o)).arrayBuffer())
  const example = (await listPayslips(user.objectId)).findLast(p => p.status === 'ok' && p.id !== o.objectId)
  // A PDF with several payslips: this one's. With one, whatever it reads (the period may be what was misread).
  const readings = await extractPayslips(bytes, example, model)
  const data = readings.length === 1 ? readings[0] : readingFor(readings, toPayslip(o))
  if (!data) throw createError({ statusCode: 422, statusMessage: `En su PDF no está la nómina de ${periodLabel(toPayslip(o))} (trae ${periodsLabel(readings)})` })
  await savePayslip(user.objectId, data, {}, o.objectId)
  return toPayslip(await getOwned(user.objectId, o.objectId))
})
