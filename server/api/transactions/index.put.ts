import { cleanTxnEdit } from '../../../shared/utils/money'

// The user's edit of one or many movements: { ids: [...], category?, note?, tags?, kind? }. A category chosen here is
// the user's (categorySource 'user'): no sync, rule or AI changes it after.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`txn-edit:${user.objectId}`, 300, 3600)
  const body = await readBody<any>(event)
  const ids = Array.isArray(body?.ids) ? body.ids.map(String) : []
  return { updated: await editTxns(user.objectId, ids, cleanTxnEdit(body)) }
})
