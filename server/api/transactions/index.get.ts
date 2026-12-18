// Movements, newest first, 100 at a time (?page=), filtered by ?account=id,id &from= &to= (YYYY-MM-DD) &q= &dir=in|out
// &status=booked|pending &kind= &category= ('' = none) &import= (an importId: what a document brought). Hidden accounts'
// movements only when asked for by account.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  const q = getQuery(event)
  const accounts = await listAccounts(user.objectId)
  const ids = q.account ? accounts.map(a => a.id) : accounts.filter(a => !a.hidden).map(a => a.id)
  if (!ids.length) return { items: [], total: 0, sums: {} }
  const page = Math.max(0, Math.min(1000, Number.parseInt(String(q.page || 0), 10) || 0))
  return queryTxns(user.objectId, readTxnQuery(q, ids), page * 100, 100)
})
