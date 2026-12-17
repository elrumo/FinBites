import { turnedRound } from '../../../shared/utils/statements'

// Turn the sign of some of the user's movements round: { ids } (1–500), stored the wrong way round (a card's statement
// read with its purchases as money in: statements.ts turnedRound). Then everything is filed again, so a card's payment
// pairs with the bank's charge for it and counts once.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`txn-edit:${user.objectId}`, 300, 3600)
  const mine = await chosenTxns(user.objectId, (await readBody<{ ids?: unknown }>(event))?.ids, 'objectId,amount,original,externalId,bookingDate')
  await parseBatch(mine.map(o => ({ method: 'PUT' as const, path: `/classes/Transaction/${o.objectId}`, body: turnedRound(o) })))
  await categoriseQuietly(user.objectId)
  return { flipped: mine.length }
})
