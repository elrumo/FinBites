// One movement's page: { txn, pair (the other side of money moving between the user's accounts, or null), payee
// (payeeHistory: totals, month by month, rhythm, next), txns (the payee's movements, newest first) }.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  return transactionPage(user.objectId, String(getRouterParam(event, 'id') || '').slice(0, 32))
})
