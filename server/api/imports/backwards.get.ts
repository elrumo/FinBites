import { backwardsImports } from '../../../shared/utils/statements'

// Statements stored in a card the wrong way round, purchases as money in (statements.ts backwardsImports): each with
// its movements' ids, for Movimientos to offer turning them round (transactions/flip).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  const cards = new Set((await listAccounts(user.objectId)).filter(a => a.type === 'card').map(a => a.id))
  if (!cards.size) return []
  const ts = await ownedAll('Transaction', user.objectId, { account: { $in: [...cards] }, importId: { $exists: true } }, 'objectId,account,amount,importId,bookingDate')
  return backwardsImports(ts.map(o => ({ id: o.objectId, account: o.account, amount: o.amount, importId: o.importId, bookingDate: o.bookingDate })), cards)
})
