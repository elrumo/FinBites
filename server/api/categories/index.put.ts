// Replace the user's own categories: [{ label, icon? }] → as stored (each one's id comes from its name). A category
// removed here stays on the movements filed under it, shown by its id, until they're filed again.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`categories:${user.objectId}`, 60, 3600)
  return saveCategories(user.objectId, await readBody(event).catch(() => []))
})
