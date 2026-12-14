// Run the extraction again on the stored PDF, optionally with another model.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`upload:${user.objectId}`, 100, 3600)
  const o = await getOwned(user.objectId, getRouterParam(event, 'id')!)
  if (!o.file) throw createError({ statusCode: 400, statusMessage: 'Esta nómina no tiene PDF' })
  const { model } = await readBody<{ model?: string }>(event).catch(() => ({} as any)) || {}
  const bytes = new Uint8Array(await (await payslipPdf(o)).arrayBuffer())
  const example = (await listPayslips(user.objectId)).findLast(p => p.status === 'ok' && p.id !== o.objectId)
  await savePayslip(user.objectId, await extractPayslip(bytes, example, model), {}, o.objectId)
  return toPayslip(await getOwned(user.objectId, o.objectId))
})
