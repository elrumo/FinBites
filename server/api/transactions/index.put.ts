import { cleanTxnEdit } from '../../../shared/utils/money'

// The user's edit of one or many movements: { ids: [...], category?, note?, tags?, kind?, similar? }. A category chosen
// here is the user's (categorySource 'user'): no sync, rule or AI changes it after. With `similar`, it's also a rule for
// their payees: their other movements, and those to come, get it too (learnRules).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`txn-edit:${user.objectId}`, 300, 3600)
  const body = await readBody<any>(event)
  const ids = Array.isArray(body?.ids) ? body.ids.map(String) : []
  const patch = cleanTxnEdit(body)
  const updated = await editTxns(user.objectId, ids, patch)
  if (body?.similar !== true || patch.category === undefined) return { updated }
  await learnRules(user.objectId, ids, patch.category)
  return { updated, similar: await categoriseAll(user.objectId) ?? 0 }
})
