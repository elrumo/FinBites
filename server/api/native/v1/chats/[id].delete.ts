export default defineEventHandler(async (event) => {
  await deleteChat((await requireBearer(event)).objectId, getRouterParam(event, 'id')!)
  return { ok: true }
})
