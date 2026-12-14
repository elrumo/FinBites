export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  const o = await getOwned(user.objectId, getRouterParam(event, 'id')!)
  await deletePayslip(o.objectId)
  // ponytail: the PDF stays in GridFS (Parse has no cascade); add a file delete if storage ever matters.
  return { ok: true }
})
