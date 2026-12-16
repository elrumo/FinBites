import { balancesOf, netWorth } from '../../../shared/utils/money'

// The user's accounts, their bank connections, and what the ones that count add up to, in euros (other currencies at today's rate, Yahoo).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  const accounts = await listAccounts(user.objectId)
  const rates = await eurRates(accounts.flatMap(a => balancesOf(a).map(b => b.currency)))
  const [connections, app] = await Promise.all([listConnections(user.objectId), bankingAppInfo(user.objectId)])
  return { accounts, rates, netWorth: netWorth(accounts, rates), connections, banking: Boolean(app.own || app.server) }
})
