// Trade Republic, as the pytr sidecar (traderepublic/server.py) reads it, turned into holdings and movements. Pure.
//
// Only securities: positions, trades, saveback, dividends and taxes. TR's cash account (deposits, card payments,
// interest) comes through the bank connection, so its movements never come from here. Each event's cash side is
// signed as in money.ts (a buy −, a sale or a dividend +): the same money as a movement of the cash account, which
// Análisis counts instead (investments.ts mirrors()).

import { toMinor, type Incoming } from './money'
import { unitPrice, units, worth, type PortfolioHolding } from './investments'

/** A position as the sidecar gives it: TR's own strings. */
export type TrPosition = { isin: string, name?: string | null, netSize: string, averageBuyIn?: string | null, price?: string | null, instrumentType?: string | null }
/** An event as pytr's Event reads it: amounts in euros, `value` signed (− paid out), `fees` and `taxes` positive. */
export type TrEvent = {
  id: string, type: string, date: string, title?: string | null, isin?: string | null
  shares?: number | null, value?: number | null, fees?: number | null, taxes?: number | null
}

const LONG_AGO = new Date(0).toISOString()

/** The calendar day in Madrid of an ISO time (TR's timestamps are UTC). */
export const madridDay = (iso: string) => new Date(iso).toLocaleDateString('sv-SE', { timeZone: 'Europe/Madrid' })

/**
 * Positions → holdings. TR's last price when it gave one; otherwise the average price paid for now, marked to be
 * priced by Yahoo. Bonds come as nominal and a price in % of it.
 */
export function fromTrPositions(positions: TrPosition[], now = new Date().toISOString()): Omit<PortfolioHolding, 'id' | 'account'>[] {
  const out: Omit<PortfolioHolding, 'id' | 'account'>[] = []
  for (const p of positions) {
    const quantity = units(String(p.netSize ?? ''))
    if (!p.isin || !Number.isFinite(quantity) || quantity <= 0) continue
    const perUnit = (s?: string | null) => {
      const n = s == null ? NaN : unitPrice(s)
      return Number.isFinite(n) ? (p.instrumentType === 'bond' ? n / 100 : n) : NaN
    }
    const avgCost = perUnit(p.averageBuyIn)
    const last = perUnit(p.price)
    const price = Number.isFinite(last) ? last : Number.isFinite(avgCost) ? avgCost : 0
    out.push({
      isin: p.isin, name: p.name || p.isin, quantity, avgCost: Number.isFinite(avgCost) ? avgCost : undefined,
      price, value: worth(quantity, price), currency: 'EUR', asOf: now.slice(0, 10), source: 'traderepublic',
      priceSource: Number.isFinite(last) ? 'provider' : 'yahoo', pricedAt: Number.isFinite(last) ? now : LONG_AGO
    })
  }
  return out
}

const KIND_TEXT: Record<string, string> = { buy: 'Compra', sell: 'Venta', dividend: 'Dividendo', tax: 'Impuestos' }

/**
 * Events → movements of the portfolio. A trade's price per unit is what went to the security alone (fees and taxes
 * out). Saveback is shares TR pays for: a buy of 0 €. Events without an amount, or of other types, are skipped.
 */
export function fromTrEvents(events: TrEvent[]): Incoming[] {
  const out: Incoming[] = []
  for (const e of events) {
    if (!e.id || !e.date || Number.isNaN(Date.parse(e.date))) continue
    const value = e.value ?? null
    const fees = Math.abs(e.fees || 0)
    const taxes = Math.abs(e.taxes || 0)
    const shares = e.shares != null && Number.isFinite(e.shares) ? Math.abs(units(e.shares)) : undefined
    let kind: Incoming['kind']
    let amount: number
    let quantity: number | undefined
    let price: number | undefined
    if (e.type === 'SAVEBACK') {
      kind = 'buy'
      amount = 0
      quantity = shares
      if (shares && value) price = unitPrice(Math.abs(value) / shares)
    } else if (e.type === 'TRADE_INVOICE' || e.type === 'PRIVATE_MARKETS_ORDER') {
      if (value == null || value === 0) continue
      kind = value < 0 ? 'buy' : 'sell'
      amount = toMinor(value, 'EUR')
      quantity = shares
      // Buy: paid = units × price + fees. Sale: received = units × price − fees − taxes.
      const gross = kind === 'buy' ? Math.abs(value) - fees : value + fees + taxes
      if (shares && gross > 0) price = unitPrice(gross / shares)
    } else if (e.type === 'DIVIDEND') {
      if (value == null) continue
      kind = 'dividend'
      amount = toMinor(value, 'EUR')
    } else if (e.type === 'TAXES' || e.type === 'TAX_REFUND') {
      if (value == null || value === 0) continue
      kind = 'tax'
      amount = toMinor(e.type === 'TAXES' ? -Math.abs(value) : Math.abs(value), 'EUR')
    } else continue
    const name = (e.title || '').trim() || e.isin || 'Trade Republic'
    out.push({
      externalId: `tr:${e.id}`, kind, status: 'booked', amount, currency: 'EUR', bookingDate: madridDay(e.date), bookedAt: new Date(e.date).toISOString(),
      description: `${e.type === 'SAVEBACK' ? 'Saveback' : KIND_TEXT[kind]} · ${name}${e.isin ? ` (${e.isin})` : ''}`,
      counterparty: 'Trade Republic', isin: e.isin || undefined, quantity, price
    })
  }
  return out
}
