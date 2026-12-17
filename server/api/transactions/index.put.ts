import { cleanTxnEdit } from '../../../shared/utils/money'

// The user's edit of one or many movements: { ids: [...], category?, subcategories? | addSubcategories? |
// removeSubcategories?, note?, tags?, kind?, similar?, suggest? } (money.ts cleanTxnEdit). A category chosen here is
// the user's (categorySource 'user'): no sync, rule or AI changes it after. With `similar`, it's also a rule for their
// payees: their other movements, and those to come, get it too (learnRules). With `suggest`, the answer lists their
// other movements with the same payees not filed this way yet (similarFor), for the page to offer; when there are none,
// the category is the rule for their movements to come (nothing else of theirs changes now).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`txn-edit:${user.objectId}`, 300, 3600)
  const body = await readBody<any>(event)
  const ids = Array.isArray(body?.ids) ? body.ids.map(String) : []
  const patch = cleanTxnEdit(body)
  const updated = await editTxns(user.objectId, ids, patch)
  let similar: number | undefined
  if (body?.similar === true && patch.category !== undefined) {
    await learnRules(user.objectId, ids, patch.category)
    similar = await whenFree(() => categoriseAll(user.objectId)) ?? 0
  }
  const subs = Array.isArray(patch.subcategories) ? patch.subcategories : patch.subcategories?.__op === 'AddUnique' ? patch.subcategories.objects : []
  const suggestions = body?.suggest === true && (patch.category || subs.length)
    ? await similarFor(user.objectId, ids, { category: patch.category || undefined, subcategories: subs })
    : undefined
  if (suggestions?.length === 0 && patch.category && similar === undefined) await learnRules(user.objectId, ids, patch.category)
  return { updated, ...(similar !== undefined && { similar }), ...(suggestions && { suggestions }) }
})
