// The banks a country's users can connect, from Enable Banking (cached a day).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  return institutions(user.objectId, String(getQuery(event).country || 'ES').toUpperCase())
})
