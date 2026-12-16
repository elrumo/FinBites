import { netWorth } from '../../../shared/utils/money'

// The user's accounts, their bank connections, and what the ones that count add up to, in euros (other currencies at today's rate, Yahoo).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  const accounts = await listAccounts(user.objectId)
  const currencies = [...new Set(accounts.map(a => a.currency).filter(c => c !== 'EUR'))]
  const rates = Object.fromEntries(await Promise.all(currencies.map(async c => [c, await quote(`${c}EUR=X`).then(q => q.price, () => 0)] as const)))
  const [connections, app] = await Promise.all([listConnections(user.objectId), bankingAppInfo(user.objectId)])
  return { accounts, rates, netWorth: netWorth(accounts, rates), connections, banking: Boolean(app.own || app.server) }
})
