// A recurring payment the user adds by hand, like a subscription: { id?, name, amount (euro cents), every: week | month
// | quarter | year, start (its first charge, YYYY-MM-DD), category?, domain?, account? (the one it comes out of; kept
// when not sent, "" for none) }, or { id, remove: true } → the recurring payments again.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`recurring:${user.objectId}`, 120, 3600)
  await saveSubscription(user.objectId, await readBody(event).catch(() => ({})))
  return recurringFor(user.objectId)
})
