import { createError } from 'h3'
import { balancesOf, cleanAccount, foreign, fromMinor, type Account } from '../../shared/utils/money'
import { findCashAccount, investmentSummary, isIsin, positionStats, unitPrice, units, vested, worth, type PortfolioHolding } from '../../shared/utils/investments'
import { positionKey } from '../../shared/utils/brokerStatements'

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
  price: o.price, value: o.value, currency: o.currency || 'EUR', asOf: o.asOf, source: o.source, priceSource: o.priceSource || 'provider', pricedAt: o.pricedAt,
  vests: o.vests || undefined
})

export const listHoldings = async (userId: string, w: object = {}) => (await ownedAll('Holding', userId, w, undefined, 'createdAt')).map(toHolding)

/**
 * A portfolio's positions now: those stored are replaced by `holdings` (one per ISIN and vesting day: updated, added,
 * and the ones no longer there deleted). A Yahoo symbol found before stays; positions typed by hand aren't touched.
 */
export async function replaceHoldings(userId: string, account: string, holdings: Omit<PortfolioHolding, 'id' | 'account'>[]) {
  const old = (await ownedAll('Holding', userId, { account })).filter(o => o.source !== 'manual')
  const byKey = new Map(old.map(o => [positionKey({ isin: o.isin, vests: o.vests || undefined }), o]))
  const now = new Set(holdings.map(positionKey))
  await parseBatch([
    ...holdings.map((h) => {
      const o = byKey.get(positionKey(h))
      const body = { ...h, symbol: h.symbol || o?.symbol || null, avgCost: h.avgCost ?? null, vests: h.vests ?? null }
      return o
        ? { method: 'PUT' as const, path: `/classes/Holding/${o.objectId}`, body }
        : { method: 'POST' as const, path: '/classes/Holding', body: { ...body, account, owner: owner(userId), ACL: acl(userId) } }
    }),
    ...old.filter(o => !now.has(positionKey({ isin: o.isin, vests: o.vests || undefined }))).map(o => ({ method: 'DELETE' as const, path: `/classes/Holding/${o.objectId}` }))
  ])
}

/** A new portfolio of the user's, linked to its institution's cash account when there is one (provider manual: none). */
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
 * A portfolio's balance from its holdings (their value, in the account's currency: others at today's rate; unvested
 * units left out), as the account's balance and today's snapshot. With `yahoo`, holdings without a fresh price of
 * their own get Yahoo's first.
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
  for (const h of holdings.filter(h => vested(h, today()))) value += h.currency === account.currency ? h.value : account.currency === 'EUR' && rates[h.currency] ? Math.round(fromMinor(h.value, h.currency) * rates[h.currency]! * 100) : 0
  await saveSnapshot(userId, account.id, today(), value, undefined, { holdingsValue: value })
  await editAccount(userId, account.id, { balance: value, balanceAt: new Date().toISOString() })
  return value
}

/**
 * Every portfolio of the user's with holdings, revalued with Yahoo's prices (Inversiones › Actualizar precios); one
 * being synced is skipped. One without holdings keeps its balance: it's kept by hand (Cuentas).
 */
export async function revalueAll(userId: string) {
  const held = new Set((await ownedAll('Holding', userId, {}, 'account')).map(h => h.account as string))
  for (const a of (await listAccounts(userId)).filter(a => a.type === 'brokerage' && !a.archived && held.has(a.id))) await withLock(`account:${a.id}`, 10 * 60_000, () => revalue(userId, a, { yahoo: true }))
}

// ---- Positions typed by hand ----
// Brokers with no API and no statement worth reading (EquatePlus, Morgan Stanley's stock plans): the user types the
// security and the units, and Yahoo prices them every day like any other holding. They go in a portfolio of their own
// (provider manual), never in one a broker fills: its next sync or statement would replace them.

const bad = (statusMessage: string) => createError({ statusCode: 400, statusMessage })
const num = (v: unknown) => typeof v === 'number' ? v : Number(String(v ?? '').trim().replace(',', '.'))
const DAY_RE = /^\d{4}-\d{2}-\d{2}$/

/** A security as typed (an ISIN or a Yahoo ticker) → what's stored of it and today's price, in its currency (euros for one Yahoo quotes in pence or cents). */
async function lookUp(typed: string) {
  const s = typed.trim().toUpperCase()
  if (!/^[A-Z0-9.\-^=]{1,20}$/.test(s)) throw bad('Escribe el ISIN o el ticker')
  const symbol = isIsin(s) ? await symbolFor(s) : s
  const q = symbol ? await quote(symbol, { interval: '1d', from: new Date(Date.now() - 7 * DAY).toISOString().slice(0, 10) }).catch(() => null) : null
  if (!q || !(q.price > 0)) throw bad(`Yahoo Finance no tiene precio para ${s}`)
  const currency = /^[A-Z]{3}$/.test(q.currency) ? q.currency : 'EUR'
  return { isin: s, symbol: q.symbol, name: q.name, currency, price: unitPrice(currency === q.currency ? q.price : q.eur, currency), pricedAt: q.time }
}

/** Units (> 0), the average price paid per unit in the security's currency (optional) and the day they vest (optional). */
function handInput(b: Record<string, unknown>, currency: string) {
  const quantity = units(num(b.quantity))
  if (!(quantity > 0 && quantity < 1e9)) throw bad('Escribe cuántos títulos tienes')
  const avgCost = b.avgCost == null || b.avgCost === '' ? null : unitPrice(num(b.avgCost), currency)
  if (avgCost !== null && !(avgCost >= 0)) throw bad('El precio medio no es un número')
  const vests = b.vests ? String(b.vests) : null
  if (vests && (!DAY_RE.test(vests) || Number.isNaN(Date.parse(vests)))) throw bad('La fecha de consolidación no es válida')
  return { quantity, avgCost, vests }
}

/** A hand-typed holding of the user's, with its portfolio. */
async function handHolding(userId: string, id: string) {
  const o = await ownedObject('Holding', userId, id, 'Posición no encontrada')
  if (o.source !== 'manual') throw bad('Esta posición la da tu bróker: cámbiala allí')
  return { o, account: await ownedAccount(userId, o.account) }
}

/** A position typed by hand: { account: id | 'new', name? (the new portfolio's), security, quantity, avgCost?, vests? }. */
export async function addHolding(userId: string, b: Record<string, unknown>) {
  const found = await lookUp(String(b.security || ''))
  const input = handInput(b, found.currency)
  let account: Account
  if (b.account === 'new') {
    account = await newPortfolio(userId, { provider: 'manual', name: String(b.name || '').trim().slice(0, 80) || found.name })
  } else {
    account = await ownedAccount(userId, String(b.account || ''))
    if (account.type !== 'brokerage' || account.provider !== 'manual') throw bad('Las posiciones a mano van en una cartera tuya, no en la de un bróker conectado')
  }
  await lockedOr409(`account:${account.id}`, 60_000, async () => {
    const { isin, symbol, name, currency, price, pricedAt } = found
    await parseRequest('/classes/Holding', { master: true, body: {
      account: account.id, isin, symbol, name, ...input, price, value: worth(input.quantity, price), currency,
      asOf: today(), source: 'manual', priceSource: 'yahoo', pricedAt, owner: owner(userId), ACL: acl(userId)
    } })
    await revalue(userId, account)
  })
  return { account: account.id }
}

/** New units, average price or vesting day for a hand-typed position. */
export async function editHolding(userId: string, id: string, b: Record<string, unknown>) {
  const { o, account } = await handHolding(userId, id)
  const input = handInput(b, o.currency)
  await lockedOr409(`account:${account.id}`, 60_000, async () => {
    await parseRequest(`/classes/Holding/${id}`, { method: 'PUT', master: true, body: { ...input, value: worth(input.quantity, o.price), asOf: today() } })
    await revalue(userId, account)
  })
}

export async function dropHolding(userId: string, id: string) {
  const { account } = await handHolding(userId, id)
  await lockedOr409(`account:${account.id}`, 60_000, async () => {
    await parseRequest(`/classes/Holding/${id}`, { method: 'DELETE', master: true })
    await revalue(userId, account)
  })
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

/**
 * A position's page (Inversiones › a security): the holding, its value in euros (null without a rate), its portfolio,
 * every movement of that security there (newest first) and what they add up to, and its Yahoo symbol for the price
 * chart (/api/market/quote), found by ISIN when it has none yet.
 */
export async function holdingPageFor(userId: string, id: string) {
  const h = toHolding(await ownedObject('Holding', userId, id, 'Posición no encontrada'))
  const [account, txns, rates, symbol] = await Promise.all([
    ownedAccount(userId, h.account),
    ownedAll('Transaction', userId, { account: h.account, isin: h.isin }, undefined, '-bookingDate').then(r => r.map(toTxn)),
    eurRates([h.currency]),
    h.symbol || symbolFor(h.isin)
  ])
  const rate = h.currency === 'EUR' ? 1 : rates[h.currency]
  return {
    holding: { ...h, symbol: symbol || undefined, unvested: !vested(h, today()), eur: rate ? Math.round(fromMinor(h.value, h.currency) * rate * 100) : null },
    portfolio: { id: account.id, name: account.customName || account.name, provider: account.provider },
    txns, stats: positionStats(h, txns, today())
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
