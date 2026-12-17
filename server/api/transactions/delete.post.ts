// Delete some of the user's movements: { ids } (1–500). Their keys stay on their account (`dropped`), so a bank's next
// sync or the same statement imported again doesn't bring them back (saveIncoming skips them). Then everything is
// filed again: a transfer whose other side went is money in or out again.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`txn-edit:${user.objectId}`, 300, 3600)
  const mine = await chosenTxns(user.objectId, (await readBody<{ ids?: unknown }>(event))?.ids, 'objectId,account,externalId')
  const keys = new Map<string, string[]>()
  for (const o of mine) if (o.externalId) keys.set(o.account, [...(keys.get(o.account) || []), o.externalId])
  // ponytail: `dropped` only grows; cap it (oldest out) if someone deletes tens of thousands.
  await parseBatch([
    ...[...keys].map(([account, objects]) => ({ method: 'PUT' as const, path: `/classes/Account/${account}`, body: { dropped: { __op: 'AddUnique', objects } } })),
    ...mine.map(o => ({ method: 'DELETE' as const, path: `/classes/Transaction/${o.objectId}` }))
  ])
  await categoriseQuietly(user.objectId)
  return { removed: mine.length }
})
