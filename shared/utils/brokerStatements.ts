// A broker's documents read by the AI (server/utils/brokerImport.ts) → holdings and movements, checked. N26's Stocks &
// ETFs (custody by Upvest) give no CSV and no API, only PDFs: a confirmation per order ("Securities settlement",
// "Purchase" / "Sell order", "Confirmación de orden"), a quarterly statement of the securities account (the only list of
// holdings) and dividend notices. Spanish or English, DD.MM.YYYY, decimal commas.
//
// What a model answers is data to check, never trusted: every ISIN's check digit, every trade's units × price against
// its amount, every position's value, the positions against the statement's total. Pure, so it's tested on sanitised
// answers. Each trade is the cash side, signed as in money.ts (a buy −); the cash itself is the N26 account's (Enable
// Banking), which the portfolio is linked to.

import { toMinor, type Incoming, type TxnKind } from './money'
import { isIsin, unitPrice, units, worth, type PortfolioHolding } from './investments'

/** A position as a statement says it (or as the trades since add up). Minor units; price and avgCost per unit. */
export type Position = { isin: string, name: string, quantity: number, price?: number, value?: number, avgCost?: number, currency: string }
export type Reading = {
  /** The day a statement's positions are at; none when no document listed them. */
  statementDate?: string
  totalValue?: number
  positions: Position[]
  transactions: Incoming[]
  problems: string[]
}

const DAY = /^\d{4}-\d{2}-\d{2}$/
const KINDS: TxnKind[] = ['buy', 'sell', 'dividend', 'interest', 'fee', 'tax']
const KIND_LABEL: Record<string, string> = { buy: 'Compra', sell: 'Venta', dividend: 'Dividendo', interest: 'Intereses', fee: 'Comisión', tax: 'Impuesto' }
/** Within max(2 cents, 0.5 %): brokers round each line. */
const near = (a: number, b: number, pct = 0.005) => Math.abs(a - b) <= Math.max(2, Math.abs(b) * pct)
const num = (v: unknown) => typeof v === 'number' ? v : typeof v === 'string' && v.trim() ? Number(v.replace(',', '.')) : NaN

/** The JSON in a model's answer: from its first { to its last }. */
const json = (answer: string) => JSON.parse(answer.slice(answer.indexOf('{'), answer.lastIndexOf('}') + 1))

/**
 * A model's answer → the documents' positions and movements, cleaned, and what doesn't add up (a retry is asked with
 * these). Movements are keyed by what they are (day, kind, ISIN, amount), so the same order read from its confirmation
 * and from a quarterly statement is one.
 */
export function readBrokerAnswer(answer: string): Reading {
  const problems: string[] = []
  let j: any
  try { j = json(answer) } catch { return { positions: [], transactions: [], problems: ['La respuesta no es un JSON válido con la forma pedida'] } }
  const cur = (v: unknown) => /^[A-Z]{3}$/.test(String(v ?? '').toUpperCase()) ? String(v).toUpperCase() : 'EUR'

  const positions: Position[] = []
  for (const [i, h] of (Array.isArray(j?.holdings) ? j.holdings : []).entries()) {
    const isin = String(h?.isin ?? '').trim().toUpperCase()
    const currency = cur(h?.currency)
    const quantity = units(num(h?.quantity))
    const price = h?.price == null ? undefined : unitPrice(num(h.price), currency)
    const value = h?.value == null ? undefined : toMinor(num(h.value), currency)
    const label = `Posición ${i + 1} (${isin || 'sin ISIN'})`
    if (!isIsin(isin)) { problems.push(`${label}: el ISIN no es válido`); continue }
    if (!(quantity > 0)) { problems.push(`${label}: sin número de títulos`); continue }
    if (price !== undefined && Number.isNaN(price)) { problems.push(`${label}: precio no válido`); continue }
    if (value !== undefined && Number.isNaN(value)) { problems.push(`${label}: valor no válido`); continue }
    if (price !== undefined && value !== undefined && !near(worth(quantity, price), value, 0.01)) problems.push(`${label}: ${quantity} títulos a ${price / 100} no son ${value / 100}`)
    positions.push({ isin, name: String(h?.name || isin).trim().slice(0, 120), quantity, price, value, currency })
  }
  const statementDate = DAY.test(String(j?.statementDate)) ? String(j.statementDate) : undefined
  if (positions.length && !statementDate) problems.push('Hay posiciones pero no la fecha a la que se refieren (statementDate)')
  const totalValue = j?.totalValue == null ? undefined : toMinor(num(j.totalValue), cur(positions[0]?.currency))
  const sumValues = positions.reduce((s, p) => s + (p.value ?? worth(p.quantity, p.price ?? 0)), 0)
  if (totalValue !== undefined && !Number.isNaN(totalValue) && positions.length && !near(sumValues, totalValue, 0.01)) {
    problems.push(`Las posiciones suman ${sumValues / 100} y el total del extracto es ${totalValue / 100}`)
  }

  const rows: Omit<Incoming, 'externalId'>[] = []
  for (const [i, t] of (Array.isArray(j?.transactions) ? j.transactions : []).entries()) {
    const kind = KINDS.includes(t?.kind) ? t.kind as TxnKind : undefined
    const date = String(t?.date ?? '')
    const currency = cur(t?.currency)
    const amount = toMinor(num(t?.amount), currency)
    const isin = String(t?.isin ?? '').trim().toUpperCase()
    const quantity = t?.quantity == null ? undefined : units(num(t.quantity))
    const price = t?.price == null ? undefined : unitPrice(num(t.price), currency)
    const extra = [t?.fees, t?.taxes].map(v => v == null ? 0 : Math.abs(toMinor(num(v), currency))).reduce((a, b) => a + (Number.isNaN(b) ? 0 : b), 0)
    const label = `Operación ${i + 1} (${date || 'sin fecha'})`
    if (!kind) { problems.push(`${label}: tipo no válido`); continue }
    if (!DAY.test(date) || Number.isNaN(Date.parse(date))) { problems.push(`${label}: fecha no válida`); continue }
    if (Number.isNaN(amount) || !amount) { problems.push(`${label}: importe no válido`); continue }
    if (isin && !isIsin(isin)) { problems.push(`${label}: el ISIN ${isin} no es válido`); continue }
    if ((kind === 'buy' || kind === 'sell') && (!isin || !(quantity! > 0))) { problems.push(`${label}: una compra o venta lleva ISIN y títulos`); continue }
    const signed = kind === 'buy' || kind === 'fee' || kind === 'tax' ? -Math.abs(amount) : kind === 'sell' || kind === 'dividend' ? Math.abs(amount) : amount
    if (signed !== amount) problems.push(`${label}: el signo del importe no cuadra con una ${KIND_LABEL[kind]!.toLowerCase()}`)
    if ((kind === 'buy' || kind === 'sell') && price !== undefined && !Number.isNaN(price)) {
      const gross = worth(quantity!, price)
      const expected = kind === 'buy' ? gross + extra : gross - extra
      if (!near(Math.abs(signed), expected)) problems.push(`${label}: ${quantity} títulos a ${price / 100} con ${extra / 100} de gastos no son ${Math.abs(signed) / 100}`)
    }
    const name = String(t?.name || '').trim().slice(0, 120)
    rows.push({
      kind, status: 'booked', amount: signed, currency, bookingDate: date,
      description: `${KIND_LABEL[kind]}${name ? ` · ${name}` : ''}${isin ? ` (${isin})` : ''}`.slice(0, 300), counterparty: '',
      ...(isin && { isin }), ...(quantity! > 0 && { quantity }), ...(price !== undefined && !Number.isNaN(price) && { price })
    })
  }
  if (!positions.length && !rows.length && !problems.length) problems.push('No hay posiciones ni operaciones en el documento')
  return { statementDate: positions.length ? statementDate : undefined, totalValue: positions.length && !Number.isNaN(totalValue) ? totalValue : undefined, positions, transactions: keyTrades(rows), problems }
}

/** Movements keyed by day, kind, ISIN and amount (and which of the same, that day): one order however it was read. */
export function keyTrades(rows: Omit<Incoming, 'externalId'>[]): Incoming[] {
  const seen = new Map<string, number>()
  return rows.map((r) => {
    const base = `inv:${r.bookingDate}|${r.kind}|${r.isin || ''}|${r.amount}`
    const nth = (seen.get(base) || 0) + 1
    seen.set(base, nth)
    return { ...r, externalId: `${base}|${nth}` }
  })
}

/**
 * Several documents' readings as one: the positions of the latest statement among them, every movement once (the same
 * order in two documents is one), every problem.
 */
export function mergeReadings(rs: Reading[]): Reading {
  const latest = rs.filter(r => r.statementDate).sort((a, b) => b.statementDate!.localeCompare(a.statementDate!))[0]
  // Each document numbers its own repeats: the same key from two documents is the same movement, so keep the most any one had.
  const byKey = new Map<string, Incoming>()
  for (const r of rs) for (const t of r.transactions) if (!byKey.has(t.externalId)) byKey.set(t.externalId, t)
  return {
    statementDate: latest?.statementDate, totalValue: latest?.totalValue, positions: latest?.positions ?? [],
    transactions: [...byKey.values()].sort((a, b) => a.bookingDate.localeCompare(b.bookingDate)),
    problems: rs.flatMap(r => r.problems)
  }
}

/**
 * What a portfolio holds: a statement's positions (none: nothing) and every trade after its day on top. A buy adds its
 * units at what it cost (its amount, fees included: the average cost moves); a sell takes units away at the average
 * cost. A security sold out is gone. Without a statement, the trades from the first.
 */
export function positionsFrom(base: { asOf: string, positions: Position[] } | undefined, trades: Pick<Incoming, 'kind' | 'bookingDate' | 'isin' | 'quantity' | 'price' | 'amount' | 'currency' | 'description'>[]) {
  const out = new Map<string, Position>((base?.positions ?? []).map(p => [p.isin, { ...p }]))
  const after = trades.filter(t => (t.kind === 'buy' || t.kind === 'sell') && t.isin && t.quantity && (!base || t.bookingDate > base.asOf))
    .sort((a, b) => a.bookingDate.localeCompare(b.bookingDate))
  for (const t of after) {
    const p = out.get(t.isin!) ?? { isin: t.isin!, name: t.description.replace(/^\S+ · /, '').replace(/ \([A-Z0-9]{12}\)$/, ''), quantity: 0, currency: t.currency, avgCost: 0 }
    if (t.kind === 'buy') {
      const q = units(p.quantity + t.quantity!)
      // The average cost holds only while every unit's cost is known.
      p.avgCost = p.avgCost === undefined ? undefined : Math.round((p.avgCost * p.quantity + Math.abs(t.amount)) / q * 1e4) / 1e4
      p.quantity = q
    } else p.quantity = units(p.quantity - t.quantity!)
    if (t.price) p.price = t.price
    p.value = undefined // the statement's value was for its units
    out.set(p.isin, p)
  }
  return [...out.values()].filter(p => p.quantity > 1e-8)
}

/** Positions → the holdings stored for a portfolio, priced by their statement or last trade (Yahoo's comes later). */
export function holdingsOf(positions: Position[], o: { asOf: string, source: string, pricedAt: string }): Omit<PortfolioHolding, 'id' | 'account'>[] {
  return positions.map((p) => {
    const price = p.price ?? (p.value !== undefined ? Math.round(p.value / p.quantity * 1e4) / 1e4 : 0)
    return {
      isin: p.isin, name: p.name, quantity: p.quantity, avgCost: p.avgCost, price, value: p.value ?? worth(p.quantity, price),
      currency: p.currency, asOf: o.asOf, source: o.source, priceSource: 'statement' as const, pricedAt: o.pricedAt
    }
  })
}

/** Account numbers, ids and references out of a broker document's text before it leaves the app (with redactIds). */
export const redactAccounts = (text: string) => text
  .replace(/((?:securities account|account number|customer number|statement number|reference|cuenta de valores|n[uú]mero de (?:cuenta|cliente|extracto|referencia)|depotnummer|depot|referencia)\s*(?:no\.?|n[ºo°]\.?)?\s*:?\s*)[A-Z0-9][\w/-]{3,}/gi, '$1[ID]')
  .replace(/\b[A-Z0-9]{8,}\b/g, s => isIsin(s) || (s.match(/\d/g) || []).length < 6 ? s : '[ID]')

