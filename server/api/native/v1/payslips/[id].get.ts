export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  return nativePayslip(await getOwned(user.objectId, getRouterParam(event, 'id')!))
})
