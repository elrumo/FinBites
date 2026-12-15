export default defineEventHandler(async (event) => {
  await deleteChat((await requireUser(event)).objectId, getRouterParam(event, 'id')!)
  return { ok: true }
})
