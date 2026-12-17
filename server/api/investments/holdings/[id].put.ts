// A hand-typed position's units, average price or vesting day: { quantity, avgCost?, vests? }.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`holdings:${user.objectId}`, 120, 3600)
  await editHolding(user.objectId, getRouterParam(event, 'id')!, await readBody(event) || {})
  return { ok: true }
})
