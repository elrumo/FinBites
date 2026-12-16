import { balancesOf, cleanAccount, foreign, fromMinor, type Account } from '../../shared/utils/money'
import { findCashAccount, investmentSummary, worth, type PortfolioHolding } from '../../shared/utils/investments'

// Portfolios in Parse: an `Account` of type brokerage, its positions as `PortfolioHolding` objects (one per security, replaced
// as a whole by each sync or statement) and its value day by day as `BalanceSnapshot`s. Owner pointer and owner-only
// ACL on each, and every query filtered by owner (accounts.ts). Prices: the provider's own when it gives one, else
// Yahoo Finance's, found by ISIN (market.ts).

const owner = (userId: string) => ({ __type: 'Pointer', className: '_User', objectId: userId })
const acl = (userId: string) => ({ [userId]: { read: true, write: true } })
const today = () => new Date().toISOString().slice(0, 10)
const DAY = 86_400_000

export const toHolding = (o: any): PortfolioHolding => ({
  id: o.objectId, account: o.account, isin: o.isin, symbol: o.symbol || undefined, name: o.name || o.isin, quantity: o.quantity, avgCost: o.avgCost ?? undefined,
  price: o.price, value: o.value, currency: o.currency || 'EUR', asOf: o.asOf, source: o.source, priceSource: o.priceSource || 'provider', pricedAt: o.pricedAt
})

export const listHoldings = async (userId: string, w: object = {}) => (await ownedAll('Holding', userId, w, undefined, 'createdAt')).map(toHolding)

/**
 * A portfolio's positions now: those stored are replaced by `holdings` (one per ISIN: updated, added, and the ones no
 * longer there deleted). A Yahoo symbol found before stays.
 */
export async function replaceHoldings(userId: string, account: string, holdings: Omit<PortfolioHolding, 'id' | 'account'>[]) {
  const old = await ownedAll('Holding', userId, { account })
  const byIsin = new Map(old.map(o => [o.isin as string, o]))
  const now = new Set(holdings.map(h => h.isin))
  await parseBatch([
    ...holdings.map((h) => {
      const o = byIsin.get(h.isin)
      const body = { ...h, symbol: h.symbol || o?.symbol || null, avgCost: h.avgCost ?? null }
      return o
        ? { method: 'PUT' as const, path: `/classes/Holding/${o.objectId}`, body }
        : { method: 'POST' as const, path: '/classes/Holding', body: { ...body, account, owner: owner(userId), ACL: acl(userId) } }
    }),
    ...old.filter(o => !now.has(o.isin)).map(o => ({ method: 'DELETE' as const, path: `/classes/Holding/${o.objectId}` }))
  ])
}

/** A new portfolio of the user's, linked to its institution's cash account when there is one. */
export async function newPortfolio(userId: string, o: { provider: string, name: string, connection?: string, institution?: { name: string, logo?: string } }) {
  const cashAccount = findCashAccount(await listAccounts(userId), o.provider)
  return newAccount(userId, cleanAccount({ name: o.name, type: 'brokerage', currency: 'EUR' }), {
    provider: o.provider, connection: o.connection || null, institution: o.institution || null, cashAccount: cashAccount || null
  })
}

/** Yahoo Finance's symbol for an ISIN: the first listing its search finds (kept a week). */
export const symbolFor = (isin: string) =>
  cache.wrap(`isin:${isin}`, 7 * 86_400, async () => (await searchSymbols(isin).catch(() => []))[0]?.symbol || null)

/**
 * Each holding's price from Yahoo where the provider's own is missing or a day old: by its symbol (found by ISIN), in
 * the holding's currency (euros at today's rate when Yahoo lists it in another). A holding Yahoo doesn't know keeps
 * its price. → the holdings, repriced.
 */
export async function yahooPrices(holdings: PortfolioHolding[], now = Date.now()) {
  return Promise.all(holdings.map(async (h) => {
    if (h.priceSource === 'provider' && now - Date.parse(h.pricedAt) < DAY) return h
    const symbol = h.symbol || await symbolFor(h.isin)
    if (!symbol) return h
    const q = await quote(symbol, { interval: '1d', from: new Date(now - 7 * DAY).toISOString().slice(0, 10) }).catch(() => null)
    const perUnit = !q ? NaN : q.currency.toUpperCase() === h.currency ? q.price : h.currency === 'EUR' ? q.eur : NaN
    if (!Number.isFinite(perUnit) || perUnit <= 0) return { ...h, symbol }
    const price = Math.round(perUnit * 100 * 1e4) / 1e4
    return { ...h, symbol, price, value: worth(h.quantity, price), priceSource: 'yahoo' as const, pricedAt: q!.time }
  }))
}

/**
 * A portfolio's balance from its holdings (their value, in the account's currency: others at today's rate), as the
 * account's balance and today's snapshot. With `yahoo`, holdings without a fresh price of their own get Yahoo's first.
 */
export async function revalue(userId: string, account: Account, o: { yahoo?: boolean } = {}) {
  let holdings = await listHoldings(userId, { account: account.id })
  if (o.yahoo && holdings.length) {
    const repriced = await yahooPrices(holdings)
    const changed = repriced.filter((h, i) => h !== holdings[i])
    await parseBatch(changed.map(h => ({ method: 'PUT' as const, path: `/classes/Holding/${h.id}`, body: { symbol: h.symbol || null, price: h.price, value: h.value, priceSource: h.priceSource, pricedAt: h.pricedAt } })))
    holdings = repriced
  }
  const rates = await eurRates(holdings.map(h => h.currency))
  let value = 0
  for (const h of holdings) value += h.currency === account.currency ? h.value : account.currency === 'EUR' && rates[h.currency] ? Math.round(fromMinor(h.value, h.currency) * rates[h.currency]! * 100) : 0
  await saveSnapshot(userId, account.id, today(), value, undefined, { holdingsValue: value })
  await editAccount(userId, account.id, { balance: value, balanceAt: new Date().toISOString() })
  return value
}

/** Every portfolio of the user's, revalued with Yahoo's prices (Inversiones › Actualizar precios); one being synced is skipped. */
export async function revalueAll(userId: string) {
  for (const a of (await listAccounts(userId)).filter(a => a.type === 'brokerage' && !a.archived)) await withLock(`account:${a.id}`, 10 * 60_000, () => revalue(userId, a, { yahoo: true }))
}

/**
 * The scheduler's daily pass: portfolios (any user's) with a holding priced more than 20 h ago get Yahoo's prices and
 * today's snapshot, so a portfolio filled from statements has a history too. A few at a time.
 */
export async function revalueDue(limit = 20) {
  const w = encodeURIComponent(JSON.stringify({ pricedAt: { $lt: new Date(Date.now() - 20 * 3_600_000).toISOString() } }))
  const { results } = await parseRequest<{ results: any[] }>(`/classes/Holding?where=${w}&keys=owner,account&limit=500`, { master: true })
  const due = [...new Map(results.map(h => [h.account as string, h.owner.objectId as string])).entries()].slice(0, limit)
  for (const [id, userId] of due) {
    const account = await ownedAccount(userId, id).catch(() => null)
    if (account && !account.archived) await withLock(`account:${id}`, 10 * 60_000, () => revalue(userId, account, { yahoo: true })).catch(e => console.warn(`[investments] revalue ${id}: ${e?.message || e}`))
  }
}

/** The Inversiones page: every portfolio with its holdings, movements and history (investments.ts investmentSummary). */
export async function investmentsFor(userId: string) {
  const accounts = await listAccounts(userId)
  const ids = accounts.filter(a => a.type === 'brokerage').map(a => a.id)
  const [holdings, ts, snapshots] = ids.length
    ? await Promise.all([
        listHoldings(userId, { account: { $in: ids } }),
        allTxns(userId, { accounts: ids }),
        ownedAll('BalanceSnapshot', userId, { account: { $in: ids } }, 'account,date,balance', 'date')
      ])
    : [[], [], []]
  // What's held at today's rate; each movement at its own day's.
  const other = ts.filter(t => foreign(t.currency))
  const [rates, dayRates] = await Promise.all([
    eurRates([...holdings.map(h => h.currency), ...accounts.flatMap(a => balancesOf(a).map(b => b.currency))]),
    eurHistory(other.map(t => t.currency), other.reduce((d, t) => t.bookingDate < d ? t.bookingDate : d, today()))
  ])
  return investmentSummary({ accounts, holdings, ts, snapshots, rates, dayRates, today: today() })
}
