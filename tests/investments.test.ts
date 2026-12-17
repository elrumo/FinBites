import { expect, test } from 'bun:test'
import { findCashAccount, flowsComplete, historyOf, investmentSummary, isIsin, mirrors, moneyWeighted, portfolioLinks, positionStats, unitPrice, units, xirr, type PortfolioHolding } from '../shared/utils/investments'
import type { Account, Txn } from '../shared/utils/money'

let n = 0
const tx = (x: Partial<Txn> & { bookingDate: string, amount: number, account: string }): Txn => ({
  id: `t${++n}`, externalId: `e${n}`, kind: 'payment', status: 'booked', currency: 'EUR', description: '', counterparty: '', tags: [], note: '', ...x
})
const acc = (x: Partial<Account> & { id: string }): Account => ({
  provider: 'manual', name: x.id, type: 'checking', currency: 'EUR', balance: null, inNetWorth: true, hidden: false, archived: false, ...x
})
const hold = (x: Partial<PortfolioHolding> & { isin: string, quantity: number, price: number }): PortfolioHolding => ({
  account: 'tr', name: x.isin, value: Math.round(x.quantity * x.price), currency: 'EUR', asOf: '2026-12-15', source: 'traderepublic', priceSource: 'provider', pricedAt: '2026-12-15T10:00:00Z', ...x
})

test('unitPrice and units: decimals as written, a unit price keeps 4 decimals past the cent', () => {
  expect(unitPrice('23.456789')).toBe(2345.6789)
  expect(unitPrice('1.234,5', 'EUR', ',')).toBe(123450)
  expect(unitPrice(101.1)).toBe(10110)
  expect(unitPrice('x')).toBeNaN()
  expect(units('0.123456789')).toBe(0.12345679)
  expect(units('12,5')).toBeNaN()
})

test('isIsin: the check digit', () => {
  expect(['US0378331005', 'IE00B4L5Y983', 'DE0007164600', 'ES0113900J37'].every(isIsin)).toBe(true)
  expect(isIsin('US0378331006')).toBe(false)
  expect(isIsin('us0378331005')).toBe(false)
  expect(isIsin('IE00B4L5Y98')).toBe(false)
})

test('findCashAccount: a portfolio goes with its institution\'s current account', () => {
  const accounts = [
    acc({ id: 'bbva', institution: { name: 'BBVA' } }),
    acc({ id: 'n26space', type: 'savings', institution: { name: 'N26' } }),
    acc({ id: 'n26', connection: 'c1', institution: { name: 'N26' } }),
    acc({ id: 'trcash', connection: 'c2', institution: { name: 'Trade Republic' } }),
    acc({ id: 'trold', archived: true, institution: { name: 'Trade Republic' } }),
    acc({ id: 'tr', type: 'brokerage', provider: 'traderepublic', institution: { name: 'Trade Republic' }, cashAccount: 'trcash' })
  ]
  expect(findCashAccount(accounts, 'n26')).toBe('n26')
  expect(findCashAccount(accounts, 'traderepublic')).toBe('trcash')
  expect(findCashAccount(accounts.filter(a => a.id !== 'trcash'), 'traderepublic')).toBeUndefined() // never the portfolio or an archived one
  expect(findCashAccount(accounts, 'degiro')).toBeUndefined()
  expect([...portfolioLinks(accounts)]).toEqual([['tr', 'trcash']])
})

test('mirrors: each portfolio event finds its cash movement once, the closest within 3 days', () => {
  const links = new Map([['tr', 'trcash']])
  const ts = [
    tx({ account: 'trcash', bookingDate: '2026-11-02', amount: -50000 }),
    tx({ account: 'trcash', bookingDate: '2026-11-05', amount: -50000 }),
    tx({ account: 'other', bookingDate: '2026-11-05', amount: -50000 }),
    tx({ account: 'trcash', bookingDate: '2026-11-20', amount: 1200 }),
    tx({ account: 'tr', bookingDate: '2026-11-05', amount: -50000, kind: 'buy', isin: 'IE00B4L5Y983', quantity: 5 }),
    tx({ account: 'tr', bookingDate: '2026-11-06', amount: -50000, kind: 'buy', isin: 'IE00B4L5Y983', quantity: 5 }),
    tx({ account: 'tr', bookingDate: '2026-11-15', amount: 1200, kind: 'dividend', isin: 'IE00B4L5Y983' })
  ]
  const m = mirrors(ts, links)
  expect(m.get(ts[1]!.id)).toBe(ts[4]) // same day
  expect(m.has(ts[0]!.id)).toBe(false) // the second buy's only candidate left is 4 days off
  expect(m.has(ts[2]!.id)).toBe(false) // another account
  expect(m.has(ts[3]!.id)).toBe(false) // 5 days off
})

test('flowsComplete and moneyWeighted: a return only when the movements explain the holdings', () => {
  const buys = [
    tx({ account: 'tr', bookingDate: '2025-01-02', amount: -100000, kind: 'buy', isin: 'IE00B4L5Y983', quantity: 10 }),
    tx({ account: 'tr', bookingDate: '2025-07-01', amount: -50000, kind: 'buy', isin: 'IE00B4L5Y983', quantity: 4.5 }),
    tx({ account: 'tr', bookingDate: '2025-10-01', amount: 30000, kind: 'sell', isin: 'IE00B4L5Y983', quantity: 2.5 }),
    tx({ account: 'tr', bookingDate: '2025-12-01', amount: 2000, kind: 'interest' }) // cash interest: not the securities'
  ]
  const held = [hold({ isin: 'IE00B4L5Y983', quantity: 12, price: 11000 })]
  expect(flowsComplete(held, buys)).toBe(true)
  expect(flowsComplete([hold({ isin: 'IE00B4L5Y983', quantity: 13, price: 11000 })], buys)).toBe(false) // a buy before the history
  expect(flowsComplete([...held, hold({ isin: 'US0378331005', quantity: 1, price: 20000 })], buys)).toBe(false)
  expect(flowsComplete(held, [...buys, tx({ account: 'tr', bookingDate: '2025-11-01', amount: -100, kind: 'buy', isin: 'IE00B4L5Y983' })])).toBe(false) // no units
  expect(flowsComplete([], [])).toBe(false)

  // 1000 € in, a year later 1100 €: 10 %.
  expect(xirr([{ date: '2025-01-01', amount: -100000 }, { date: '2026-01-01', amount: 110000 }])).toBeCloseTo(0.1, 6)
  expect(xirr([{ date: '2025-01-01', amount: 100000 }, { date: '2026-01-01', amount: 110000 }])).toBeNull()
  const r = moneyWeighted(buys, 132000, 'EUR', '2026-01-02')!
  expect(r.since).toBe('2025-01-02')
  expect(r.days).toBe(365)
  // 1500 € in, 300 € out, 1320 € now: about 8 % on the money's time invested.
  expect(r.annual).toBeGreaterThan(0.07)
  expect(r.annual).toBeLessThan(0.11)
  expect(moneyWeighted(buys.map(t => ({ ...t, currency: 'USD' })), 132000, 'EUR', '2026-01-02')).toBeNull()
})

test('positionStats: one security\'s movements added up, its return only when they explain its units', () => {
  const isin = 'IE00B4L5Y983'
  const ts = [
    tx({ account: 'tr', bookingDate: '2025-01-02', amount: -100000, kind: 'buy', isin, quantity: 10 }),
    tx({ account: 'tr', bookingDate: '2025-10-01', amount: 30000, kind: 'sell', isin, quantity: 2.5 }),
    tx({ account: 'tr', bookingDate: '2025-11-01', amount: 1200, kind: 'dividend', isin }),
    tx({ account: 'tr', bookingDate: '2025-11-01', amount: -100, kind: 'tax', isin }),
    tx({ account: 'tr', bookingDate: '2025-01-02', amount: -100, kind: 'fee', isin }),
    tx({ account: 'tr', bookingDate: '2025-06-01', amount: -500, kind: 'buy', isin: 'US0378331005', quantity: 1 }), // another security
    tx({ account: 'tr', bookingDate: '2025-12-01', amount: 900, kind: 'dividend', isin, currency: 'USD' }) // another currency
  ]
  const s = positionStats(hold({ isin, quantity: 7.5, price: 11000 }), ts, '2026-01-02')
  expect(s).toMatchObject({ bought: 100000, sold: 30000, income: 1200, fees: 100, taxes: 100, first: '2025-01-02', other: 1 })
  expect(s.mwr).toBeNull() // a dividend in dollars: no return
  const eur = ts.slice(0, -1)
  expect(positionStats(hold({ isin, quantity: 7.5, price: 11000 }), eur, '2026-01-02').mwr!.annual).toBeGreaterThan(0)
  expect(positionStats(hold({ isin, quantity: 9, price: 11000 }), eur, '2026-01-02').mwr).toBeNull() // units bought before the history
})

test('investmentSummary: value, cost, gains, income and cash in euros; history from snapshots; a cash account once', () => {
  const accounts = [
    acc({ id: 'trcash', balance: 25000, institution: { name: 'Trade Republic' } }),
    acc({ id: 'tr', type: 'brokerage', provider: 'traderepublic', cashAccount: 'trcash' }),
    acc({ id: 'n26inv', type: 'brokerage', provider: 'n26' }),
    acc({ id: 'old', type: 'brokerage', archived: true })
  ]
  const holdings = [
    hold({ isin: 'IE00B4L5Y983', quantity: 10, price: 11000, avgCost: 10000 }),
    hold({ account: 'n26inv', isin: 'IE00B4L5Y983', quantity: 1, price: 11000, avgCost: 9000, source: 'n26', priceSource: 'statement' }),
    hold({ account: 'n26inv', isin: 'US0378331005', quantity: 2, price: 20000, currency: 'USD' }),
    hold({ account: 'n26inv', isin: 'JP3633400001', quantity: 1, price: 5000, currency: 'JPY' })
  ]
  const ts = [
    tx({ account: 'tr', bookingDate: '2026-01-10', amount: -100000, kind: 'buy', isin: 'IE00B4L5Y983', quantity: 10 }),
    tx({ account: 'tr', bookingDate: '2026-06-10', amount: 1500, kind: 'dividend', isin: 'IE00B4L5Y983' }),
    tx({ account: 'tr', bookingDate: '2025-06-10', amount: 900, kind: 'dividend', isin: 'IE00B4L5Y983' }),
    tx({ account: 'tr', bookingDate: '2026-12-01', amount: 300, kind: 'interest' }),
    tx({ account: 'tr', bookingDate: '2026-12-01', amount: -100, kind: 'fee' }),
    tx({ account: 'trcash', bookingDate: '2026-12-01', amount: -9999 })
  ]
  const snapshots = [
    { account: 'tr', date: '2026-12-01', balance: 100000 },
    { account: 'n26inv', date: '2026-12-02', balance: 50000 },
    { account: 'tr', date: '2026-12-03', balance: 110000 }
  ]
  const s = investmentSummary({ accounts, holdings, ts, snapshots, rates: { USD: 0.9 }, today: '2026-12-16' })
  expect(s.portfolios.map(p => p.id)).toEqual(['tr', 'n26inv'])
  const [tr, n26] = s.portfolios
  expect(tr).toMatchObject({ value: 110000, cost: 100000, gain: 10000, costKnown: true, dividends: 2400, interest: 300, fees: 100, income12m: 1800, first: '2025-06-10', complete: true, cashAccount: { id: 'trcash', balance: 25000 } })
  expect(tr!.mwr!.annual).toBeGreaterThan(0)
  expect(n26).toMatchObject({ value: 11000 + 36000, cost: 9000, gain: 2000, costKnown: false, complete: false, mwr: null, cashAccount: null })
  expect(s.totals).toMatchObject({ value: 157000, cash: 25000, gain: 12000, complete: false, mwr: null })
  expect(s.missing).toEqual(['JPY'])
  expect(s.allocation.map(a => [a.isin, a.eur])).toEqual([['IE00B4L5Y983', 121000], ['US0378331005', 36000], ['JP3633400001', 0]])
  expect(s.history).toEqual([{ date: '2026-12-01', value: 100000 }, { date: '2026-12-02', value: 150000 }, { date: '2026-12-03', value: 160000 }])
  expect(historyOf([])).toEqual([])
})

test('investmentSummary: a movement in dollars at its own day\'s rate, what is held at today\'s; multi-currency cash', () => {
  const accounts = [
    acc({ id: 'pp', currency: 'XXX', balance: null, balances: [{ currency: 'EUR', amount: 1000 }, { currency: 'USD', amount: 1000 }] }),
    acc({ id: 'ib', type: 'brokerage', cashAccount: 'pp' })
  ]
  const holdings = [hold({ account: 'ib', isin: 'US0378331005', quantity: 1, price: 20000, currency: 'USD' })]
  const ts = [
    tx({ account: 'ib', bookingDate: '2026-03-02', amount: 1000, currency: 'USD', kind: 'dividend', isin: 'US0378331005' }),
    tx({ account: 'ib', bookingDate: '2026-04-01', amount: 500, currency: 'GBP', kind: 'dividend', isin: 'US0378331005' })
  ]
  const dayRates = { USD: [['2026-02-27', 0.8], ['2026-03-05', 0.85]] as [string, number][] }
  const s = investmentSummary({ accounts, holdings, ts, snapshots: [], rates: { USD: 0.9 }, dayRates, today: '2026-12-16' })
  // $10 on 2 March at Friday's 0.80 (not today's 0.90); the pounds have no rate: left out and said.
  expect(s.portfolios[0]).toMatchObject({ value: 18000, dividends: 800, cashAccount: { id: 'pp', balance: 1000 + 900 } })
  expect(s.missing).toEqual(['GBP'])
})

test('investmentSummary: unvested units are listed, last, but not counted until the day they vest', () => {
  const accounts = [acc({ id: 'ms', type: 'brokerage' })]
  const holdings = [
    hold({ account: 'ms', isin: 'IBM', quantity: 4, price: 10000, avgCost: 8000, currency: 'USD', source: 'manual', vests: '2027-03-01' }),
    hold({ account: 'ms', isin: 'IBM', quantity: 10, price: 10000, avgCost: 8000, currency: 'USD', source: 'manual' }),
    hold({ account: 'ms', isin: 'IBM', quantity: 1, price: 10000, currency: 'USD', source: 'manual', vests: '2026-12-15' })
  ]
  const at = (today: string) => investmentSummary({ accounts, holdings, ts: [], snapshots: [], rates: { USD: 0.9 }, today })
  const s = at('2026-12-17')
  const p = s.portfolios[0]!
  expect(p.value).toBe(99000) // 11 vested × 100 $ × 0,9
  expect(p.unvested).toBe(36000)
  expect(s.totals.unvested).toBe(36000)
  expect(p.cost).toBe(72000) // only the vested lot with a cost
  expect(p.costKnown).toBe(false) // the one that vested on the 15th has none
  expect(p.holdings.map(h => h.unvested)).toEqual([false, false, true])
  expect(s.allocation).toEqual([{ isin: 'IBM', name: 'IBM', eur: 99000, weight: 1 }])
  expect(at('2027-03-01').portfolios[0]!.value).toBe(135000) // on the day, they count
})
