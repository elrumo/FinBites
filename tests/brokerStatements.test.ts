import { expect, test } from 'bun:test'
import answers from './fixtures/investments/n26-answers.json'
import { holdingsOf, mergeReadings, num, positionsFrom, readBrokerAnswer, redactAccounts } from '../shared/utils/brokerStatements'
import { flowsComplete } from '../shared/utils/investments'

const confirmation = readBrokerAnswer(answers.confirmation)
const statement = readBrokerAnswer(answers.statement)
const sale = readBrokerAnswer(answers.sale)

test('readBrokerAnswer: an order confirmation, checked and signed (a buy is money out)', () => {
  expect(confirmation.problems).toEqual([])
  expect(confirmation.positions).toEqual([])
  expect(confirmation.statementDate).toBeUndefined()
  expect(confirmation.transactions).toEqual([{
    externalId: 'inv:2026-03-04|buy|IE00B4L5Y983|-10090|1', kind: 'buy', status: 'booked', amount: -10090, currency: 'EUR', bookingDate: '2026-03-04',
    description: 'Compra · iShares Core MSCI World (IE00B4L5Y983)', counterparty: '', isin: 'IE00B4L5Y983', quantity: 1.234567, price: 8100
  }])
})

test('readBrokerAnswer: a statement\'s positions add up to its total', () => {
  expect(statement.problems).toEqual([])
  expect(statement.statementDate).toBe('2026-03-31')
  expect(statement.totalValue).toBe(19685)
  expect(statement.positions.map(p => [p.isin, p.quantity, p.price, p.value])).toEqual([['IE00B4L5Y983', 1.234567, 8250, 10185], ['US0378331005', 0.5, 19000, 9500]])
  expect(statement.transactions.find(t => t.kind === 'dividend')).toMatchObject({ amount: 10, isin: 'US0378331005' })
})

test('readBrokerAnswer: what doesn\'t add up is said, and the rows that can\'t be read are left out', () => {
  const r = readBrokerAnswer(answers.wrong)
  expect(r.positions.map(p => p.isin)).toEqual(['US0378331005']) // the bad check digit is out
  expect(r.problems).toContain('Posición 1 (IE00B4L5Y984): el ISIN no es válido')
  expect(r.problems.some(p => p.includes('2 títulos a 100 no son 150'))).toBe(true)
  expect(r.problems.some(p => p.startsWith('Hay posiciones pero no la fecha'))).toBe(true)
  expect(r.problems.some(p => p.startsWith('Las posiciones suman 150'))).toBe(true)
  expect(r.problems.some(p => p.includes('el signo del importe no cuadra con una compra'))).toBe(true)
  expect(r.problems.some(p => p.includes('fecha no válida'))).toBe(true)
  expect(r.problems.some(p => p.includes('1 títulos a 100 con 0 de gastos no son 150'))).toBe(true)
  expect(r.problems.some(p => p.includes('una compra o venta lleva ISIN (o ticker) y títulos'))).toBe(true)
  expect(r.transactions.find(t => t.bookingDate === '2026-03-04')!.amount).toBe(-8190) // the sign put right
  expect(readBrokerAnswer('no sé').problems).toEqual(['La respuesta no es un JSON válido con la forma pedida'])
})

test('mergeReadings: the latest statement\'s positions, each order once however many documents list it', () => {
  const m = mergeReadings([sale, confirmation, statement])
  expect(m.statementDate).toBe('2026-03-31')
  expect(m.positions).toHaveLength(2)
  expect(m.transactions.map(t => `${t.bookingDate} ${t.kind}`)).toEqual(['2026-02-15 dividend', '2026-03-04 buy', '2026-04-20 sell', '2026-04-22 buy'])
})

test('positionsFrom + holdingsOf: the statement, then the trades after it; a security sold out is gone', () => {
  const m = mergeReadings([sale, confirmation, statement])
  const positions = positionsFrom({ asOf: m.statementDate!, positions: m.positions }, m.transactions)
  expect(positions.map(p => [p.isin, p.quantity, p.price, p.value])).toEqual([['IE00B4L5Y983', 2.234567, 8400, undefined]])
  const [h] = holdingsOf(positions, { asOf: '2026-04-22', source: 'n26', pricedAt: '2026-04-22T00:00:00.000Z' })
  expect(h).toMatchObject({ quantity: 2.234567, price: 8400, value: 18770, priceSource: 'statement', avgCost: undefined }) // cost of the statement's units unknown
  // Without a statement: the trades from the first one, at what they cost.
  const fromTrades = positionsFrom(undefined, m.transactions)
  expect(fromTrades.map(p => [p.isin, p.quantity, p.avgCost])).toEqual([['IE00B4L5Y983', 2.234567, 8314.81]])
  const held = holdingsOf(fromTrades, { asOf: 'x', source: 'n26', pricedAt: 'x' })
  expect(flowsComplete(held, m.transactions)).toBe(false) // Apple sold, its buy in no document: no return shown
  expect(flowsComplete(held, m.transactions.filter(t => t.isin !== 'US0378331005'))).toBe(true)
  // The statement's own value stands while no trade changed its units.
  expect(holdingsOf(positionsFrom({ asOf: '2026-03-31', positions: statement.positions }, []), { asOf: 'x', source: 'n26', pricedAt: 'x' }).map(h => h.value)).toEqual([10185, 9500])
})

test('redactAccounts: account, statement and customer numbers out; ISINs, amounts and dates stay', () => {
  const text = [
    'Securities settlement - Purchase',
    'Statement number: 2026031234567',
    'Securities account: DE12345678901234',
    'Número de cliente 7712ABCD99',
    'Security ISIN: IE00B4L5Y983',
    'Quantity 1,234567   Price 81,0000 EUR',
    'Trading date 02.03.2026   Value date 04.03.2026',
    'Amount debited 100,90 EUR',
    'Ref 98765432AB'
  ].join('\n')
  const out = redactAccounts(text)
  expect(out).not.toMatch(/2026031234567|DE12345678901234|7712ABCD99|98765432AB/)
  expect(out).toContain('Statement number: [ID]')
  expect(out).toContain('Securities account: [ID]')
  for (const keep of ['IE00B4L5Y983', '1,234567', '81,0000', '02.03.2026', '100,90']) expect(out).toContain(keep)
})

test('readBrokerAnswer: a stock plan\'s year-end statement, by ticker, with its cost and the RSUs still to vest', () => {
  const answer = JSON.stringify({
    broker: 'Morgan Stanley · RSU', statementDate: '2025-12-31', totalValue: 5435,
    holdings: [
      { isin: '', symbol: 'acme', name: 'Acme Corp', quantity: 20, price: 250, value: 5000, costBasis: 3600, vests: null, currency: 'USD' },
      { isin: '', symbol: 'ACME', name: 'Acme Corp', quantity: 4, price: 250, value: 1000, costBasis: null, vests: '2026-03-01', currency: 'USD' },
      { isin: '', symbol: 'ACME', name: 'Acme Corp', quantity: 4, price: 250, value: 1000, vests: '2026-09-01', currency: 'USD' },
      { isin: 'US4592001014', symbol: 'IBM', name: 'IBM', quantity: 1.5, price: 290, value: 435, costBasis: 300, currency: 'USD' }
    ],
    transactions: [
      { kind: 'sell', date: '2025-06-02', isin: '', symbol: 'ACME', name: 'Acme Corp', quantity: 5, price: 240, amount: 1190, fees: 10, currency: 'USD' },
      { kind: 'dividend', date: '2025-09-10', symbol: 'ACME', amount: 12.5, currency: 'USD' }
    ]
  })
  const r = readBrokerAnswer(answer)
  expect(r.problems).toEqual([]) // the total is the vested shares' (7435 with the unvested would pass too)
  expect(readBrokerAnswer(answer.replace('5435', '5000')).problems).toEqual(['Las posiciones suman 5435 y el total del extracto es 5000'])
  expect(r.broker).toBe('Morgan Stanley · RSU')
  expect(r.positions.map(p => [p.isin, p.symbol, p.quantity, p.avgCost, p.vests])).toEqual([
    ['ACME', 'ACME', 20, 18000, undefined], ['ACME', 'ACME', 4, undefined, '2026-03-01'], ['ACME', 'ACME', 4, undefined, '2026-09-01'], ['US4592001014', 'IBM', 1.5, 20000, undefined]
  ])
  expect(r.transactions.map(t => [t.kind, t.isin, t.amount])).toEqual([['sell', 'ACME', 119000], ['dividend', 'ACME', 1250]])
  // Each tranche stays its own holding; a sale after the statement comes off the vested shares only.
  const positions = positionsFrom({ asOf: r.statementDate!, positions: r.positions }, [{ kind: 'sell', bookingDate: '2026-01-15', isin: 'ACME', quantity: 2, price: 26000, amount: 52000, currency: 'USD', description: 'Venta · Acme Corp (ACME)' }])
  expect(positions.map(p => [p.quantity, p.vests])).toEqual([[18, undefined], [4, '2026-03-01'], [4, '2026-09-01'], [1.5, undefined]])
  const held = holdingsOf(positions, { asOf: '2026-01-15', source: 'statement', pricedAt: '2026-01-15T00:00:00.000Z' })
  expect(held.map(h => [h.isin, h.symbol, h.vests, h.price])).toEqual([['ACME', 'ACME', undefined, 26000], ['ACME', 'ACME', '2026-03-01', 25000], ['ACME', 'ACME', '2026-09-01', 25000], ['US4592001014', 'IBM', undefined, 29000]])
})

test('readBrokerAnswer: a plan holdings statement\'s purchase lots are one position; euro values of dollar shares are set aside', () => {
  // As a model reads Computershare's: every ESPP purchase and reinvested dividend a lot, priced at the day's USD price,
  // valued in EUR, with a «favourable tax treatment» date that isn't a vesting one.
  const lot = (quantity: number, value: number, cost: number) => ({ isin: '', symbol: 'IBM', name: 'IBM Common Stock', quantity, price: 296.21, value, valueCurrency: 'EUR', costBasis: cost, vests: null, currency: 'USD' })
  const answer = JSON.stringify({
    broker: 'Computershare · ESPP', statementDate: '2025-12-31', totalValue: '1 440.00', totalCurrency: 'EUR',
    holdings: [lot(1.65136, 416.41, 426.58), lot(2.494, 628.9, 548.22), { ...lot(0.685, 172.73, 85.1), costBasis: null }],
    transactions: [
      { kind: 'dividend', date: '2025-12-10', symbol: 'IBM', name: 'IBM Common Stock', amount: 198.13, taxes: 36.72, fees: 10, currency: 'USD' },
      { kind: 'dividend', date: '2025-09-10', symbol: 'IBM', amount: '177.00', taxes: 55.89, currency: 'USD' }
    ]
  })
  const r = readBrokerAnswer(answer)
  expect(r.problems).toEqual([])
  expect(r.totalValue).toBeUndefined() // in euros, the shares in dollars
  expect(r.positions).toEqual([{ isin: 'IBM', symbol: 'IBM', name: 'IBM Common Stock', quantity: 4.83036, price: 29621, value: undefined, currency: 'USD' }]) // a lot's cost unknown: no average
  expect(r.transactions.map(t => [t.kind, t.bookingDate, t.amount])).toEqual([['dividend', '2025-12-10', 19813], ['dividend', '2025-09-10', 17700]])
  // With every lot's cost, the average over all of them; lots read at their purchase price are sent back.
  const costed = readBrokerAnswer(answer.replace('"costBasis":null', '"costBasis":85.1'))
  expect(costed.positions[0]!.avgCost).toBe(Math.round((42658 + 54822 + 8510) / 4.83036 * 1e4) / 1e4)
  const purchase = readBrokerAnswer(answer.replace('"price":296.21', '"price":303.9'))
  expect(purchase.problems).toEqual(['Los 3 lotes de IBM tienen precios distintos: da en price el precio de mercado a la fecha del extracto, el mismo en todos'])
  // A total in the shares' currency is still checked against them.
  const usd = JSON.parse(answer)
  usd.holdings = usd.holdings.map((h: any) => ({ ...h, value: Math.round(h.quantity * h.price * 100) / 100, valueCurrency: 'USD' }))
  expect(readBrokerAnswer(JSON.stringify({ ...usd, totalValue: 1430.81, totalCurrency: 'USD' })).problems).toEqual([])
  expect(readBrokerAnswer(JSON.stringify({ ...usd, totalValue: 1000, totalCurrency: 'USD' })).problems[0]).toStartWith('Las posiciones suman 1430.8')
})

test('num: numbers as statements write them', () => {
  expect(['37 776.78', '37776,78', '37.776,78', '37,776.78', '1.234.567', '2.494', '0,685', 12.5, 'n/a'].map(num))
    .toEqual([37776.78, 37776.78, 37776.78, 37776.78, 1234567, 2.494, 0.685, 12.5, NaN])
})
