// Today's prices for every portfolio (Yahoo Finance where the provider gave none today), then the page again.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`prices:${user.objectId}`, 20, 3600)
  await revalueAll(user.objectId)
  return investmentsFor(user.objectId)
})
