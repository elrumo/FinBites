// Change a payslip's data: its fields as in a payslip (year, month, kind, items, employer, gross, ded, net, …) and
// `baseUpdatedAt`, the version it was edited on (409 with the current one when it changed since). For the app's
// editor and for a payslip read again on the device. Status is the arithmetic check's. → the payslip as stored.
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  const o = await getOwned(user.objectId, getRouterParam(event, 'id')!)
  const body = await readBody<any>(event).catch(() => null)
  assertUnchanged(o, body?.baseUpdatedAt, nativePayslip(o))
  await savePayslip(user.objectId, clean(body), {}, o.objectId)
  return nativePayslip(await getOwned(user.objectId, o.objectId))
})
