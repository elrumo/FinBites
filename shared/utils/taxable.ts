// Renta › Lo que dicen tus cuentas: what the year's movements add to the return, from what the app holds
// (server/utils/renta.ts rentaMovesFor). Pure, so the server and the tests work the same figures out. In euros.
//
// - A sale's gain is what it brought in minus what the units sold cost, the oldest units first (FIFO, art. 37.2
//   LIRPF), across every account and year. A loss with the same security bought within two months either side is put
//   off (art. 33.5.f), as much of it as units were bought again.
// - The company's shares from the payslips (slipLots) are acquisitions too: an ESPP purchase at what the payslips
//   deducted plus the discount they taxed as income in kind, an RSU vest at the value they taxed. A lot is the security
//   its link says (TaxProfile.links), else companySecurity's guess. A buy of that security within 45 days in a
//   portfolio is the same shares: it gets the taxed part added to its cost instead of counting twice.
// - Dividends and interest go to the savings base; tax withheld on securities abroad, to the double-taxation deduction.
// - The AI's finds in the bank movements (TaxProfile.found): a sale a stock plan paid into the bank is a sale too, its
//   units from that day's close, once it's linked to a security.
// ponytail: a loss put off by the two-month rule isn't carried to the sale of the shares bought again; nor are losses
// carried from earlier years (art. 49). The wizard and the user add those.

import { inEuros, type Account, type DayRates, type Txn } from './money'
import { mirrors, portfolioLinks, type PortfolioHolding } from './investments'
import { payeeOf } from './analysis'
import { byPeriod, round, sum, type Payslip } from './payroll'
import { shareLines, type PricePoint } from './shares'
import { SECURITY, type TaxProfile } from './renta'

/** A lot of the company's shares from the payslips: an ESPP purchase or an RSU vest, linked by `key`. */
export type SlipLot = { key: string, date: string, kind: 'espp' | 'rsu', paid: number, inKind: number, months: string[] }

const ym = (p: Pick<Payslip, 'year' | 'month'>) => `${p.year}-${String(p.month).padStart(2, '0')}`
const monthEnd = (m: string) => new Date(Date.UTC(Number(m.slice(0, 4)), Number(m.slice(5, 7)), 0)).toISOString().slice(0, 10)
const days = (d: string) => Date.parse(`${d.slice(0, 10)}T00:00:00Z`) / 86_400_000
/** The day `n` months from `d`, the month's last if it's shorter. */
function addMonths(d: string, n: number) {
  const [y, m, day] = d.split('-').map(Number) as [number, number, number]
  const last = new Date(Date.UTC(y, m + n, 0)).getUTCDate()
  return new Date(Date.UTC(y, m - 1 + n, Math.min(day, last))).toISOString().slice(0, 10)
}

/**
 * The payslips' share lots, oldest first. ESPP: what the payslips deducted gathers until the one that taxes the
 * discount as income in kind (the purchase); payslips that never tax it make one lot a month. What's gathered after
 * the last purchase isn't shares yet. RSU: one lot per payslip that taxes some.
 */
export function slipLots(ps: Payslip[]): SlipLot[] {
  const lines = [...ps].sort(byPeriod).map(p => ({ m: ym(p), ...shareLines(p) }))
  const taxed = lines.some(l => l.discount > 0.005)
  const out: SlipLot[] = []
  const add = (l: SlipLot) => {
    const same = out.find(x => x.key === l.key) // two payslips in one month (an extra one)
    if (same) Object.assign(same, { paid: round(same.paid + l.paid), inKind: round(same.inKind + l.inKind), months: [...new Set([...same.months, ...l.months])] })
    else out.push(l)
  }
  let open = { paid: 0, months: [] as string[] }
  for (const l of lines) {
    if (l.espp > 0.005 || l.discount > 0.005) {
      open = { paid: open.paid + l.espp, months: [...open.months, l.m] }
      if (!taxed || l.discount > 0.005) {
        add({ key: `${l.m}:espp`, date: monthEnd(l.m), kind: 'espp', paid: round(open.paid), inKind: round(l.discount), months: open.months })
        open = { paid: 0, months: [] }
      }
    }
    if (l.rsu > 0.005) add({ key: `${l.m}:rsu`, date: monthEnd(l.m), kind: 'rsu', paid: 0, inKind: round(l.rsu), months: [l.m] })
  }
  return out
}

type Held = Pick<PortfolioHolding, 'isin' | 'symbol' | 'source' | 'vests' | 'name'>

/**
 * The security the payslips' shares are when no link says: the holding with the company's ticker (Resumen › Tus
 * acciones), else the only one from a stock plan (typed by hand, or with units to vest), else the ticker itself
 * (shares in no account the app reads). undefined: nothing to go by.
 */
export function companySecurity(holdings: Held[], ticker?: string) {
  const t = ticker?.trim().toUpperCase()
  const isins = (f: (h: Held) => boolean) => [...new Set(holdings.filter(f).map(h => h.isin))]
  const mine = t ? isins(h => h.isin === t || h.symbol?.toUpperCase() === t) : []
  if (mine.length) return mine[0]
  const plans = isins(h => h.source === 'manual' || !!h.vests)
  if (plans.length === 1) return plans[0]
  return t && SECURITY.test(t) ? t : undefined
}

const linksOf = (profiles: TaxProfile[]) => new Map(profiles.flatMap(p => Object.entries(p.links ?? {})))

/** The securities whose closes taxableYear needs: those payslip lots or bank sales are linked to. */
export const pricedSecurities = (lots: SlipLot[], profiles: TaxProfile[], company?: string) => {
  const links = linksOf(profiles)
  return [...new Set([...lots.map(l => links.get(l.key) ?? company), ...profiles.flatMap(p => p.found ?? []).filter(f => f.sale).map(f => f.security)])]
    .filter((s): s is string => !!s)
}

/** Why a sale's figures aren't sure: no security linked, no close to count its units, no cost known, the broker's average price used, no exchange rate. */
export type SaleWarning = 'noSecurity' | 'noPrice' | 'noCost' | 'avgCost' | 'noRate'
type Acq = { kind: 'buy' | 'espp' | 'rsu', date: string, units: number, cost: number, left: number }
export type TaxSale = {
  /** The portfolio's sell, or the first of the bank movements the AI found (all in `ids`). */
  id: string
  ids?: string[]
  date: string
  security?: string
  name: string
  units: number
  proceeds: number
  /** NaN when not known (then gain too). */
  cost: number
  gain: number
  /** The loss put off by the two-month rule (art. 33.5.f), ≥ 0. */
  deferred: number
  /** Where the units sold came from, oldest first; `avg`: the broker's average price, for units bought before what the app has. */
  from: { kind: Acq['kind'] | 'avg', date: string, units: number, cost: number }[]
  /** Units from the day's close: money a sale paid into the bank. */
  estimated?: true
  warn: SaleWarning[]
}

/**
 * The year's sales (with their gains), dividends, interest and tax withheld abroad, the AI's finds with their
 * movements, and every payslip share lot with the security it counts as.
 */
export function taxableYear(o: {
  year: number
  ts: Txn[]
  accounts: Pick<Account, 'id' | 'type' | 'cashAccount'>[]
  holdings: (Held & Pick<PortfolioHolding, 'avgCost' | 'currency'>)[]
  lots: SlipLot[]
  profiles: TaxProfile[]
  company?: string
  /** The ESPP plan's discount (%): what each euro bought, for payslips that don't tax it. */
  discount?: number
  /** Each linked security's closes, in euros (Quote.points). */
  prices: Record<string, PricePoint[]>
  rates: DayRates
}) {
  const inYear = (d: string) => d.startsWith(`${o.year}-`)
  const brokerage = new Set(o.accounts.filter(a => a.type === 'brokerage').map(a => a.id))
  const cash = mirrors(o.ts, portfolioLinks(o.accounts)) // a portfolio event's cash side: counted as the portfolio's
  const eur = (t: Pick<Txn, 'amount' | 'currency' | 'original' | 'bookingDate'>) => (inEuros(t, o.rates) ?? NaN) / 100
  const byId = new Map(o.ts.map(t => [t.id, t]))
  const links = linksOf(o.profiles)
  const priceOn = (sec: string, d: string) => o.prices[sec]?.findLast(p => p.date.slice(0, 10) <= d)?.eur
  const nameOf = (sec: string) => o.holdings.find(h => h.isin === sec)?.name || sec

  const lots = o.lots.map((l) => {
    const security = links.get(l.key) ?? o.company
    const price = security ? priceOn(security, l.date) : undefined
    // Untaxed, the discount still bought more shares; the cost is what was paid.
    const paid = l.kind === 'espp' && !l.inKind ? 1 - (o.discount ?? 0) / 100 : 1
    return { ...l, security, linked: links.has(l.key), cost: round(l.paid + l.inKind), units: price ? (l.paid + l.inKind) / (price * paid) : NaN, buy: undefined as string | undefined }
  })
  const found = o.profiles.flatMap(p => p.found ?? [])
  const trades = o.ts.filter(t => brokerage.has(t.account) && (t.kind === 'buy' || t.kind === 'sell'))

  const sales: TaxSale[] = []
  const securities = new Set([...lots.map(l => l.security), ...trades.map(t => t.isin), ...found.filter(f => f.sale).map(f => f.security)].filter((s): s is string => !!s))
  for (const sec of securities) {
    const buys = trades.filter(t => t.kind === 'buy' && t.isin === sec && t.quantity).map(t => ({ id: t.id, kind: 'buy' as const, date: t.bookingDate, units: Math.abs(t.quantity!), cost: -eur(t), left: Math.abs(t.quantity!) }))
    const acqs: Acq[] = [...buys]
    for (const l of lots.filter(l => l.security === sec)) {
      const gap = (b: Acq) => Math.abs(days(b.date) - days(l.date))
      const buy = buys.filter(b => gap(b) <= 45).sort((a, b) => gap(a) - gap(b))[0]
      if (buy) {
        // The same shares: the payslip's taxed part is their cost too (an RSU's whole value, if the broker put less).
        buy.cost = l.kind === 'espp' ? buy.cost + l.inKind : Math.max(buy.cost, l.inKind)
        l.buy = buy.id
      } else if (l.units > 0) acqs.push({ kind: l.kind, date: l.date, units: l.units, cost: l.cost, left: l.units })
    }
    acqs.sort((a, b) => a.date.localeCompare(b.date))

    const disposals = [
      ...trades.filter(t => t.kind === 'sell' && t.isin === sec).map(t => ({ id: t.id, ids: undefined, date: t.bookingDate, units: Math.abs(t.quantity ?? NaN), proceeds: eur(t), estimated: false })),
      ...found.filter(f => f.sale && f.security === sec).map((f) => {
        const ts = f.ids.map(i => byId.get(i)).filter((t): t is Txn => !!t && !cash.has(t.id))
        const date = ts.reduce((d, t) => t.bookingDate < d ? t.bookingDate : d, ts[0]?.bookingDate ?? '9999')
        const proceeds = sum(ts, eur)
        const price = priceOn(sec, date)
        return { id: f.ids[0]!, ids: f.ids, date, units: price ? proceeds / price : NaN, proceeds, estimated: true }
      }).filter(d => d.date !== '9999')
    ].sort((a, b) => a.date.localeCompare(b.date))

    for (const d of disposals) {
      const warn: SaleWarning[] = []
      const from: TaxSale['from'] = []
      let need = d.units
      let cost = 0
      for (const a of acqs) {
        if (!(need > 1e-9)) break
        if (a.left <= 1e-9 || a.date > d.date) continue
        const take = Math.min(a.left, need)
        const c = take * a.cost / a.units
        cost += c
        a.left -= take
        need -= take
        from.push({ kind: a.kind, date: a.date, units: take, cost: round(c) })
      }
      if (Number.isNaN(d.units)) {
        cost = NaN
        warn.push(d.estimated ? 'noPrice' : 'noCost')
      } else if (need > 1e-6) {
        const got = d.units - need
        // Units worked out from closes are near, not exact: a little short is the same lots.
        if (got > 0 && need <= d.units * 0.02) cost *= d.units / got
        else {
          const h = o.holdings.find(h => h.isin === sec && h.avgCost != null)
          const avg = h ? eur({ amount: need * h.avgCost!, currency: h.currency, bookingDate: d.date }) : NaN
          if (Number.isFinite(avg)) {
            cost += avg
            from.push({ kind: 'avg', date: d.date, units: need, cost: round(avg) })
            warn.push('avgCost')
          } else {
            cost = NaN
            warn.push('noCost')
          }
        }
      }
      if (Number.isNaN(d.proceeds)) warn.push('noRate')
      const gain = d.proceeds - cost
      // Units of it bought within two months either side and still held put off that much of the loss.
      let deferred = 0
      if (gain < 0) {
        const lo = addMonths(d.date, -2), hi = addMonths(d.date, 2)
        const again = sum(acqs.filter(a => a.date >= lo && a.date <= hi), a => a.date > d.date ? a.units : a.left)
        deferred = -gain * Math.min(1, again / d.units)
      }
      if (inYear(d.date)) {
        sales.push({
          id: d.id, ...(d.ids && { ids: d.ids }), date: d.date, security: sec, name: nameOf(sec), units: d.units, proceeds: round(d.proceeds),
          cost: round(cost), gain: round(gain), deferred: round(deferred), from, ...(d.estimated && { estimated: true as const }), warn
        })
      }
    }
  }
  // What can't be worked out is still shown: sells of no known security, bank sales not linked to one.
  for (const t of trades.filter(t => t.kind === 'sell' && !t.isin && inYear(t.bookingDate))) {
    sales.push({ id: t.id, date: t.bookingDate, name: t.description || payeeOf(t), units: Math.abs(t.quantity ?? NaN), proceeds: round(eur(t)), cost: NaN, gain: NaN, deferred: 0, from: [], warn: ['noCost'] })
  }
  for (const f of found.filter(f => f.sale && !f.security)) {
    const ts = f.ids.map(i => byId.get(i)).filter((t): t is Txn => !!t)
    const date = ts.reduce((d, t) => t.bookingDate < d ? t.bookingDate : d, ts[0]?.bookingDate ?? '')
    if (inYear(date)) sales.push({ id: f.ids[0]!, ids: f.ids, date, name: f.label, units: NaN, proceeds: round(sum(ts, eur)), cost: NaN, gain: NaN, deferred: 0, from: [], estimated: true, warn: ['noSecurity'] })
  }
  sales.sort((a, b) => a.date.localeCompare(b.date))

  const own = o.ts.filter(t => inYear(t.bookingDate) && !cash.has(t.id))
  const kind = (k: Txn['kind']) => own.filter(t => t.kind === k)
  const taxes = kind('tax').filter(t => brokerage.has(t.account))
  const known = sales.filter(s => Number.isFinite(s.gain))
  const move = (t: Txn) => ({ id: t.id, date: t.bookingDate, payee: payeeOf(t), amount: round(eur(t)) })
  const yearFound = o.profiles.find(p => p.year === o.year)?.found ?? []

  return {
    year: o.year,
    sales,
    gains: {
      won: round(sum(known, s => Math.max(0, s.gain))),
      lost: round(sum(known, s => Math.min(0, s.gain))),
      deferred: round(sum(known, s => s.deferred)),
      net: round(sum(known, s => s.gain + s.deferred)),
      unknown: sales.length - known.length
    },
    income: {
      dividends: round(sum(kind('dividend'), eur)),
      interest: round(sum(kind('interest'), eur)),
      withheld: round(Math.max(0, -sum(taxes, eur))),
      txns: [...kind('dividend'), ...kind('interest'), ...taxes].sort((a, b) => b.bookingDate.localeCompare(a.bookingDate)).map(move)
    },
    found: yearFound.map(f => ({ ...f, txns: f.ids.map(i => byId.get(i)).filter((t): t is Txn => !!t).map(move) })),
    lots: lots.map(({ buy, ...l }) => ({ ...l, ...(buy && { buy }), units: Math.round(l.units * 1e4) / 1e4 })).reverse(),
    company: o.company,
    /** What a lot or a bank sale can be linked to: each security held, and the company's ticker if none is it. */
    securities: [...new Map([
      ...o.holdings.map(h => [h.isin, { id: h.isin, name: h.name }] as const),
      ...(o.company ? [[o.company, { id: o.company, name: nameOf(o.company) }] as const] : [])
    ]).values()]
  }
}
export type TaxMoves = ReturnType<typeof taxableYear>
