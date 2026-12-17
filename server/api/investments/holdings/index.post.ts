// A position typed by hand (EquatePlus, a stock plan): { account: id | 'new', name?, security (ISIN or ticker),
// quantity, avgCost?, vests? } → { account }. Yahoo prices it from then on.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`holdings:${user.objectId}`, 120, 3600) // each looks the security up on Yahoo
  return addHolding(user.objectId, await readBody(event) || {})
})
