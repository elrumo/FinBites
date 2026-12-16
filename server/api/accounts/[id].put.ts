import { cleanAccount } from '../../../shared/utils/money'

// Rename, hide, archive, count in net worth or not; the balance and currency only of an account kept by hand; a
// portfolio's cash account (`cashAccount`: another of the user's accounts, not a portfolio, or null).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  const id = getRouterParam(event, 'id')!
  const account = await ownedAccount(user.objectId, id)
  const body = await readBody(event)
  const patch: Record<string, unknown> = cleanAccount(body, true)
  if (body?.cashAccount !== undefined) {
    if (account.type !== 'brokerage') throw createError({ statusCode: 400, statusMessage: 'Solo una cartera de inversión tiene cuenta de efectivo' })
    const cash = body.cashAccount ? await ownedAccount(user.objectId, String(body.cashAccount)) : null
    if (cash && (cash.type === 'brokerage' || cash.id === id)) throw createError({ statusCode: 400, statusMessage: 'La cuenta de efectivo no puede ser una cartera' })
    patch.cashAccount = cash?.id ?? null
  }
  if (account.provider !== 'manual') {
    // A bank's account: its own name, type, currency and balance are the bank's.
    for (const k of ['name', 'type', 'currency', 'balance']) delete patch[k]
  } else if ('balance' in patch) patch.balanceAt = new Date().toISOString()
  const saved = await editAccount(user.objectId, id, patch)
  // A new link files the cash account's buys and dividends anew (analysis.ts).
  if ('cashAccount' in patch) await categoriseQuietly(user.objectId)
  return saved
})
