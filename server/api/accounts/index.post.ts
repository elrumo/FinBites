import { cleanAccount } from '../../../shared/utils/money'

// A new account kept by hand (cash, a card with no API, a loan…): { name, type, currency, balance? (minor units) }.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`accounts:${user.objectId}`, 60, 3600)
  const data = cleanAccount(await readBody(event))
  return newAccount(user.objectId, data, data.balance != null ? { balanceAt: new Date().toISOString() } : {})
})
