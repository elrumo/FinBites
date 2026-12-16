// Read the stored PDF again with this server's AI, optionally with another model: { model? } → the payslip.
// (Read on the device instead: GET its pdf, read it, PUT the payslip.) Streams progress like the upload.
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  requireServerAi()
  await rateLimit(`upload:${user.objectId}`, 500, 3600)
  const o = await getOwned(user.objectId, getRouterParam(event, 'id')!)
  const { model } = await readBody<{ model?: string }>(event).catch(() => ({} as any)) || {}

  return withProgress(event, async (step) => {
    const bytes = new Uint8Array(await (await payslipPdf(o)).arrayBuffer())
    const example = (await listPayslips(user.objectId)).findLast(p => p.status === 'ok' && p.id !== o.objectId)
    const readings = await extractPayslips(bytes, example, model, undefined, step)
    // A PDF with several payslips: this one's. With one, whatever it reads (the period may be what was misread).
    const data = readings.length === 1 ? readings[0] : readingFor(readings, toPayslip(o))
    if (!data) throw createError({ statusCode: 422, statusMessage: `En su PDF no está la nómina de ${periodLabel(toPayslip(o))} (trae ${periodsLabel(readings)})` })
    step({ stage: 'save' })
    await savePayslip(user.objectId, data, {}, o.objectId)
    return nativePayslip(await getOwned(user.objectId, o.objectId))
  })
})
