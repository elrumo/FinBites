export default defineEventHandler(async (event) => {
  await deleteDashboard((await requireBearer(event)).objectId, getRouterParam(event, 'id')!)
  return { ok: true }
})
