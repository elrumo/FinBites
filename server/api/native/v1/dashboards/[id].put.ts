// Replace a dashboard: { title, widgets, baseUpdatedAt? } → { id, updatedAt } (409 with the current one when it changed since).
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  const id = getRouterParam(event, 'id')!
  const body = await readBody<any>(event).catch(() => null)
  const current = await getDashboard(user.objectId, id)
  assertUnchanged(current, body?.baseUpdatedAt)
  return saveDashboard(user.objectId, { ...body, id })
})
