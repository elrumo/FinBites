import { cleanAccount } from '../../../shared/utils/money'

// Rename, hide, archive, count in net worth or not; the balance and currency only of an account kept by hand.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  const id = getRouterParam(event, 'id')!
  const account = await ownedAccount(user.objectId, id)
  const patch: Record<string, unknown> = cleanAccount(await readBody(event), true)
  if (account.provider !== 'manual') {
    // A bank's account: its own name, type, currency and balance are the bank's.
    for (const k of ['name', 'type', 'currency', 'balance']) delete patch[k]
  } else if ('balance' in patch) patch.balanceAt = new Date().toISOString()
  return editAccount(user.objectId, id, patch)
})
