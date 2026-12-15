export default defineEventHandler(async (event) => {
  await deleteDashboard((await requireUser(event)).objectId, getRouterParam(event, 'id')!)
  return { ok: true }
})
