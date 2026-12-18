import { expect, test } from 'bun:test'
import type { Payslip } from '../shared/utils/payroll'
import type { Txn } from '../shared/utils/money'
import { cleanProfile, emptyProfile, type TaxProfile } from '../shared/utils/renta'
import { companySecurity, pricedSecurities, slipLots, taxableYear } from '../shared/utils/taxable'

const slip = (year: number, month: number, items: Payslip['items']) => ({ id: `${year}-${month}`, year, month, items }) as unknown as Payslip
let n = 0
/** A movement; amounts in euros (cents stored), quantity for trades. */
const txn = (account: string, kind: Txn['kind'], bookingDate: string, euros: number, extra: Partial<Txn> = {}) =>
  ({ id: `t${++n}`, account, kind, bookingDate, amount: Math.round(euros * 100), currency: 'EUR', description: '', counterparty: '', tags: [], note: '', externalId: '', status: 'booked', ...extra }) as Txn
const accounts = [{ id: 'plan', type: 'brokerage' as const }, { id: 'tr', type: 'brokerage' as const }, { id: 'bank', type: 'checking' as const }]
const ibm = { isin: 'US4592001014', symbol: 'IBM', name: 'IBM', source: 'manual', currency: 'USD', avgCost: undefined as number | undefined }
// IBM at 100 € a share in 2025 and 150 € from 2026.
const prices = { US4592001014: [{ date: '2025-01-01', close: 0, eur: 100 }, { date: '2026-01-01', close: 0, eur: 150 }] }
const base = { accounts, holdings: [ibm], company: 'US4592001014', prices, rates: {} }

test('slipLots: deductions gather until the payslip that taxes the discount; RSU each; in-kind lines are not money paid', () => {
  const ps = [
    slip(2025, 1, [['Deducción ESPP', 0, 100]]),
    slip(2025, 2, [['Deducción ESPP', 0, 100]]),
    slip(2025, 3, [['Deducción ESPP', 0, 100], ['Especie ESPP', 35, 35], ['Acciones RSU (Especie)', 1000, 0], ['Total Especies', 0, 1000]]),
    slip(2025, 4, [['Deducción ESPP', 0, 100]]) // not bought yet
  ]
  expect(slipLots(ps)).toEqual([
    { key: '2025-03:espp', date: '2025-03-31', kind: 'espp', paid: 300, inKind: 35, months: ['2025-01', '2025-02', '2025-03'] },
    { key: '2025-03:rsu', date: '2025-03-31', kind: 'rsu', paid: 0, inKind: 1000, months: ['2025-03'] }
  ])
  // Payslips that never tax it: a lot a month; two payslips in a month are one.
  const monthly = slipLots([slip(2025, 1, [['Deducción ESPP', 0, 100]]), slip(2025, 1, [['ESPP paga extra', 0, 50]]), slip(2025, 2, [['Deducción ESPP', 0, 100]])])
  expect(monthly.map(l => [l.key, l.paid, l.inKind])).toEqual([['2025-01:espp', 150, 0], ['2025-02:espp', 100, 0]])
})

test('companySecurity: the ticker\'s holding, else the only stock plan, else the ticker', () => {
  const tr = { isin: 'IE00B4L5Y983', symbol: 'IWDA.AS', name: 'MSCI World', source: 'traderepublic' }
  expect(companySecurity([tr, ibm], 'ibm')).toBe('US4592001014')
  expect(companySecurity([tr, ibm])).toBe('US4592001014')
  expect(companySecurity([tr], 'IBM')).toBe('IBM')
  expect(companySecurity([tr])).toBeUndefined()
})

test('a sale costs its oldest units first, across accounts; payslip shares cost what was paid plus the taxed discount', () => {
  const ps = [slip(2025, 3, [['Deducción ESPP', 0, 950], ['Especie ESPP', 50, 50]]), slip(2025, 9, [['Deducción ESPP', 0, 950], ['Especie ESPP', 50, 50]])]
  const ts = [
    txn('tr', 'buy', '2025-06-10', -1200, { isin: 'US4592001014', quantity: 10 }), // 120 € a share, at another broker
    txn('plan', 'sell', '2026-02-01', 2400, { isin: 'US4592001014', quantity: 16 }) // 150 € a share
  ]
  const m = taxableYear({ ...base, year: 2026, ts, lots: slipLots(ps), profiles: [] })
  const [s] = m.sales
  // 10 from March's lot (1.000 € for 10 shares at 100 €), then 6 of the June buy at 120 €.
  expect(s!.from.map(f => [f.kind, f.date, f.units, f.cost])).toEqual([['espp', '2025-03-31', 10, 1000], ['buy', '2025-06-10', 6, 720]])
  expect([s!.proceeds, s!.cost, s!.gain, s!.deferred]).toEqual([2400, 1720, 680, 0])
  expect(m.gains).toEqual({ won: 680, lost: 0, deferred: 0, net: 680, unknown: 0 })
  expect(m.lots.map(l => [l.key, l.security, l.units, l.cost])).toEqual([['2025-09:espp', 'US4592001014', 10, 1000], ['2025-03:espp', 'US4592001014', 10, 1000]])
  expect(pricedSecurities(slipLots(ps), [], 'US4592001014')).toEqual(['US4592001014'])
})

test('a buy in the linked portfolio is the payslip\'s purchase: it gets the discount added, not counted twice', () => {
  const ps = [slip(2025, 3, [['Deducción ESPP', 0, 950], ['Especie ESPP', 50, 50]])]
  const ts = [
    txn('plan', 'buy', '2025-03-28', -950, { isin: 'US4592001014', quantity: 10 }),
    txn('plan', 'sell', '2026-05-01', 1500, { isin: 'US4592001014', quantity: 10 })
  ]
  const m = taxableYear({ ...base, year: 2026, ts, lots: slipLots(ps), profiles: [] })
  expect(m.sales.map(s => [s.cost, s.gain, s.from.length])).toEqual([[1000, 500, 1]])
  expect(m.lots[0]!.buy).toBe(ts[0]!.id)
})

test('two-month rule: a loss with shares bought again within two months is put off, as much as was bought', () => {
  // Bought 10 at 150 € in January; sold 10 at 100 € in March; the payslips buy 5 more in April.
  const ps = [slip(2025, 4, [['Deducción ESPP', 0, 500]])] // a lot a month, no discount taxed: 5 shares at 100 €
  const ts = [
    txn('tr', 'buy', '2025-01-10', -1500, { isin: 'US4592001014', quantity: 10 }),
    txn('tr', 'sell', '2025-03-15', 1000, { isin: 'US4592001014', quantity: 10 })
  ]
  const m = taxableYear({ ...base, year: 2025, ts, lots: slipLots(ps), profiles: [] })
  expect(m.sales.map(s => [s.gain, s.deferred])).toEqual([[-500, 250]])
  expect(m.gains.net).toBe(-250)
  // In June the April shares are more than two months away: all of it counts.
  const later = taxableYear({ ...base, year: 2025, ts, lots: slipLots([slip(2025, 6, [['Deducción ESPP', 0, 500]])]), profiles: [] })
  expect(later.sales[0]!.deferred).toBe(0)
})

test('units bought before what the app has: the broker\'s average price, else no cost', () => {
  const ts = [txn('tr', 'sell', '2025-05-01', 900, { isin: 'IE00B4L5Y983', quantity: 10 })]
  const held = { isin: 'IE00B4L5Y983', name: 'MSCI World', source: 'traderepublic', currency: 'EUR', avgCost: 7000 } // 70,00 €
  const m = taxableYear({ ...base, holdings: [held], company: undefined, year: 2025, ts, lots: [], profiles: [] })
  expect(m.sales.map(s => [s.cost, s.gain, s.warn])).toEqual([[700, 200, ['avgCost']]])
  const none = taxableYear({ ...base, holdings: [], company: undefined, year: 2025, ts, lots: [], profiles: [] })
  expect(none.sales.map(s => [s.cost, s.warn])).toEqual([[NaN, ['noCost']]])
  expect(none.gains).toMatchObject({ net: 0, unknown: 1 })
})

test('a sale paid into the bank: its units from the day\'s close once linked; unlinked, shown with nothing worked out', () => {
  const ps = [slip(2025, 3, [['Deducción ESPP', 0, 1000]])] // 10 shares at 100 €
  const pay = txn('bank', 'payment', '2026-03-02', 750, { counterparty: 'MORGAN STANLEY' })
  const found = { kind: 'savings' as const, label: 'Venta de acciones', amount: 750, note: '', ids: [pay.id], sale: true as const }
  const linked = { ...emptyProfile(2026), found: [{ ...found, security: 'US4592001014' }] }
  const m = taxableYear({ ...base, year: 2026, ts: [pay], lots: slipLots(ps), profiles: [linked] })
  expect(m.sales.map(s => [s.units, s.cost, s.gain, s.estimated])).toEqual([[5, 500, 250, true]])
  expect(m.found[0]!.txns).toEqual([{ id: pay.id, date: '2026-03-02', payee: 'MORGAN STANLEY', amount: 750 }])
  const loose = taxableYear({ ...base, year: 2026, ts: [pay], lots: slipLots(ps), profiles: [{ ...emptyProfile(2026), found: [found] }] })
  expect(loose.sales.map(s => [s.proceeds, s.warn])).toEqual([[750, ['noSecurity']]])
})

test('dividends, interest and tax withheld abroad; a portfolio event\'s cash side counts once', () => {
  const linked = [...accounts.slice(0, 2), { id: 'cash', type: 'checking' as const }, { id: 'tr2', type: 'brokerage' as const, cashAccount: 'cash' }]
  const ts = [
    txn('tr2', 'dividend', '2025-04-01', 100, { isin: 'US0378331005' }),
    txn('cash', 'payment', '2025-04-01', 100), // the same dividend, on the cash account
    txn('tr2', 'tax', '2025-04-01', -15, { isin: 'US0378331005' }),
    txn('bank', 'interest', '2025-12-31', 20),
    txn('bank', 'interest', '2024-12-31', 99) // another year
  ]
  const m = taxableYear({ ...base, accounts: linked, year: 2025, ts, lots: [], profiles: [] })
  expect([m.income.dividends, m.income.interest, m.income.withheld, m.income.txns.length]).toEqual([100, 20, 15, 3])
})

test('profiles keep links, finds and skipped movements, cleaned', () => {
  const p: TaxProfile = cleanProfile({
    year: 2025,
    links: { '2025-03:espp': 'US4592001014', '2025-03:rsu': 'not a security!', 'nope': 'IBM' },
    found: [{ kind: 'general', label: 'Paro', amount: 3000, note: 'SEPE', ids: ['a1', 'a1', '../x'] }, { kind: 'savings', label: 'Venta', amount: 10, ids: [] }, { kind: 'savings', label: 'Venta MS', amount: 500, ids: ['b'], sale: true, security: 'IBM' }],
    skipped: ['c', 'c', '$']
  })
  expect(p.links).toEqual({ '2025-03:espp': 'US4592001014' })
  expect(p.found).toEqual([{ kind: 'general', label: 'Paro', amount: 3000, note: 'SEPE', ids: ['a1'] }, { kind: 'savings', label: 'Venta MS', amount: 500, note: '', ids: ['b'], sale: true, security: 'IBM' }])
  expect(p.skipped).toEqual(['c'])
  expect(Object.keys(cleanProfile({ year: 2025 }))).toEqual(['year', 'facts', 'items', 'next', 'summary'])
})

test('a save leaves the links, finds and skipped movements a client did not send; sent empty, they are cleared', async () => {
  // An Apple build from before these fields saves its profile without them: they must stay on the server.
  const puts: any[] = []
  const g = globalThis as any
  const before = g.parseRequest
  g.parseRequest = async (_path: string, o: any) => { if (o?.method === 'PUT') puts.push(o.body); return { results: [{ objectId: 't1' }] } }
  try {
    const { saveProfile } = await import('../server/utils/renta')
    await saveProfile('u1', cleanProfile({ year: 2025, facts: ['Vive de alquiler'] }))
    await saveProfile('u1', cleanProfile({ year: 2025, links: {}, found: [], skipped: [] }))
  } finally {
    g.parseRequest = before
  }
  expect(['links', 'found', 'skipped'].filter(k => k in puts[0])).toEqual([])
  expect([puts[1].links, puts[1].found, puts[1].skipped]).toEqual([{}, [], []])
})
