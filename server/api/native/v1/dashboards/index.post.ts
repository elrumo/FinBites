// A new dashboard: { title, widgets } → { id, updatedAt }.
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  const body = await readBody<any>(event).catch(() => null)
  return saveDashboard(user.objectId, { ...body, id: undefined })
})
