import { expect, test } from 'bun:test'
import type { Payslip } from '../shared/utils/payroll'
import { holding, holdingsByYear, lots, type Quote } from '../shared/utils/shares'
import { toQuote } from '../server/utils/market'

const slip = (year: number, month: number, items: Payslip['items']) => ({ id: `${year}-${month}`, year, month, items }) as unknown as Payslip
// Yahoo's bars start at the exchange's local midnight: New York's is 05:00 UTC in winter and 04:00 in summer.
const chart = (meta: object, times: string[], close: number[]) => ({ meta, timestamp: times.map(x => Date.parse(x) / 1000), indicators: { quote: [{ close }] } })
const NY = { exchangeTimezoneName: 'America/New_York' }

test('market: closes by the exchange\'s day, in euros at that day\'s rate; live price at today\'s', () => {
  const ibm = chart({ ...NY, symbol: 'IBM', longName: 'IBM Corp', currency: 'USD', regularMarketPrice: 300, regularMarketTime: 1797300000 },
    ['2026-01-01T05:00Z', '2026-02-01T05:00Z', '2026-06-01T04:00Z'], [200, null as any, 250])
  const usd = chart({ exchangeTimezoneName: 'Europe/London', currency: 'EUR', regularMarketPrice: 0.8 }, ['2026-01-01T00:00Z', '2026-05-31T23:00Z'], [0.9, 0.85])
  const q = toQuote(ibm, usd)
  expect(q).toMatchObject({ symbol: 'IBM', name: 'IBM Corp', currency: 'USD', price: 300, eur: 240, rate: 0.8 })
  expect(q.points.map(p => [p.date, p.close])).toEqual([['2026-01-01', 200], ['2026-06-01', 250]]) // a null close is skipped
  expect(q.points[0]!.eur).toBeCloseTo(180)
  expect(q.points[1]!.eur).toBeCloseTo(212.5)
  // Pence: 1 000 GBp = 10 GBP
  const lse = toQuote(chart({ symbol: 'X.L', currency: 'GBp', regularMarketPrice: 1000, regularMarketTime: 0 }, ['2026-01-01'], [1000]),
    chart({ currency: 'EUR', regularMarketPrice: 1.2 }, ['2026-01-01'], [1.1]))
  expect(lse.eur).toBeCloseTo(12)
  expect(lse.points[0]!.eur).toBeCloseTo(11)
})

test('shares: each ESPP deduction and RSU grant priced at its month, valued today', () => {
  const q: Quote = {
    symbol: 'IBM', name: '', exchange: '', currency: 'USD', price: 300, eur: 240, rate: 0.8, time: '',
    points: [{ date: '2025-01-01', close: 100, eur: 90 }, { date: '2025-06-01', close: 150, eur: 120 }, { date: '2026-08-01', close: 200, eur: 180 }]
  }
  const ps = [
    slip(2025, 1, [['Salario Base', 3000, 0], ['Deducción ESPP Fijo', 0, 90], ['Deducción ESPP Variable', 0, 90]]),
    slip(2025, 3, [['Salario Base', 3000, 0], ['Deducción ESPP Fijo', 0, 45]]), // no close that month: February's… the last before it
    slip(2026, 8, [['Acciones RSU (Especie)', 1800, 0], ['Total Especies', 0, 1800]]),
    slip(2024, 12, [['Deducción ESPP Fijo', 0, 10]]) // before the first price: no shares
  ]
  const ls = lots(ps, q)
  expect(ls.map(l => [l.year, l.month, l.kind, l.cost, l.shares])).toEqual([
    [2024, 12, 'espp', 10, NaN], [2025, 1, 'espp', 180, 2], [2025, 3, 'espp', 45, 0.5], [2026, 8, 'rsu', 1800, 10]
  ])
  const all = holding(ls)
  expect(all).toMatchObject({ espp: 235, rsu: 1800, shares: 12.5, value: 3000 })
  expect(all.gain).toBeCloseTo(3000 - 2025) // the unpriced lot stays out of value and gain
  expect(all.avg).toBeCloseTo((2 * 100 + 0.5 * 100 + 10 * 200) / 12.5)
  expect(holdingsByYear(ls).map(r => [r.year, r.espp, r.rsu])).toEqual([[2026, 0, 1800], [2025, 225, 0], [2024, 10, 0]])
  // No ticker yet: the costs, without shares
  expect(holding(lots(ps))).toMatchObject({ espp: 235, rsu: 1800, shares: 0, value: 0 })
})
