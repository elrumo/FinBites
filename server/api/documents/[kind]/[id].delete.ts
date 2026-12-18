// Remove a document and its files; ?items=1 takes what it brought too (its movements, or its payslips), else that stays.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`txn-edit:${user.objectId}`, 300, 3600)
  const id = (getRouterParam(event, 'id', { decode: true }) || '').slice(0, 80)
  const r = await removeDocument(user.objectId, getRouterParam(event, 'kind') || '', id, getQuery(event).items === '1')
  if (r.removed) await categoriseQuietly(user.objectId) // a transfer whose other side went is money in or out again
  return r
})
