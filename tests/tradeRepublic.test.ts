import { expect, test } from 'bun:test'
import fixture from './fixtures/investments/tr-sidecar.json'
import { fromTrEvents, fromTrPositions, madridDay, type TrEvent, type TrPosition } from '../shared/utils/tradeRepublic'
import { flowsComplete, mirrors, portfolioLinks, type PortfolioHolding } from '../shared/utils/investments'
import type { Account, Txn } from '../shared/utils/money'

const NOW = '2026-12-15T10:00:00.000Z'
const holdings = fromTrPositions(fixture.positions as TrPosition[], NOW)
const moves = fromTrEvents(fixture.events as TrEvent[])
const by = (id: string) => moves.find(t => t.externalId === `tr:${id}`)

test('fromTrPositions: TR price when it gives one, else the average paid until Yahoo prices it; bonds per unit of nominal', () => {
  expect(holdings.map(h => h.isin)).toEqual(['IE00B4L5Y983', 'US0378331005', 'DE0001102580']) // 0 units: not a holding
  const [world, apple, bund] = holdings as Omit<PortfolioHolding, 'id' | 'account'>[]
  expect(world).toMatchObject({ quantity: 10.15, price: 11234, avgCost: 9862.07, value: 114025, priceSource: 'provider', pricedAt: NOW, asOf: '2026-12-15', source: 'traderepublic', currency: 'EUR' })
  expect(apple).toMatchObject({ quantity: 1, price: 20000, avgCost: 20000, value: 20000, priceSource: 'yahoo', pricedAt: new Date(0).toISOString() })
  expect(bund).toMatchObject({ quantity: 1000, price: 99.1, avgCost: 98.5, value: 99100 }) // 1000 nominal at 99,1 % = 991 €
})

test('fromTrEvents: trades, saveback, dividends and taxes, each its cash side; cash events and ones without an amount skipped', () => {
  expect(moves).toHaveLength(8)
  expect(by('ev-0009')).toBeUndefined()
  expect(by('ev-0010')).toBeUndefined() // interest is cash: the bank connection has it
  expect(by('ev-0001')).toMatchObject({ kind: 'buy', amount: -100100, quantity: 10, price: 10000, isin: 'IE00B4L5Y983', bookingDate: '2026-03-02', bookedAt: '2026-03-02T09:15:00.123Z', status: 'booked', counterparty: 'Trade Republic' })
  expect(by('ev-0001')!.description).toBe('Compra · Core MSCI World USD (Acc) (IE00B4L5Y983)')
  // Saveback: shares TR pays for, so no money moved.
  expect(by('ev-0002')).toMatchObject({ kind: 'buy', amount: 0, quantity: 0.15, price: 10000 })
  expect(by('ev-0002')!.description).toStartWith('Saveback · ')
  // A sale: what was received, the price before fees and taxes; late on 30 June UTC is 1 July in Madrid.
  expect(by('ev-0004')).toMatchObject({ kind: 'sell', amount: 24750, quantity: 1, price: 25000, bookingDate: '2026-07-01' })
  expect(by('ev-0005')).toMatchObject({ kind: 'dividend', amount: 42 })
  expect(by('ev-0006')).toMatchObject({ kind: 'tax', amount: -310 })
  expect(by('ev-0007')).toMatchObject({ kind: 'tax', amount: 150, isin: undefined })
  expect(by('ev-0008')).toMatchObject({ kind: 'buy', amount: -98600, quantity: 1000, price: 98.5 })
})

test('TR mapped: every unit held is explained by its trades (so the money-weighted return can show)', () => {
  expect(flowsComplete(holdings, moves)).toBe(true)
  expect(flowsComplete(holdings, moves.filter(t => t.externalId !== 'tr:ev-0002'))).toBe(false) // without saveback
})

test('TR mapped: linked to its cash account, each trade is the same money as the cash movement', () => {
  const accounts = [
    { id: 'trcash', type: 'checking' }, { id: 'tr', type: 'brokerage', cashAccount: 'trcash' }
  ] as Account[]
  const portfolio = moves.map((t, i) => ({ ...t, id: `p${i}`, account: 'tr', tags: [], note: '' })) as Txn[]
  const cash = { id: 'c1', account: 'trcash', externalId: 'eb1', kind: 'payment', status: 'booked', amount: -100100, currency: 'EUR', bookingDate: '2026-03-03', description: 'Trade Republic', counterparty: '', tags: [], note: '' } as Txn
  const m = mirrors([...portfolio, cash], portfolioLinks(accounts))
  expect(m.get('c1')?.externalId).toBe('tr:ev-0001')
})

test('madridDay: the calendar day in Madrid', () => {
  expect(madridDay('2026-01-31T23:30:00Z')).toBe('2026-02-01')
  expect(madridDay('2026-08-01T21:59:00Z')).toBe('2026-08-01')
})
