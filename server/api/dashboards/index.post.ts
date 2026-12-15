// Save a dashboard: no `id` creates it, an `id` replaces it. → { id }
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  return saveDashboard(user.objectId, await readBody(event).catch(() => null))
})
