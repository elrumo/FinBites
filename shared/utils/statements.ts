// Bank statements a user downloads → movements (money.ts Incoming), with what's wrong with any row. Pure: the server
// reads uploads with it, and Lite (later) can in the browser.
// - Norma 43 (AEB cuaderno 43): the fixed-width statement nearly every Spanish bank exports ("Descargar en formato
//   Norma 43 / N43 / Cuaderno 43"). It carries the account, the opening and closing balance and every movement.
// - CSV: any bank's, with the columns found by their names (Spanish or English) or chosen by the user, and presets
//   for the formats we know (N26, DEGIRO's Account.csv).
// - PDF: read by the server's AI page by page (server/utils/imports.ts); what it reads is checked here like the rest.
import { fmtMoney, toMinor, keyRows, type AccountType, type Incoming, type Txn, type TxnKind } from './money'

export type Parsed = {
  rows: Incoming[]
  problems: string[]
  /** What the statement says about its account, when it says it (Norma 43). */
  account?: { bank: string, mask: string, currency: string, name: string, from: string, to: string, opening: number, closing: number, type?: AccountType }
}

// ---------------------------------------------------------------------------------------------------- Norma 43

const ISO_NUMERIC: Record<string, string> = { '978': 'EUR', '840': 'USD', '826': 'GBP', '756': 'CHF', '392': 'JPY', '124': 'CAD', '036': 'AUD', '752': 'SEK', '578': 'NOK', '208': 'DKK', '985': 'PLN' }
// Concepto común → what kind of movement it is (the rest are payments). 09 (bolsa) is a buy or a sale by its sign.
const N43_KIND: Record<string, TxnKind> = { '08': 'dividend' }

/** YYMMDD → YYYY-MM-DD (the format has two-digit years: 70–99 are 19xx). */
const n43Date = (s: string) => /^\d{6}$/.test(s) && s !== '000000' ? `${Number(s.slice(0, 2)) >= 70 ? '19' : '20'}${s.slice(0, 2)}-${s.slice(2, 4)}-${s.slice(4, 6)}` : ''

export const isNorma43 = (text: string) => /^11\d{18}\d{12}[12]\d{14}\d{3}/.test(text.replace(/^﻿/, ''))

/**
 * A Norma 43 file → its movements. A file may hold several accounts: `pick` says which (its last 4 digits), else the
 * first, and `accounts` lists them all. Amounts have 2 decimals; 1 = debe (out), 2 = haber (in).
 */
export function parseNorma43(text: string, pick?: string): Parsed & { accounts: string[] } {
  const lines = text.replace(/^﻿/, '').split(/\r?\n/).filter(l => l.trim())
  const accounts: string[] = []
  const problems: string[] = []
  const rows: (Omit<Incoming, 'externalId'> & { reference: string })[] = []
  let account: Parsed['account'], current = false, last: (typeof rows)[number] | undefined
  for (const [i, l] of lines.entries()) {
    const type = l.slice(0, 2)
    if (type === '11') {
      const mask = l.slice(16, 20)
      accounts.push(mask)
      current = !account && (!pick || pick === mask)
      if (!current) continue
      const currency = ISO_NUMERIC[l.slice(47, 50)]
      if (!currency) problems.push(`Divisa ${l.slice(47, 50)} desconocida: se toma EUR`)
      const sign = l[32] === '1' ? -1 : 1
      account = { bank: l.slice(2, 6), mask, currency: currency || 'EUR', name: l.slice(51, 77).trim(), from: n43Date(l.slice(20, 26)), to: n43Date(l.slice(26, 32)), opening: sign * Number(l.slice(33, 47)), closing: NaN }
    } else if (!current) {
      continue
    } else if (type === '22') {
      const date = n43Date(l.slice(10, 16))
      const amount = (l[27] === '1' ? -1 : 1) * Number(l.slice(28, 42))
      if (!date || !Number.isFinite(amount)) { problems.push(`Línea ${i + 1}: movimiento ilegible`); last = undefined; continue }
      const common = l.slice(22, 24)
      const kind: TxnKind = common === '09' ? (amount < 0 ? 'buy' : 'sell') : common === '17' ? (amount < 0 ? 'fee' : 'interest') : N43_KIND[common] || 'payment'
      // The reference fields are the bank's: often a card number, a receipt or nothing. The text comes in records 23.
      last = { kind, status: 'booked', amount, currency: account!.currency, bookingDate: date, valueDate: n43Date(l.slice(16, 22)) || undefined, description: '', counterparty: '', reference: `${l.slice(42, 52).trim()} ${l.slice(52, 64).trim()} ${l.slice(64, 80).trim()}`.trim() }
      rows.push(last)
    } else if (type === '23' && last) {
      const text = `${l.slice(4, 42).trim()} ${l.slice(42, 80).trim()}`.trim()
      // 01 is usually who or what; the rest add to it.
      if (l.slice(2, 4) === '01' && !last.counterparty) last.counterparty = l.slice(4, 42).trim()
      last.description = `${last.description} ${text}`.trim()
    } else if (type === '24' && last) {
      const currency = ISO_NUMERIC[l.slice(4, 7)]
      if (currency) last.original = { amount: Math.sign(last.amount) * Number(l.slice(7, 21)), currency }
    } else if (type === '33') {
      account!.closing = (l[58] === '1' ? -1 : 1) * Number(l.slice(59, 73))
      current = false
    }
  }
  if (!account) return { rows: [], problems: [pick ? `No hay ninguna cuenta acabada en ${pick} en el fichero` : 'No es un fichero Norma 43'], accounts }
  // The statement checks itself: the opening balance plus its movements is the closing one.
  const total = rows.reduce((s, r) => s + r.amount, 0)
  if (Number.isFinite(account.closing) && account.opening + total !== account.closing) problems.push('El saldo final no cuadra con los movimientos: puede faltar alguno')
  return { account, accounts, problems, rows: keyRows(rows.map(({ reference, ...r }) => ({ ...r, description: r.description || reference || 'Movimiento' }))) }
}

// ---------------------------------------------------------------------------------------------------- CSV

/** CSV text → rows of cells, one per line (a blank line is ['']). Quotes, quoted separators and line breaks, "" inside quotes; the separator is guessed. */
export function parseCsv(text: string, sep?: string): string[][] {
  text = text.replace(/^﻿/, '')
  sep ??= guessSeparator(text)
  const rows: string[][] = []
  let row: string[] = [], cell = '', quoted = false
  for (let i = 0; i < text.length; i++) {
    const c = text[i]!
    if (quoted) {
      if (c === '"' && text[i + 1] === '"') { cell += '"'; i++ }
      else if (c === '"') quoted = false
      else cell += c
    } else if (c === '"' && !cell.trim()) { quoted = true; cell = '' }
    else if (c === sep) { row.push(cell); cell = '' }
    else if (c === '\n' || c === '\r') {
      if (c === '\r' && text[i + 1] === '\n') i++
      row.push(cell); cell = ''
      rows.push(row.map(x => x.trim())) // blank lines too, so a row's index is its line in the file
      row = []
    } else cell += c
  }
  row.push(cell)
  if (row.some(x => x.trim())) rows.push(row.map(x => x.trim()))
  return rows
}

function guessSeparator(text: string) {
  const head = text.split(/\r?\n/).slice(0, 15).join('\n').replace(/"[^"]*"/g, '')
  return [';', '\t', ',', '|'].map(s => [s, head.split(s).length] as const).sort((a, b) => b[1] - a[1])[0]![0]
}

/** Which column holds what. Indexes into the header row; `amount`, or `debit` and/or `credit` (Cargo / Abono). */
export type CsvMapping = {
  header: number
  date: number
  valueDate?: number
  description: number
  counterparty?: number
  amount?: number
  debit?: number
  credit?: number
  currency?: number
  /** Currency of every row when no column says it. */
  defaultCurrency?: string
  decimal: '.' | ','
  dates: 'dmy' | 'mdy' | 'ymd'
  /** A preset that also says each row's kind. */
  preset?: 'n26' | 'degiro'
  /** The amount column has what's spent as positive and what comes in as negative (a card's file: Amex's). */
  negate?: boolean
}

const COLUMNS: Record<Exclude<keyof CsvMapping, 'header' | 'decimal' | 'dates' | 'preset' | 'defaultCurrency' | 'negate'>, RegExp> = {
  date: /^(fecha( de)?( (operaci[oó]n|contable|movimiento|reserva))?|f\.? ?(operaci[oó]n|contable)|date|booking date|transaction date|datum|buchungstag)$/i,
  valueDate: /^(fecha( de)? valor|f\.? ?valor|value date|valuta|wertstellung)$/i,
  description: /^(concepto|descripci[oó]n|description|payment reference|detalle|movimiento|observaciones|referencia|verwendungszweck|reference|memo)$/i,
  counterparty: /^(beneficiario|ordenante|beneficiario ?\/ ?ordenante|payee|partner name|comercio|merchant|contraparte|counterparty|name|empf[aä]nger)$/i,
  amount: /^(importe( \(?eur\)?)?|amount( \(eur\))?|cantidad|variaci[oó]n|change|betrag)$/i,
  debit: /^(cargo|cargos|debe|debit|salidas?|gastos?)$/i,
  credit: /^(abono|abonos|haber|credit|entradas?|ingresos?)$/i,
  currency: /^(divisa|moneda|currency|w[aä]hrung)$/i
}

/** Amex's export, in Spanish or English: its column of how a charge shows on the statement. */
const AMEX = /^(aparece en su estado de cuenta como|appears on your statement as)$/i

/**
 * The header row (among the first 25: many banks put a title and the account first) and the columns in it, guessed.
 * `card`: the file goes into a credit card, whose movements are mostly purchases, so one amount column that is mostly
 * positive has the signs the other way round (as Amex's always has).
 */
export function guessMapping(rows: string[][], card = false): CsvMapping | undefined {
  for (let h = 0; h < Math.min(rows.length, 25); h++) {
    const cells = rows[h]!.map(c => c.replace(/\s+/g, ' ').trim())
    const find = (re: RegExp) => { const i = cells.findIndex(c => re.test(c)); return i < 0 ? undefined : i }
    const m = Object.fromEntries(Object.entries(COLUMNS).map(([k, re]) => [k, find(re)])) as Partial<CsvMapping>
    if (m.date === undefined || (m.amount === undefined && m.debit === undefined && m.credit === undefined)) continue
    if (m.description === undefined) m.description = m.counterparty ?? cells.findIndex((_, i) => i !== m.date && i !== m.amount)
    const body = rows.slice(h + 1, h + 60)
    const preset = cells.includes('Partner Iban') || cells.includes('Partner Name') ? 'n26' : cells.includes('ISIN') && cells.some(c => /^(Producto|Product)$/.test(c)) ? 'degiro' : undefined
    // DEGIRO puts the change's currency in "Variación" and its amount in the unnamed column after it.
    if (preset === 'degiro' && m.amount !== undefined) { m.currency = m.amount; m.amount += 1 }
    const decimal = guessDecimal(body, [m.amount, m.debit, m.credit])
    const negate = spentPositive(rows, { ...m, header: h, decimal }, card)
    return { header: h, decimal, dates: guessDates(body.map(r => r[m.date!] || '')), ...m, preset, ...(negate && { negate }) } as CsvMapping
  }
}

/**
 * Whether a file's amount column has what's spent as positive: Amex's (by its column of how a charge shows), or a
 * card's that is mostly positive (a card's movements are mostly purchases).
 */
function spentPositive(rows: string[][], m: Pick<CsvMapping, 'header' | 'amount' | 'decimal'>, card: boolean) {
  if (m.amount === undefined) return false
  if (rows[m.header]?.some(c => AMEX.test(c.replace(/\s+/g, ' ').trim()))) return true
  const signs = rows.slice(m.header + 1, m.header + 60).map(r => Math.sign(toMinor(r[m.amount!] || '', 'EUR', m.decimal) || 0))
  return card && signs.filter(x => x > 0).length > signs.filter(x => x < 0).length
}

function guessDecimal(rows: string[][], cols: (number | undefined)[]): '.' | ',' {
  let comma = 0, dot = 0
  for (const r of rows) for (const c of cols) {
    const v = c === undefined ? '' : r[c] || ''
    if (/,\d{1,2}-?$/.test(v)) comma++
    else if (/\.\d{1,2}-?$/.test(v)) dot++
  }
  return comma > dot ? ',' : '.'
}

function guessDates(values: string[]): CsvMapping['dates'] {
  if (values.some(v => /^\d{4}[-/.]/.test(v))) return 'ymd'
  // A first part over 12 is a day; a second over 12 means month first.
  return values.some(v => Number(v.split(/[-/.]/)[1]) > 12) ? 'mdy' : 'dmy'
}

/** "15/03/2026", "2026-03-15", "15.03.26"… → YYYY-MM-DD, or '' if it isn't a date. */
export function readDate(value: string, order: CsvMapping['dates']) {
  const parts = value.trim().split(/[\sT]/)[0]!.split(/[-/.]/)
  if (parts.length !== 3) return ''
  let [y, m, d] = order === 'ymd' ? parts : order === 'mdy' ? [parts[2], parts[0], parts[1]] : [parts[2], parts[1], parts[0]]
  if (y!.length === 2) y = `20${y}`
  const iso = `${y}-${m!.padStart(2, '0')}-${d!.padStart(2, '0')}`
  return /^\d{4}-\d{2}-\d{2}$/.test(iso) && !Number.isNaN(Date.parse(iso)) && new Date(iso).toISOString().startsWith(iso) ? iso : ''
}

/** What a DEGIRO cash movement is, from its description (Spanish or English). */
function degiroKind(text: string, amount: number): TxnKind {
  if (/retenci[oó]n|withholding|impuesto|tax/i.test(text)) return 'tax'
  if (/dividendo|dividend/i.test(text)) return 'dividend'
  if (/inter[eé]s|interest/i.test(text)) return 'interest'
  if (/comisi[oó]n|costes|coste de|fee|commission|transaction (and\/or third )?costs?/i.test(text)) return 'fee'
  if (/^compra|^buy/i.test(text)) return 'buy'
  if (/^venta|^sell/i.test(text)) return 'sell'
  return amount < 0 && /transfer|ingreso|deposit|retirada|withdraw/i.test(text) ? 'transfer' : 'payment'
}

/** The rows of a CSV, with a mapping (guessMapping's or the user's), → movements. Rows that can't be read are skipped and said. */
export function readCsv(rows: string[][], m: CsvMapping, currency = 'EUR'): Parsed {
  const problems: string[] = []
  const out: Omit<Incoming, 'externalId'>[] = []
  const cell = (r: string[], i?: number) => i === undefined ? '' : (r[i] || '').trim()
  for (const [n, r] of rows.slice(m.header + 1).entries()) {
    const line = m.header + n + 2
    if (!r.some(Boolean)) continue
    const date = readDate(cell(r, m.date), m.dates)
    const cur = (cell(r, m.currency) || m.defaultCurrency || currency).toUpperCase()
    let amount = NaN
    if (m.amount !== undefined) {
      amount = toMinor(cell(r, m.amount), cur, m.decimal)
      if (m.negate && amount) amount = -amount
    } else {
      const debit = cell(r, m.debit), credit = cell(r, m.credit)
      // A debit column may hold the amount with or without its minus sign: out is always negative.
      amount = debit ? -Math.abs(toMinor(debit, cur, m.decimal)) : credit ? Math.abs(toMinor(credit, cur, m.decimal)) : NaN
    }
    if (!date && !cell(r, m.date) && Number.isNaN(amount)) continue // a blank or a totals line
    if (!date) { problems.push(`Línea ${line}: fecha «${cell(r, m.date)}» no válida`); continue }
    if (Number.isNaN(amount)) { problems.push(`Línea ${line}: importe no válido`); continue }
    if (m.preset === 'degiro' && !amount) continue // DEGIRO lists money-market sweeps of 0
    const description = cell(r, m.description) || cell(r, m.counterparty) || 'Movimiento'
    out.push({
      kind: m.preset === 'degiro' ? degiroKind(description, amount) : 'payment',
      status: 'booked',
      amount,
      currency: /^[A-Z]{3}$/.test(cur) ? cur : currency,
      bookingDate: date,
      valueDate: readDate(cell(r, m.valueDate), m.dates) || undefined,
      description: description.slice(0, 300),
      counterparty: m.counterparty !== m.description ? cell(r, m.counterparty).slice(0, 120) : ''
    })
  }
  if (problems.length > 20) problems.splice(20, problems.length, `… y ${problems.length - 20} líneas más`)
  return { rows: keyRows(out), problems }
}

/** Any statement's text → its movements: Norma 43 when it is one, else CSV with the mapping given or guessed. */
// ---------------------------------------------------------------------------------------------------- PDF (read by AI)

/**
 * Account and card numbers out of a statement's text before it goes to the AI (the movements don't need them). An ISIN
 * (a security, 12 characters; an IBAN has 15 or more) stays: a broker's statement is about them.
 */
export const redactStatement = (text: string) => text
  .replace(/\b(?![A-Z]{2}[A-Z0-9]{9}\d\b)[A-Z]{2}\d{2}(?: ?[A-Z0-9*]{4}){2,7}(?: ?[A-Z0-9*]{1,3})?\b/g, '[IBAN]')
  .replace(/\b(?:\d{4}[ -]?){3}\d{4}\b/g, '[TARJETA]')
  .replace(/\b\d{10,}\b/g, '[NÚMERO]')

/**
 * Some pages of a PDF statement as the model read them: `rows` of `{ date, valueDate?, description, counterparty?,
 * amount, currency?, original?: { amount, currency } }`; `card` when it's a credit card's.
 */
export type AiStatementPart = { name?: unknown, card?: unknown, broker?: unknown, currency?: unknown, opening?: unknown, closing?: unknown, rows?: unknown }

/**
 * A PDF statement's parts, as the model read them → movements, checked like any other statement's: a row whose
 * date or amount doesn't parse is left out and said. When the statement gives its closing balance (one currency),
 * that is the account's balance; with the opening one too, the movements must take one to the other, else
 * something was missed or read twice, and it's said. A card's statement prints what's owed without a sign: its
 * balances count as debts, and a reading with every sign backwards is turned round.
 */
export function fromAiStatement(parts: AiStatementPart[], currency = 'EUR'): Parsed & { format: 'pdf' } {
  const problems: string[] = []
  const out: Omit<Incoming, 'externalId'>[] = []
  const cur = (v: unknown) => typeof v === 'string' && /^[A-Za-z]{3}$/.test(v.trim()) ? v.trim().toUpperCase() : undefined
  const day = (v: unknown) => typeof v === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(v) && !Number.isNaN(Date.parse(v)) ? v : ''
  const money = (v: unknown, c: string) => typeof v === 'number' || (typeof v === 'string' && v.trim()) ? toMinor(v as string | number, c) : NaN
  const main = parts.map(p => cur(p.currency)).find(Boolean) || currency
  const card = parts.some(p => p.card === true)
  let n = 0
  for (const p of parts) {
    for (const r of (Array.isArray(p.rows) ? p.rows : []) as any[]) {
      n++
      const c = cur(r?.currency) || main
      const date = day(r?.date), amount = money(r?.amount, c)
      const description = String(r?.description ?? '').replace(/\s+/g, ' ').trim()
      if (!date || !Number.isFinite(amount) || !description) {
        problems.push(`Movimiento ${n}: ${!date ? 'la fecha' : !Number.isFinite(amount) ? 'el importe' : 'el concepto'} no se entiende`)
        continue
      }
      // A payment abroad: what it was there, with the movement's sign (statements print it bare).
      const oc = cur(r?.original?.currency), oa = oc && oc !== c ? Math.abs(money(r.original.amount, oc)) : NaN
      out.push({
        kind: 'payment', status: 'booked', amount, currency: c, bookingDate: date, valueDate: day(r?.valueDate) || undefined,
        description: description.slice(0, 300), counterparty: String(r?.counterparty ?? '').replace(/\s+/g, ' ').trim().slice(0, 120),
        ...(oa ? { original: { amount: amount < 0 ? -oa : oa, currency: oc! } } : {})
      })
    }
  }
  const dates = out.map(r => r.bookingDate).sort()
  const opening = money(parts.map(p => p.opening).find(v => v != null && v !== ''), main)
  const closing = money(parts.map(p => p.closing).findLast(v => v != null && v !== ''), main)
  let account: Parsed['account']
  if (out.every(r => r.currency === main) && Number.isFinite(closing)) {
    const sum = out.reduce((s, r) => s + r.amount, 0)
    // The balances as read, or both the other way round (a card's debt printed as a plain number).
    const sign = !Number.isFinite(opening) ? (card ? -Math.sign(closing) || 1 : 1) : opening + sum === closing ? 1 : sum - opening === -closing ? -1 : 0
    if (!sign) {
      problems.push(`Los movimientos suman ${fmtMoney(sum, main, true)}, pero el saldo pasa de ${fmtMoney(opening, main)} a ${fmtMoney(closing, main)}: puede faltar o sobrar alguno`)
    } else {
      let close = closing * sign, open = Number.isFinite(opening) ? opening * sign : close - sum
      // ponytail: a card in credit the whole period reads as every sign backwards; rare enough to take that bet.
      if (card && Number.isFinite(opening) && Math.min(open, close) >= 0 && Math.max(open, close) > 0) {
        for (const r of out) Object.assign(r, { amount: -r.amount }, r.original && { original: { ...r.original, amount: -r.original.amount } })
        open = -open
        close = -close
      }
      const name = String(parts.map(p => p.name).find(v => typeof v === 'string' && v.trim()) ?? '').replace(/\s+/g, ' ').trim().slice(0, 80)
      account = { bank: '', mask: '', name, currency: main, from: dates[0] || '', to: dates.at(-1) || '', opening: open, closing: close, ...(card ? { type: 'card' as const } : {}) }
    }
  }
  if (!out.length && !problems.length) problems.push('No encuentro movimientos en el PDF')
  return { format: 'pdf', rows: keyRows(out), problems, account }
}

export function parseStatement(text: string, options: { mapping?: CsvMapping, account?: string, currency?: string, card?: boolean } = {}): Parsed & { format: 'n43' | 'csv', mapping?: CsvMapping, header?: string[], accounts?: string[] } {
  if (isNorma43(text)) return { format: 'n43', ...parseNorma43(text, options.account) }
  const rows = parseCsv(text)
  let mapping = options.mapping ?? guessMapping(rows, options.card)
  // Columns sent back without saying which way round the amounts are (the app dropped `negate` up to build 16) are
  // read as the guess would.
  if (options.mapping && options.mapping.negate === undefined) {
    const { negate, ...m } = options.mapping
    mapping = spentPositive(rows, m, !!options.card) ? { ...m, negate: true } : m
  }
  if (!mapping) return { format: 'csv', rows: [], problems: ['No encuentro las columnas de fecha e importe: elígelas tú'], header: rows[0] }
  return { format: 'csv', mapping, header: rows[mapping.header], ...readCsv(rows, mapping, options.currency) }
}

/** A statement file's bytes → text: UTF-8, or Windows-1252 (what most Spanish banks still write) when it isn't. */
export function statementText(bytes: Uint8Array) {
  try { return new TextDecoder('utf-8', { fatal: true }).decode(bytes) } catch { return new TextDecoder('windows-1252').decode(bytes) }
}

// ---------------------------------------------------------------------------------------------------- Read backwards

/**
 * A movement stored with its sign the wrong way round (a card's file read before `negate`, or a PDF line misread) →
 * the fields that put it right: its amount and what it was abroad the other way, and a statement's key (keyOf) with
 * them, so importing that statement again finds it instead of adding it twice. A bank's own id stays.
 */
export function turnedRound(t: Pick<Incoming, 'amount' | 'original' | 'externalId' | 'bookingDate'>) {
  const key = `${t.bookingDate}|${t.amount}|`
  return {
    amount: -t.amount,
    ...(t.original && { original: { ...t.original, amount: -t.original.amount } }),
    ...(t.externalId?.startsWith(key) && { externalId: `${t.bookingDate}|${-t.amount}|${t.externalId.slice(key.length)}` })
  }
}

/**
 * Statements stored in a card the wrong way round: an import into one of `cards` with more money in than out, which a
 * card's purchases never give (5 movements or more). Each with its movements' ids and days, newest first.
 */
export function backwardsImports(ts: Pick<Txn, 'id' | 'account' | 'amount' | 'importId' | 'bookingDate'>[], cards: Set<string>) {
  const by = new Map<string, typeof ts>()
  for (const t of ts) if (t.importId && cards.has(t.account)) by.set(t.importId, [...(by.get(t.importId) || []), t])
  return [...by].filter(([, l]) => l.length >= 5 && l.filter(t => t.amount > 0).length > l.filter(t => t.amount < 0).length)
    .map(([importId, l]) => {
      const days = l.map(t => t.bookingDate).sort()
      return { importId, account: l[0]!.account, ids: l.map(t => t.id), from: days[0]!, to: days.at(-1)! }
    })
    .sort((a, b) => b.to.localeCompare(a.to))
}
