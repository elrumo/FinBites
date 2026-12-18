// The company's shares, from the payslips: ESPP bought with deductions and RSU received in kind. Each lot is
// priced at its payslip month's close and valued at today's price, both in euros at their own day's exchange
// rate (server/utils/market.ts), so the dollar's moves count too.
// ESPP lots are bought at the plan's discount when the user's memories have it (memories.ts esppDiscount).
// ponytail: the payslip month's close, not the exact purchase date (ESPP plans usually buy at the end of an offering
// period, at the lower of its first and last price); add it if the figures must match the broker's.
import { byPeriod, sum, tagOf, type Item, type Payslip } from './payroll'

export type PricePoint = { date: string, close: number, eur: number }
/** A symbol's live price and closes, in its currency and in euros. `rate` = euros for 1 unit of its currency now. */
export type Quote = { symbol: string, name: string, exchange: string, currency: string, price: number, eur: number, rate: number, time: string, points: PricePoint[] }
export type Lot = { year: number, month: number, kind: 'espp' | 'rsu', cost: number, market: number, price?: PricePoint, shares: number, value: number }

/**
 * One lot per payslip with ESPP deductions or RSU in kind. Without a price (no quote, or before it listed), shares and
 * value are NaN. `esppDiscount` (%): ESPP shares cost that much less than the close, so the same money buys more.
 * `market`: what the lot was worth at the market price when it came: the cost, and for ESPP the cost / (1 − discount)
 * (100 € at 15 % = 117,65 €). It needs no price, so it's there without a ticker too.
 */
export function lots(ps: Payslip[], q?: Quote | null, esppDiscount = 0): Lot[] {
  return [...ps].sort(byPeriod).flatMap((p) => {
    const month = `${p.year}-${String(p.month).padStart(2, '0')}`
    const price = q?.points.findLast(x => x.date.slice(0, 7) <= month)
    const lot = (kind: Lot['kind'], cost: number): Lot[] => {
      if (cost < 0.005) return []
      const paid = kind === 'espp' ? 1 - esppDiscount / 100 : 1 // of the market price
      const shares = price ? cost / (price.eur * paid) : NaN
      return [{ year: p.year, month: p.month, kind, cost, market: cost / paid, price, shares, value: shares * (q?.eur ?? NaN) }]
    }
    const { espp, rsu } = shareLines(p)
    return [...lot('espp', espp), ...lot('rsu', rsu)]
  })
}

const ESPP = /espp/i
const shares = (x: Item) => tagOf(x) === 'shares'
/**
 * A payslip's share lines: ESPP bought (a deduction of its own, not an earning given back as in-kind lines are), the
 * ESPP discount taxed as income in kind (an earning named ESPP, not a refund of what wasn't spent) and RSU received
 * (the other share earnings).
 */
export const shareLines = (p: Pick<Payslip, 'items'>) => ({
  espp: sum(p.items, x => !x[1] && shares(x) ? x[2] : 0),
  discount: sum(p.items, x => x[1] > 0 && ESPP.test(x[0]) && !/devol|reemb|refund/i.test(x[0]) ? x[1] : 0),
  rsu: sum(p.items, x => x[1] && !ESPP.test(x[0]) && shares(x) ? x[1] : 0)
})

export type Holding = ReturnType<typeof holding>

/**
 * Lots added up: ESPP put in (`espp`) and what it bought at the market price (`esppMarket`, the discount's worth on
 * top), RSU received, shares, the average price paid in the share's currency, value today and the gain.
 */
export function holding(ls: Lot[]) {
  const priced = ls.filter(l => l.price)
  const shares = sum(priced, l => l.shares)
  const value = sum(priced, l => l.value)
  const cost = sum(priced, l => l.cost)
  return {
    espp: sum(ls, l => l.kind === 'espp' ? l.cost : 0), esppMarket: sum(ls, l => l.kind === 'espp' ? l.market : 0), rsu: sum(ls, l => l.kind === 'rsu' ? l.cost : 0),
    shares, value, gain: value - cost, pct: cost ? (value - cost) / cost * 100 : 0,
    avg: shares ? sum(priced, l => l.cost / l.price!.eur * l.price!.close) / shares : 0
  }
}

/** A holding's figures at today's price, NaN without a quote (instead of 0: nothing priced), for the AI's cards and widgets. */
export const quoted = <H extends Holding>(h: H, q?: Quote | null): H => q ? h : { ...h, shares: NaN, value: NaN, gain: NaN, pct: NaN, avg: NaN }

/** One holding per year with lots, newest first. */
export const holdingsByYear = (ls: Lot[]) =>
  [...new Set(ls.map(l => l.year))].sort((a, b) => b - a).map(year => ({ year, ...holding(ls.filter(l => l.year === year)) }))
