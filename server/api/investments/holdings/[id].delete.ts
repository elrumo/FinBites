// A hand-typed position, gone (sold, or typed by mistake).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await dropHolding(user.objectId, getRouterParam(event, 'id')!)
  return { ok: true }
})
