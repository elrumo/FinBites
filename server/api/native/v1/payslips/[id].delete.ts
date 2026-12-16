export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  const o = await getOwned(user.objectId, getRouterParam(event, 'id')!)
  await deletePayslip(o.objectId)
  return { ok: true }
})
