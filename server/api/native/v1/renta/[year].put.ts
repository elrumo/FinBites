// Replace one year's renta profile (an item removed, the year started over, or the on-device wizard's or assistant's
// new profile): { facts, items, next, summary } → the profile as stored. Last write wins: profiles only grow by facts.
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  const body = await readBody<any>(event).catch(() => ({}))
  return saveProfile(user.objectId, cleanProfile({ ...body, year: getRouterParam(event, 'year') }))
})
