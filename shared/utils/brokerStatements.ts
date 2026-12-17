// A broker's documents read by the AI (server/utils/brokerImport.ts) → holdings and movements, checked. N26's Stocks &
// ETFs (custody by Upvest) give no CSV and no API, only PDFs: a confirmation per order ("Securities settlement",
// "Purchase" / "Sell order", "Confirmación de orden"), a quarterly statement of the securities account (the only list of
// holdings) and dividend notices. Spanish or English, DD.MM.YYYY, decimal commas. Employee stock plans (EquatePlus,
// Morgan Stanley's StockPlan Connect) give statements too: shares by ticker rather than ISIN, what they cost (an ESPP's
// discounted price, an RSU's value when it vested) and the RSUs still to vest, one position per vesting day. Some
// (Computershare's plan holdings statement) list every purchase lot of the same share, priced in dollars and valued in
// euros: the lots are one position, and a figure in another currency than its price is set aside, not compared.
//
// What a model answers is data to check, never trusted: every ISIN's check digit, every trade's units × price against
// its amount, every position's value, the positions against the statement's total. Pure, so it's tested on sanitised
// answers. Each trade is the cash side, signed as in money.ts (a buy −); the cash itself is the N26 account's (Enable
// Banking), which the portfolio is linked to.

import { toMinor, type Incoming, type TxnKind } from './money'
import { isIsin, unitPrice, units, worth, type PortfolioHolding } from './investments'

/**
 * A position as a statement says it (or as the trades since add up). Minor units; price and avgCost per unit. `isin`
 * is the ticker when the statement gives no ISIN (`symbol` too); `vests`, the day unvested units become the user's.
 */
export type Position = { isin: string, symbol?: string, name: string, quantity: number, price?: number, value?: number, avgCost?: number, currency: string, vests?: string }
export type Reading = {
  /** Who issued the documents, as the model says it ("Morgan Stanley · RSU", "N26"). */
  broker?: string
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
/**
 * A number as a model may write it: 37776.78, "37 776.78", "1.234,56" or "1,234.56": the last separator is the decimal
 * one, unless it repeats ("1.234.567"). A lone one is decimal, as JSON's ("2.494" units, "0,685").
 */
export const num = (v: unknown) => {
  if (typeof v === 'number') return v
  const s = typeof v === 'string' ? v.replace(/[\s\u00a0\u202f']/g, '') : ''
  if (!/^[-+]?[\d.,]+$/.test(s)) return NaN
  const dec = Math.max(s.lastIndexOf(','), s.lastIndexOf('.'))
  if (dec < 0) return Number(s)
  if (s.indexOf(s[dec]!) !== dec) return Number(s.replace(/[.,]/g, ''))
  return Number(`${s.slice(0, dec).replace(/[.,]/g, '')}.${s.slice(dec + 1)}`)
}
const TICKER = /^[A-Z0-9][A-Z0-9.-]{0,11}$/
/** A position's key: its ISIN and, for units still to vest, the day (one per tranche). */
export const positionKey = (p: Pick<Position, 'isin' | 'vests'>) => `${p.isin}|${p.vests ?? ''}`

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
    const ticker = String(h?.symbol ?? '').trim().toUpperCase()
    const currency = cur(h?.currency)
    const quantity = units(num(h?.quantity))
    const price = h?.price == null ? undefined : unitPrice(num(h.price), currency)
    // A value in another currency (shares priced in dollars, valued in euros) can't be checked against the price: left out.
    const value = h?.value == null || (h?.valueCurrency && cur(h.valueCurrency) !== currency) ? undefined : toMinor(num(h.value), currency)
    const cost = h?.costBasis == null ? undefined : toMinor(num(h.costBasis), currency)
    const vests = h?.vests == null ? undefined : String(h.vests)
    const label = `Posición ${i + 1} (${isin || ticker || 'sin ISIN'})`
    // An ISIN when it's right; else the ticker (stock plans list shares by it).
    const key = isIsin(isin) ? isin : TICKER.test(ticker) ? ticker : ''
    if (isin && !isIsin(isin)) problems.push(`${label}: el ISIN no es válido`)
    if (!key) { if (!isin) problems.push(`${label}: sin ISIN ni ticker`); continue }
    if (!(quantity > 0)) { problems.push(`${label}: sin número de títulos`); continue }
    if (price !== undefined && Number.isNaN(price)) { problems.push(`${label}: precio no válido`); continue }
    if (value !== undefined && Number.isNaN(value)) { problems.push(`${label}: valor no válido`); continue }
    if (cost !== undefined && !(cost >= 0)) { problems.push(`${label}: base de coste no válida`); continue }
    if (vests !== undefined && (!DAY.test(vests) || Number.isNaN(Date.parse(vests)))) { problems.push(`${label}: fecha de consolidación no válida`); continue }
    if (price !== undefined && value !== undefined && !near(worth(quantity, price), value, 0.01)) problems.push(`${label}: ${quantity} títulos a ${price / 100} no son ${value / 100}`)
    positions.push({
      isin: key, ...(TICKER.test(ticker) && { symbol: ticker }), name: String(h?.name || key).trim().slice(0, 120), quantity, price, value, currency,
      ...(cost !== undefined && { avgCost: Math.round(cost / quantity * 1e4) / 1e4 }), ...(vests && { vests })
    })
  }
  merge(positions, problems)
  const statementDate = DAY.test(String(j?.statementDate)) ? String(j.statementDate) : undefined
  if (positions.length && !statementDate) problems.push('Hay posiciones pero no la fecha a la que se refieren (statementDate)')
  // A total in another currency than the positions' (a dollar plan's euro total) isn't compared, nor kept.
  const sameCurrency = !j?.totalCurrency || cur(j.totalCurrency) === cur(positions[0]?.currency)
  const totalValue = j?.totalValue == null || !sameCurrency ? undefined : toMinor(num(j.totalValue), cur(positions[0]?.currency))
  const sumOf = (ps: Position[]) => ps.reduce((s, p) => s + (p.value ?? worth(p.quantity, p.price ?? 0)), 0)
  // The total is the vested positions' (the prompt asks for that); a statement whose total takes in the unvested too is fine.
  const vested = sumOf(positions.filter(p => !p.vests)), all = sumOf(positions)
  if (totalValue !== undefined && !Number.isNaN(totalValue) && positions.length && !near(vested, totalValue, 0.01) && !near(all, totalValue, 0.01)) {
    problems.push(`Las posiciones suman ${vested / 100} y el total del extracto es ${totalValue / 100}`)
  }
  const broker = String(j?.broker ?? '').trim().slice(0, 80) || undefined

  const rows: Omit<Incoming, 'externalId'>[] = []
  for (const [i, t] of (Array.isArray(j?.transactions) ? j.transactions : []).entries()) {
    const kind = KINDS.includes(t?.kind) ? t.kind as TxnKind : undefined
    const date = String(t?.date ?? '')
    const currency = cur(t?.currency)
    const amount = toMinor(num(t?.amount), currency)
    const typed = String(t?.isin ?? '').trim().toUpperCase()
    const ticker = String(t?.symbol ?? '').trim().toUpperCase()
    const isin = isIsin(typed) ? typed : TICKER.test(ticker) ? ticker : typed
    const quantity = t?.quantity == null ? undefined : units(num(t.quantity))
    const price = t?.price == null ? undefined : unitPrice(num(t.price), currency)
    const extra = [t?.fees, t?.taxes].map(v => v == null ? 0 : Math.abs(toMinor(num(v), currency))).reduce((a, b) => a + (Number.isNaN(b) ? 0 : b), 0)
    const label = `Operación ${i + 1} (${date || 'sin fecha'})`
    if (!kind) { problems.push(`${label}: tipo no válido`); continue }
    if (!DAY.test(date) || Number.isNaN(Date.parse(date))) { problems.push(`${label}: fecha no válida`); continue }
    if (Number.isNaN(amount) || !amount) { problems.push(`${label}: importe no válido`); continue }
    if (typed && !isIsin(typed)) problems.push(`${label}: el ISIN ${typed} no es válido`)
    if (isin === typed && typed && !isIsin(typed)) continue
    if ((kind === 'buy' || kind === 'sell') && (!isin || !(quantity! > 0))) { problems.push(`${label}: una compra o venta lleva ISIN (o ticker) y títulos`); continue }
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
  return { broker, statementDate: positions.length ? statementDate : undefined, totalValue: positions.length && !Number.isNaN(totalValue) ? totalValue : undefined, positions, transactions: keyTrades(rows), problems }
}

/**
 * The lots of one security (and vesting day) as one position, in place: units added up, the value and the cost when
 * every lot has them, the price when they agree. Lots priced differently were given their purchase price, not the
 * statement's: said, so the retry asks for the market price.
 */
function merge(positions: Position[], problems: string[]) {
  const byKey = new Map<string, Position[]>()
  for (const p of positions) byKey.set(positionKey(p), [...(byKey.get(positionKey(p)) ?? []), p])
  const out: Position[] = []
  for (const lots of byKey.values()) {
    const [first] = lots
    if (lots.length === 1) { out.push(first!); continue }
    const quantity = units(lots.reduce((n, p) => n + p.quantity, 0))
    const all = <K extends keyof Position>(k: K) => lots.every(p => p[k] !== undefined)
    const prices = new Set(lots.map(p => p.price))
    if (prices.size > 1) problems.push(`Los ${lots.length} lotes de ${first!.isin} tienen precios distintos: da en price el precio de mercado a la fecha del extracto, el mismo en todos`)
    const value = all('value') ? lots.reduce((n, p) => n + p.value!, 0) : undefined
    const cost = all('avgCost') ? lots.reduce((n, p) => n + p.avgCost! * p.quantity, 0) : undefined
    out.push({
      ...first!, quantity, value,
      price: prices.size === 1 ? first!.price : value !== undefined ? Math.round(value / quantity * 1e4) / 1e4 : lots.at(-1)!.price,
      avgCost: cost === undefined ? undefined : Math.round(cost / quantity * 1e4) / 1e4
    })
    if (out.at(-1)!.avgCost === undefined) delete out.at(-1)!.avgCost
  }
  positions.splice(0, positions.length, ...out)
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
    broker: latest?.broker ?? rs.find(r => r.broker)?.broker,
    statementDate: latest?.statementDate, totalValue: latest?.totalValue, positions: latest?.positions ?? [],
    transactions: [...byKey.values()].sort((a, b) => a.bookingDate.localeCompare(b.bookingDate)),
    problems: rs.flatMap(r => r.problems)
  }
}

/**
 * What a portfolio holds: a statement's positions (none: nothing) and every trade after its day on top. A buy adds its
 * units at what it cost (its amount, fees included: the average cost moves); a sell takes units away at the average
 * cost. A security sold out is gone. Without a statement, the trades from the first. Units still to vest stay as the
 * statement said them (a trade is in the vested ones).
 */
export function positionsFrom(base: { asOf: string, positions: Position[] } | undefined, trades: Pick<Incoming, 'kind' | 'bookingDate' | 'isin' | 'quantity' | 'price' | 'amount' | 'currency' | 'description'>[]) {
  const out = new Map<string, Position>((base?.positions ?? []).map(p => [positionKey(p), { ...p }]))
  const after = trades.filter(t => (t.kind === 'buy' || t.kind === 'sell') && t.isin && t.quantity && (!base || t.bookingDate > base.asOf))
    .sort((a, b) => a.bookingDate.localeCompare(b.bookingDate))
  for (const t of after) {
    const p = out.get(positionKey({ isin: t.isin! })) ?? { isin: t.isin!, name: t.description.replace(/^\S+ · /, '').replace(/ \([A-Z0-9]{12}\)$/, ''), quantity: 0, currency: t.currency, avgCost: 0 }
    if (t.kind === 'buy') {
      const q = units(p.quantity + t.quantity!)
      // The average cost holds only while every unit's cost is known.
      p.avgCost = p.avgCost === undefined ? undefined : Math.round((p.avgCost * p.quantity + Math.abs(t.amount)) / q * 1e4) / 1e4
      p.quantity = q
    } else p.quantity = units(p.quantity - t.quantity!)
    if (t.price) p.price = t.price
    p.value = undefined // the statement's value was for its units
    out.set(positionKey(p), p)
  }
  return [...out.values()].filter(p => p.quantity > 1e-8)
}

/** Positions → the holdings stored for a portfolio, priced by their statement or last trade (Yahoo's comes later). */
export function holdingsOf(positions: Position[], o: { asOf: string, source: string, pricedAt: string }): Omit<PortfolioHolding, 'id' | 'account'>[] {
  return positions.map((p) => {
    const price = p.price ?? (p.value !== undefined ? Math.round(p.value / p.quantity * 1e4) / 1e4 : 0)
    return {
      isin: p.isin, symbol: p.symbol, name: p.name, quantity: p.quantity, avgCost: p.avgCost, price, value: p.value ?? worth(p.quantity, price),
      currency: p.currency, asOf: o.asOf, source: o.source, priceSource: 'statement' as const, pricedAt: o.pricedAt, vests: p.vests
    }
  })
}

/** Account numbers, ids and references out of a broker document's text before it leaves the app (with redactIds). */
export const redactAccounts = (text: string) => text
  .replace(/((?:securities account|account number|customer number|statement number|reference|cuenta de valores|n[uú]mero de (?:cuenta|cliente|extracto|referencia)|depotnummer|depot|referencia)\s*(?:no\.?|n[ºo°]\.?)?\s*:?\s*)[A-Z0-9][\w/-]{3,}/gi, '$1[ID]')
  .replace(/\b[A-Z0-9]{8,}\b/g, s => isIsin(s) || (s.match(/\d/g) || []).length < 6 ? s : '[ID]')

