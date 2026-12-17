// Investments: what each portfolio holds, what it's worth, what it has paid and cost, and how it has done. Pure, like
// money.ts: the server (server/utils/investments.ts), the browser and the tests work the same figures out the same way.
//
// A portfolio is an Account of type `brokerage` holding securities (PortfolioHolding objects). Its cash may live in another
// account, linked by `cashAccount` (Trade Republic's cash account, N26's main account, both read through Enable
// Banking). Its movements (buy, sell, dividend, interest, fee, tax) are each event's cash side, signed as in money.ts:
// a buy is −, a dividend +. Those of a linked portfolio are the same money as movements of its cash account, so
// Análisis counts the cash account's side (filed by mirrors()) and never the portfolio's.

import { accountInEuros, balancesOf, exponent, fromMinor, inEuros, type Account, type DayRates, type Txn, type TxnKind } from './money'

export type PortfolioHolding = {
  id?: string
  account: string
  /** Its ISIN; for one typed by hand by its ticker (IBM), the ticker. */
  isin: string
  /** Yahoo Finance's symbol for it, once found (prices). */
  symbol?: string
  name: string
  /** Units held (fractional shares have decimals). */
  quantity: number
  /** Average price paid per unit, in minor units (may have decimals); none when the provider doesn't say. */
  avgCost?: number
  /** The latest price per unit, in minor units (may have decimals). */
  price: number
  /** quantity × price, integer minor units. */
  value: number
  currency: string
  /** YYYY-MM-DD: the day the position was said (a sync, a statement). */
  asOf: string
  /** Who said the position: traderepublic, n26, or manual (typed by the user: EquatePlus, a stock plan…). */
  source: string
  /** Where the price came from: the provider itself, its statement, or Yahoo Finance (searched by ISIN). */
  priceSource: 'provider' | 'statement' | 'yahoo'
  /** ISO time of the price. */
  pricedAt: string
  /** YYYY-MM-DD: units not the user's until that day (unvested RSUs). Shown apart; they count from that day on. */
  vests?: string
}

/** Whether a holding's units are the user's on `today` (not unvested RSUs). */
export const vested = (h: Pick<PortfolioHolding, 'vests'>, today: string) => !h.vests || h.vests <= today

export const INVESTMENT_KINDS: TxnKind[] = ['buy', 'sell', 'dividend', 'interest', 'fee', 'tax']
export const isInvestmentKind = (k: TxnKind) => INVESTMENT_KINDS.includes(k)

/**
 * A price per unit as written ("23.4567", "23,4567" with `decimal` ',', or a JSON number) → minor units of `currency`,
 * with up to 4 more decimals (a unit price isn't an amount: 23,456789 € is 2345.6789). NaN for anything else.
 */
export function unitPrice(value: string | number, currency = 'EUR', decimal: '.' | ',' = '.') {
  let s = typeof value === 'number' ? String(value) : value.trim().replace(/[\s€$£]/g, '')
  if (typeof value === 'string') s = decimal === ',' ? s.replace(/\./g, '').replace(',', '.') : s.replace(/,/g, '')
  const n = /^-?\d+(\.\d+)?(e-?\d+)?$/i.test(s) ? Number(s) : NaN
  return Number.isFinite(n) ? Math.round(n * 10 ** exponent(currency) * 1e4) / 1e4 : NaN
}
/** Units, to 8 decimals (fractions of a share); NaN for anything that isn't a number. */
export const units = (q: string | number) => {
  const n = typeof q === 'number' ? q : /^-?\d+(\.\d+)?$/.test(q.trim()) ? Number(q.trim()) : NaN
  return Number.isFinite(n) ? Math.round(n * 1e8) / 1e8 : NaN
}
/** What `quantity` units at `price` (minor units per unit) are worth, in whole minor units. */
export const worth = (quantity: number, price: number) => Math.round(quantity * price)

/** An ISIN with a right check digit (ISO 6166: Luhn over its letters as numbers). */
export function isIsin(s: string) {
  if (!/^[A-Z]{2}[A-Z0-9]{9}\d$/.test(s)) return false
  const digits = [...s.slice(0, 11)].map(c => parseInt(c, 36)).join('')
  let sum = 0
  for (let i = 0; i < digits.length; i++) {
    let d = Number(digits[digits.length - 1 - i])
    if (i % 2 === 0) d = d * 2 > 9 ? d * 2 - 9 : d * 2
    sum += d
  }
  return (10 - sum % 10) % 10 === Number(s[11])
}

// ---- Linking a portfolio to its cash account ----
const INSTITUTION: Record<string, RegExp> = { traderepublic: /trade\s*republic/i, n26: /\bn26\b/i }

/**
 * The account a new portfolio of `provider` belongs to: that institution's cash account (its current account, one a
 * bank connection reads first), never another portfolio or an archived account. undefined: none yet (the user links it
 * later).
 */
export function findCashAccount(accounts: Account[], provider: string) {
  const re = INSTITUTION[provider]
  if (!re) return undefined
  const theirs = accounts.filter(a => a.type !== 'brokerage' && !a.archived && re.test(`${a.institution?.name || ''} ${a.name}`))
  return (theirs.find(a => a.type === 'checking' && a.connection) ?? theirs.find(a => a.type === 'checking') ?? theirs[0])?.id
}

/** portfolio id → its cash account's id, for the portfolios linked to one. */
export const portfolioLinks = (accounts: Pick<Account, 'id' | 'type' | 'cashAccount'>[]) =>
  new Map(accounts.filter(a => a.type === 'brokerage' && a.cashAccount).map(a => [a.id, a.cashAccount!]))

const dayNum = (d: string) => Math.floor(Date.parse(`${d.slice(0, 10)}T00:00:00Z`) / 86_400_000)

/**
 * Each linked portfolio's events against its cash account: the movement there that is the same money (same currency
 * and amount, within 3 days, the closest; each for one event). → the cash movement's id → the portfolio's event.
 */
export function mirrors(ts: Txn[], links: Map<string, string>): Map<string, Txn> {
  const out = new Map<string, Txn>()
  if (!links.size) return out
  const cash = new Map<string, Txn[]>()
  for (const t of ts) {
    if (links.has(t.account)) continue
    const k = `${t.account}|${t.currency}|${t.amount}`
    cash.set(k, [...(cash.get(k) || []), t])
  }
  const events = ts.filter(t => links.has(t.account) && isInvestmentKind(t.kind)).sort((a, b) => a.bookingDate.localeCompare(b.bookingDate))
  for (const e of events) {
    let best: Txn | undefined
    let gap = 4
    for (const c of cash.get(`${links.get(e.account)}|${e.currency}|${e.amount}`) || []) {
      const g = Math.abs(dayNum(c.bookingDate) - dayNum(e.bookingDate))
      if (!out.has(c.id) && g < gap) [best, gap] = [c, g]
    }
    if (best) out.set(best.id, e)
  }
  return out
}

// ---- Returns ----
/**
 * Whether a portfolio's movements explain what it holds: every buy and sell says its security and units, and for each
 * security the units bought minus sold are the units held. Only then is a return worked out from them.
 */
export function flowsComplete(holdings: Pick<PortfolioHolding, 'isin' | 'quantity'>[], ts: Pick<Txn, 'kind' | 'isin' | 'quantity'>[]) {
  const trades = ts.filter(t => t.kind === 'buy' || t.kind === 'sell')
  if (!trades.length || trades.some(t => !t.isin || !t.quantity)) return false
  const net = new Map<string, number>()
  for (const t of trades) net.set(t.isin!, (net.get(t.isin!) || 0) + (t.kind === 'buy' ? 1 : -1) * Math.abs(t.quantity!))
  const held = new Map<string, number>()
  for (const h of holdings) held.set(h.isin, (held.get(h.isin) || 0) + h.quantity)
  for (const isin of new Set([...net.keys(), ...held.keys()])) {
    const a = net.get(isin) || 0, b = held.get(isin) || 0
    if (Math.abs(a - b) > Math.max(1e-6, Math.abs(b) * 1e-4)) return false
  }
  return true
}

/**
 * The yearly rate r at which the flows are worth nothing today (Σ amount·(1+r)^−years = 0: XIRR), by bisection.
 * Money put in is −, money taken out (and what's left, on its last day) +. null without a change of sign.
 */
export function xirr(flows: { date: string, amount: number }[]): number | null {
  if (flows.length < 2) return null
  const t0 = Math.min(...flows.map(f => dayNum(f.date)))
  const npv = (r: number) => flows.reduce((s, f) => s + f.amount / (1 + r) ** ((dayNum(f.date) - t0) / 365), 0)
  let lo = -0.9999, hi = 100
  let flo = npv(lo)
  if (!Number.isFinite(flo) || Math.sign(flo) === Math.sign(npv(hi))) return null
  for (let i = 0; i < 200; i++) {
    const mid = (lo + hi) / 2
    const f = npv(mid)
    if (Math.sign(f) === Math.sign(flo)) [lo, flo] = [mid, f]
    else hi = mid
  }
  return (lo + hi) / 2
}

/**
 * The money-weighted return of a portfolio's securities: its trades, dividends, coupons, fees and taxes (the movements
 * with an ISIN: interest on cash isn't the securities' doing) and what they're worth now. `annual` is the yearly rate;
 * `period`, what it made over the whole time (the one to show under a year). null when it can't be worked out.
 */
export function moneyWeighted(ts: Pick<Txn, 'kind' | 'isin' | 'amount' | 'currency' | 'bookingDate'>[], value: number, currency: string, today: string) {
  const flows = ts.filter(t => t.isin && isInvestmentKind(t.kind)).map(t => ({ date: t.bookingDate, amount: t.amount, currency: t.currency }))
  if (!flows.length || flows.some(f => f.currency !== currency)) return null
  const since = flows.reduce((d, f) => f.date < d ? f.date : d, today)
  const annual = xirr([...flows, { date: today, amount: value }])
  if (annual === null) return null
  const days = dayNum(today) - dayNum(since)
  return { annual, period: (1 + annual) ** (days / 365) - 1, since, days }
}

/**
 * What one position's movements add up to (Inversiones › a security): bought and sold, what it paid and cost, since
 * when, and its money-weighted return when they explain the units held. In the holding's currency: a movement in
 * another one isn't added up (`other` counts them).
 */
export function positionStats(h: Pick<PortfolioHolding, 'isin' | 'quantity' | 'value' | 'currency'>, ts: Pick<Txn, 'kind' | 'isin' | 'quantity' | 'amount' | 'currency' | 'bookingDate'>[], today: string) {
  const mine = ts.filter(t => t.isin === h.isin && isInvestmentKind(t.kind))
  const same = mine.filter(t => t.currency === h.currency)
  const total = (...kinds: TxnKind[]) => same.filter(t => kinds.includes(t.kind)).reduce((n, t) => n + t.amount, 0)
  return {
    bought: -total('buy'), sold: total('sell'), income: total('dividend', 'interest'), fees: -total('fee'), taxes: -total('tax'),
    first: mine.reduce<string | undefined>((d, t) => !d || t.bookingDate < d ? t.bookingDate : d, undefined),
    other: mine.length - same.length,
    mwr: flowsComplete([h], mine) ? moneyWeighted(mine, h.value, h.currency, today) : null
  }
}
export type PositionStats = ReturnType<typeof positionStats>

// ---- The page ----
type Snapshot = { account: string, date: string, balance: number }

/** The days with snapshots, each with what the accounts added up to that day (an account's last balance carried over). */
export function historyOf(snaps: Snapshot[], toEur: (minor: number, account: string) => number = m => m) {
  const byDate = new Map<string, Snapshot[]>()
  for (const s of snaps) byDate.set(s.date, [...(byDate.get(s.date) || []), s])
  const last = new Map<string, number>()
  return [...byDate.keys()].sort().map((date) => {
    for (const s of byDate.get(date)!) last.set(s.account, toEur(s.balance, s.account))
    return { date, value: [...last.values()].reduce((a, b) => a + b, 0) }
  })
}

const year = (today: string) => `${Number(today.slice(0, 4)) - 1}${today.slice(4, 10)}`

/**
 * Everything the Inversiones page shows, in euros (minor units): each portfolio's value, cost, gains, cash, income and
 * return, their total, what's held across them (allocation) and their value over time (snapshots). What's held is in
 * euros at today's `rates`, each movement at its own day's (`dayRates`, money.ts inEuros); a currency without a rate
 * is left out and listed in `missing`.
 */
export function investmentSummary(o: { accounts: Account[], holdings: PortfolioHolding[], ts: Txn[], snapshots: Snapshot[], rates: Record<string, number>, dayRates?: DayRates, today: string }) {
  const missing = new Set<string>()
  const eur = (minor: number, currency: string) => {
    const rate = currency === 'EUR' ? 1 : o.rates[currency]
    if (!rate) { missing.add(currency); return 0 }
    return rate === 1 ? minor : Math.round(fromMinor(minor, currency) * rate * 100)
  }
  const eurOn = (t: Txn) => {
    const v = inEuros(t, o.dayRates || {})
    if (v === undefined) missing.add(t.currency)
    return v ?? 0
  }
  const byId = new Map(o.accounts.map(a => [a.id, a]))
  const sum = <T>(xs: T[], f: (x: T) => number) => xs.reduce((n, x) => n + f(x), 0)
  const since = year(o.today)

  const portfolios = o.accounts.filter(a => a.type === 'brokerage' && !a.archived).map((a) => {
    // Unvested units are listed but not counted: not in the value, the cost, the gain or the allocation.
    const holdings = o.holdings.filter(h => h.account === a.id).map(h => ({ ...h, unvested: !vested(h, o.today), eur: eur(h.value, h.currency), costEur: h.avgCost == null ? null : eur(worth(h.quantity, h.avgCost), h.currency) }))
    const counted = holdings.filter(h => !h.unvested)
    const events = o.ts.filter(t => t.account === a.id && isInvestmentKind(t.kind))
    const total = (kind: TxnKind, from = '') => sum(events.filter(t => t.kind === kind && t.bookingDate >= from), eurOn)
    const value = sum(counted, h => h.eur)
    const priced = counted.filter(h => h.costEur !== null)
    const complete = flowsComplete(counted, events)
    const cash = a.cashAccount ? byId.get(a.cashAccount) : undefined
    const cashEur = cash && balancesOf(cash).length ? accountInEuros(cash, o.rates) : undefined
    cashEur?.missing.forEach(c => missing.add(c))
    return {
      id: a.id, name: a.customName || a.name, provider: a.provider, connection: a.connection, institution: a.institution, currency: a.currency,
      cashAccount: cash ? { id: cash.id, name: cash.customName || cash.name, balance: cashEur ? cashEur.eur : null } : null,
      value, unvested: sum(holdings, h => h.unvested ? h.eur : 0), cost: sum(priced, h => h.costEur!), gain: sum(priced, h => h.eur - h.costEur!), costKnown: priced.length === counted.length,
      dividends: total('dividend'), interest: total('interest'), fees: -total('fee'), taxes: -total('tax'),
      income12m: total('dividend', since) + total('interest', since),
      first: events.reduce<string | undefined>((d, t) => !d || t.bookingDate < d ? t.bookingDate : d, undefined),
      complete, mwr: complete ? moneyWeighted(events, sum(counted, h => h.value), a.currency, o.today) : null,
      // Unvested last.
      holdings: holdings.sort((x, y) => Number(x.unvested) - Number(y.unvested) || y.eur - x.eur), events: events.length, balanceAt: a.balanceAt
    }
  })

  // The same security in two portfolios is one slice.
  const value = sum(portfolios, p => p.value)
  const slices = new Map<string, { isin: string, name: string, eur: number }>()
  for (const h of portfolios.flatMap(p => p.holdings).filter(h => !h.unvested)) {
    const s = slices.get(h.isin) ?? slices.set(h.isin, { isin: h.isin, name: h.name, eur: 0 }).get(h.isin)!
    s.eur += h.eur
  }
  const allocation = [...slices.values()].sort((x, y) => y.eur - x.eur).map(s => ({ ...s, weight: value ? s.eur / value : 0 }))
  // A cash account two portfolios share counts once.
  const cashIds = new Map(portfolios.filter(p => p.cashAccount?.balance != null).map(p => [p.cashAccount!.id, p.cashAccount!.balance!]))
  const ids = new Set(portfolios.map(p => p.id))
  const allComplete = portfolios.length > 0 && portfolios.every(p => p.complete)
  const totals = {
    value, unvested: sum(portfolios, p => p.unvested), cash: sum([...cashIds.values()], b => b), cost: sum(portfolios, p => p.cost), gain: sum(portfolios, p => p.gain), costKnown: portfolios.every(p => p.costKnown),
    dividends: sum(portfolios, p => p.dividends), interest: sum(portfolios, p => p.interest), fees: sum(portfolios, p => p.fees), taxes: sum(portfolios, p => p.taxes),
    income12m: sum(portfolios, p => p.income12m),
    complete: allComplete,
    mwr: allComplete ? moneyWeighted(o.ts.filter(t => ids.has(t.account)).map(t => ({ ...t, amount: eurOn(t), currency: 'EUR' })), value, 'EUR', o.today) : null
  }
  const history = historyOf(o.snapshots.filter(s => ids.has(s.account)), (m, account) => eur(m, byId.get(account)?.currency || 'EUR'))
  return { portfolios, totals, allocation, history, missing: [...missing] }
}
export type InvestmentSummary = ReturnType<typeof investmentSummary>
