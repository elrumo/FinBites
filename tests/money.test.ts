import { expect, test } from 'bun:test'
import { applyTxnEdit, cleanTxnEdit, fmtMoney, inEuros, nextCharge, inOut, inOutEuros, typedAmount, mergeTransactions, netWorth, rateOn, toMinor, keyRows, type Account, type Incoming, type Txn } from '../shared/utils/money'

test('toMinor: decimals as written, never through a float', () => {
  expect(toMinor('1234.56')).toBe(123456)
  expect(toMinor('-0.1')).toBe(-10)
  expect(toMinor('0.29')).toBe(29) // 0.29 * 100 = 28.999… as a float
  expect(toMinor('1.234,56', 'EUR', ',')).toBe(123456)
  expect(toMinor('1,234.56', 'EUR', '.')).toBe(123456)
  expect(toMinor('-12,5', 'EUR', ',')).toBe(-1250)
  expect(toMinor('12,00-', 'EUR', ',')).toBe(-1200)
  expect(toMinor('(3.50)')).toBe(-350)
  expect(toMinor('+7')).toBe(700)
  expect(toMinor('1 234,56 €', 'EUR', ',')).toBe(123456)
  expect(toMinor('10.005')).toBe(1001) // half away from zero
  expect(toMinor('-10.005')).toBe(-1001)
  expect(toMinor('1500', 'JPY')).toBe(1500)
  expect(toMinor(19.99)).toBe(1999)
  expect(toMinor('0')).toBe(0)
  expect(toMinor('abc')).toBeNaN()
  expect(toMinor('')).toBeNaN()
  expect(toMinor('1.2.3')).toBeNaN()
  expect([typedAmount('12,5'), typedAmount('12.50'), typedAmount('1.234'), typedAmount('1.234,56'), typedAmount('-3')]).toEqual([1250, 1250, 123400, 123456, -300])
})

test('fmtMoney: Spanish format, any currency', () => {
  expect(fmtMoney(123456)).toBe('1234,56\u00a0€') // es-ES leaves 4-digit amounts unseparated
  expect(fmtMoney(-1234567)).toBe('-12.345,67\u00a0€')
  expect(fmtMoney(500, 'EUR', true)).toBe('+5,00\u00a0€')
  expect(fmtMoney(1999, 'USD')).toBe('19,99\u00a0US$')
})

const t = (x: Partial<Incoming> & { bookingDate: string, amount: number }): Incoming => ({
  externalId: '', kind: 'payment', status: 'booked', currency: 'EUR', description: 'Compra', counterparty: '', ...x
})
const stored = (x: Partial<Txn> & { id: string, externalId: string, bookingDate: string, amount: number }): Txn => ({
  account: 'a1', kind: 'payment', status: 'booked', currency: 'EUR', description: 'Compra', counterparty: '', tags: [], note: '', ...x
})

test('keyRows: the same statement keys the same; equal rows on a day are numbered', () => {
  const rows = [t({ bookingDate: '2026-03-01', amount: -150, description: 'Café Bar Pepe' }), t({ bookingDate: '2026-03-01', amount: -150, description: 'CAFÉ  bar pepe' }), t({ bookingDate: '2026-03-02', amount: -150, description: 'Café Bar Pepe' })]
  const a = keyRows(rows).map(r => r.externalId)
  expect(new Set(a).size).toBe(3)
  expect(keyRows(rows).map(r => r.externalId)).toEqual(a)
  expect(a[0]!.endsWith('|1')).toBe(true)
  expect(a[1]!.endsWith('|2')).toBe(true)
  expect(keyRows([t({ externalId: 'tx-9', bookingDate: '2026-03-01', amount: 1 })])[0]!.externalId).toBe('tx-9')
})

test('mergeTransactions: importing the same again changes nothing', () => {
  const rows = keyRows([t({ bookingDate: '2026-03-01', amount: -150 }), t({ bookingDate: '2026-03-02', amount: 2000 })])
  const first = mergeTransactions([], rows, '2026-03-01')
  expect(first.insert).toHaveLength(2)
  const saved = first.insert.map((r, i) => stored({ ...r, id: `s${i}` }))
  expect(mergeTransactions(saved, rows, '2026-03-01')).toEqual({ insert: [], update: [], remove: [] })
})

test('mergeTransactions: a provider change updates its fields and keeps the user\'s', () => {
  const old = stored({ id: 's1', externalId: 'e1', bookingDate: '2026-03-01', amount: -150, category: 'ocio', categorySource: 'user', note: 'cine' })
  const { update } = mergeTransactions([old], [t({ externalId: 'e1', bookingDate: '2026-03-01', amount: -150, description: 'Cines Yelmo' })], '2026-03-01')
  expect(update).toEqual([{ id: 's1', patch: { description: 'Cines Yelmo' } }])
})

test('mergeTransactions: booked history is never removed, even when the provider sends less', () => {
  const old = [stored({ id: 's1', externalId: 'e1', bookingDate: '2026-03-01', amount: -150 }), stored({ id: 's2', externalId: 'e2', bookingDate: '2026-03-05', amount: -99 })]
  expect(mergeTransactions(old, [t({ externalId: 'e3', bookingDate: '2026-03-06', amount: -1 })], '2026-03-01').remove).toEqual([])
  expect(mergeTransactions(old, [], '2026-03-01').remove).toEqual([])
})

test('mergeTransactions: pending → booked replaces it and keeps what the user said', () => {
  const pending = stored({ id: 'p1', externalId: 'pend-1', status: 'pending', bookingDate: '2026-03-10', amount: -4599, category: 'compras', categorySource: 'user', note: 'zapatillas', tags: ['regalo'] })
  const other = stored({ id: 'p2', externalId: 'pend-2', status: 'pending', bookingDate: '2026-03-10', amount: -100 })
  const booked = t({ externalId: 'book-1', bookingDate: '2026-03-12', amount: -4599 })
  const stillPending = t({ externalId: 'pend-2', status: 'pending', bookingDate: '2026-03-10', amount: -100 })
  const { insert, remove } = mergeTransactions([pending, other], [booked, stillPending], '2026-03-01')
  expect(remove).toEqual(['p1'])
  expect(insert).toEqual([{ ...booked, category: 'compras', categorySource: 'user', note: 'zapatillas', tags: ['regalo'] }])
  // Pending before the window aren't touched: the provider wasn't asked about them.
  expect(mergeTransactions([{ ...pending, bookingDate: '2026-02-01' }], [booked], '2026-03-01').remove).toEqual([])
})

test('inOut and netWorth: per currency, liabilities negative, no rate no guess', () => {
  expect(inOut([{ amount: 100, currency: 'EUR' }, { amount: -40, currency: 'EUR' }, { amount: -5, currency: 'USD' }])).toEqual({ EUR: { in: 100, out: -40 }, USD: { in: 0, out: -5 } })
  const acc = (x: Partial<Account>): Account => ({ id: '', provider: 'manual', name: '', type: 'checking', currency: 'EUR', balance: 0, inNetWorth: true, hidden: false, archived: false, ...x })
  const nw = netWorth([acc({ balance: 100000 }), acc({ type: 'card', balance: -25050 }), acc({ currency: 'USD', balance: 10000 }), acc({ currency: 'GBP', balance: 500 }), acc({ balance: 999, inNetWorth: false }), acc({ balance: 999, archived: true })], { USD: 0.9 })
  expect(nw).toEqual({ total: 83950, assets: 109000, debts: -25050, missing: ['GBP'] })
  // A multi-currency account (PayPal): each currency at its rate; one with none is left out, the rest still count.
  const pp = acc({ currency: 'XXX', balance: null, balances: [{ currency: 'GBP', amount: 10000 }, { currency: 'USD', amount: 1000 }, { currency: 'CHF', amount: 500 }] })
  expect(netWorth([pp], { GBP: 1.2, USD: 0.9 })).toEqual({ total: 12900, assets: 12900, debts: 0, missing: ['CHF'] })
})

test('inEuros: each movement at its own day\'s rate, or the euros the bank says it cost', () => {
  const rates = { GBP: [['2026-12-04', 1.15], ['2026-12-07', 1.2]] as [string, number][] }
  expect(rateOn(rates, 'GBP', '2026-12-06')).toBe(1.15) // the weekend takes Friday's
  expect(rateOn(rates, 'GBP', '2026-12-10')).toBe(1.2)
  expect(rateOn(rates, 'GBP', '2026-12-01')).toBeUndefined() // before the series: no guess
  const m = (x: Partial<Txn>) => ({ amount: -3960, currency: 'GBP', bookingDate: '2026-12-10', ...x })
  expect(inEuros(m({}), rates)).toBe(-4752)
  expect(inEuros(m({ original: { amount: -4600, currency: 'EUR' } }), rates)).toBe(-4600)
  expect(inEuros(m({ currency: 'USD' }), rates)).toBeUndefined()
  expect(inOutEuros([m({}), m({ amount: 2000, bookingDate: '2026-12-05' }), m({ currency: 'EUR', amount: 650 }), m({ currency: 'USD' })], rates))
    .toEqual({ in: 2300 + 650, out: -4752, converted: ['GBP'], missing: ['USD'] })
})

test('nextCharge: what a card owes, on the day of the month it was paid last, from that account', () => {
  const card = { type: 'card' as const, balance: -37200, currency: 'EUR', repay: { from: 'bbva', last: '2026-10-31' } }
  expect(nextCharge(card, '2026-11-15')).toEqual({ amount: 37200, currency: 'EUR', date: '2026-11-30', from: 'bbva' })
  expect(nextCharge(card, '2026-12-01')?.date).toBe('2026-12-31')
  expect(nextCharge({ ...card, repay: { from: 'bbva', last: '2026-12-05' } }, '2026-12-05')?.date).toBe('2027-01-05')
  expect(nextCharge({ ...card, balance: 0 }, '2026-11-15')).toBeNull()
  expect(nextCharge({ ...card, repay: undefined }, '2026-11-15')).toBeNull()
  expect(nextCharge({ ...card, type: 'checking' }, '2026-11-15')).toBeNull()
})

test('secondary categories: set, added to or taken from many, carried to the booked movement', () => {
  expect(cleanTxnEdit({ subcategories: ['Tech', 'tech', 'trabajo', 'no válida', ''] })).toEqual({ subcategories: ['tech', 'trabajo'] })
  expect(cleanTxnEdit({ addSubcategories: ['tech'] })).toEqual({ subcategories: { __op: 'AddUnique', objects: ['tech'] } })
  expect(cleanTxnEdit({ removeSubcategories: ['tech'] })).toEqual({ subcategories: { __op: 'Remove', objects: ['tech'] } })
  expect(() => cleanTxnEdit({ subcategories: 'tech' })).toThrow()
  const m = stored({ id: 's1', externalId: 'e1', bookingDate: '2026-03-01', amount: -999, category: 'suscripciones', subcategories: ['tech'] })
  expect(applyTxnEdit({ ...m }, { addSubcategories: ['tech', 'trabajo'] }).subcategories).toEqual(['tech', 'trabajo'])
  expect(applyTxnEdit({ ...m }, { removeSubcategories: ['tech'] }).subcategories).toEqual([])
  expect(applyTxnEdit({ ...m }, { category: '' })).toMatchObject({ category: undefined, categorySource: 'user', subcategories: ['tech'] })
  const pending = { ...m, status: 'pending' as const, bookingDate: '2026-03-10' }
  const { insert } = mergeTransactions([pending], [t({ externalId: 'b1', bookingDate: '2026-03-11', amount: -999 })], '2026-03-01')
  expect(insert[0]!.subcategories).toEqual(['tech'])
})

