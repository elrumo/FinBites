import { expect, test } from 'bun:test'
import answers from './fixtures/investments/n26-answers.json'
import { holdingsOf, mergeReadings, positionsFrom, readBrokerAnswer, redactAccounts } from '../shared/utils/brokerStatements'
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
  expect(r.problems.some(p => p.includes('una compra o venta lleva ISIN y títulos'))).toBe(true)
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
