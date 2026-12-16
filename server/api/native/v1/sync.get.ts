// ?since=<serverTime of the last sync> → what changed since (everything without it); see syncSince.
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  const since = getQuery(event).since
  return syncSince(user, typeof since === 'string' && since ? since : undefined)
})
