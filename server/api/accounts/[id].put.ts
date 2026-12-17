import { cleanAccount, owes, type AccountType } from '../../../shared/utils/money'

// Rename, retype (a card a bank calls an account), hide, archive, count in net worth or not; the balance and currency
// only of an account kept by hand; a portfolio's cash account (`cashAccount`: another of the user's accounts, not a
// portfolio, or null).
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
  if (patch.type === account.type) delete patch.type
  if (account.provider !== 'manual') {
    // A bank's account: its own name, currency and balance are the bank's. Its type is the user's to correct (a card
    // the bank calls an account): what it owes turns negative now, and the next sync keeps it so.
    for (const k of ['name', 'currency', 'balance']) delete patch[k]
    if (patch.type) {
      Object.assign(patch, { typeByUser: true }, owes(patch.type as AccountType) && {
        ...(account.balance != null && { balance: -Math.abs(account.balance) }),
        ...(account.balances && { balances: account.balances.map(b => ({ ...b, amount: -Math.abs(b.amount) })) })
      })
    }
  } else if ('balance' in patch) patch.balanceAt = new Date().toISOString()
  const saved = await editAccount(user.objectId, id, patch)
  // A new link files the cash account's buys and dividends anew; a new type, what pays a card (analysis.ts).
  if ('cashAccount' in patch || 'type' in patch) await categoriseQuietly(user.objectId)
  return saved
})
