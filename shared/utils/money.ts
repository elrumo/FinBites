// Accounts and their movements: bank accounts, cards, wallets and brokers, connected (Enable Banking, brokers) or kept
// by hand and filled from statements (statements.ts). Pure, so the server, the browser and (later) the Swift app work
// the same figures out the same way.
//
// Money is an integer of the currency's minor unit (cents for EUR) with its currency, never a float of euros: sums of
// thousands of movements stay exact. Signs: a movement is + into the account and − out of it; a card or a loan has a
// negative balance (what is owed).

export type AccountType = 'checking' | 'savings' | 'card' | 'brokerage' | 'wallet' | 'loan' | 'cash'
export const ACCOUNT_TYPES: Record<AccountType, { label: string, icon: string }> = {
  checking: { label: 'Cuenta corriente', icon: 'i-lucide-landmark' },
  savings: { label: 'Ahorro', icon: 'i-lucide-piggy-bank' },
  card: { label: 'Tarjeta de crédito', icon: 'i-lucide-credit-card' },
  brokerage: { label: 'Inversión', icon: 'i-lucide-chart-line' },
  wallet: { label: 'Monedero', icon: 'i-lucide-wallet' },
  loan: { label: 'Préstamo', icon: 'i-lucide-hand-coins' },
  cash: { label: 'Efectivo', icon: 'i-lucide-banknote' }
}

/** A card or a loan: its balance is what's owed, negative. */
export const owes = (type?: AccountType) => type === 'card' || type === 'loan'

export type Account = {
  id: string
  /** BankConnection it comes from; none for an account kept by hand. */
  connection?: string
  provider: string
  name: string
  /** The user's own name for it, shown instead of `name`. */
  customName?: string
  type: AccountType
  currency: string
  /** The end of its IBAN or card number (never the whole of it). */
  mask?: string
  institution?: { name: string, logo?: string }
  /** Minor units; null when nothing has said it yet, or when the account holds several currencies (`balances`). */
  balance: number | null
  /** A multi-currency account (PayPal, Wise; its bank says XXX): what it holds in each currency, minor units. */
  balances?: { currency: string, amount: number }[]
  available?: number | null
  /** When the bank or the statement said the balance (not when we last looked). */
  balanceAt?: string
  inNetWorth: boolean
  hidden: boolean
  archived: boolean
  /** A portfolio's (type brokerage) cash account: where its buys are paid from and its dividends paid into. */
  cashAccount?: string
  /** The user chose its type (a bank's account otherwise gets the bank's, or a card for an issuer like Amex). */
  typeByUser?: boolean
  /** A card's: the account that paid it last and when (analysis.ts cardPayers), for its next charge (nextCharge). */
  repay?: { from: string, last: string }
  /** The statements (and broker's PDFs) imported into it, newest first: the documents of Documentos. */
  imports?: AccountImport[]
  updatedAt?: string
}

/**
 * A file imported into an account. `id` is the `importId` its new movements carry (older broker imports have none:
 * their movements can't be told apart). `stored`: where its files were kept (payslips.ts storePdf; a broker's import
 * can have several), all of `type`; none for imports from before files were kept, or a broker's sent by the Apple app.
 * `broker`: a broker's or a stock plan's PDFs, read whole.
 */
export type AccountImport = {
  at: string, fileName: string, imported: number, skipped: number, id?: string, created?: boolean, broker?: boolean,
  stored?: { pdfKey?: string, file?: { name: string }, fileName: string }[], type?: string
}
/** An import's id in Documentos: its `importId`, or when it was made (an older one without). */
export const importKey = (i: Pick<AccountImport, 'id' | 'at'>) => i.id || i.at

export type TxnKind = 'payment' | 'transfer' | 'buy' | 'sell' | 'dividend' | 'interest' | 'fee' | 'tax'
/** Each kind's name, a key for the web's t() (a movement's page, a security's page). */
export const KIND_LABELS: Record<TxnKind, string> = { payment: 'Pago o cobro', transfer: 'Transferencia propia', buy: 'Compra de valores', sell: 'Venta de valores', dividend: 'Dividendo', interest: 'Intereses', fee: 'Comisión', tax: 'Impuesto o retención' }
/** Who set a field: a user's choice is never overwritten by a sync, a rule or the AI. */
export type FieldSource = 'user' | 'rule' | 'ai' | 'provider'

/** A movement as a statement or a bank gives it, before it is stored. */
export type Incoming = {
  /** The provider's id, or `keyOf()` when it has none. Unique per account. */
  externalId: string
  kind: TxnKind
  status: 'booked' | 'pending'
  amount: number
  currency: string
  /** What it was in another currency (a card payment abroad). */
  original?: { amount: number, currency: string }
  /** YYYY-MM-DD */
  bookingDate: string
  /** When it happened, to the second (ISO, UTC), from a provider that says: Trade Republic. Banks give the day only. */
  bookedAt?: string
  valueDate?: string
  description: string
  counterparty: string
  isin?: string
  /** Units bought or sold (fractional shares have decimals). */
  quantity?: number
  /** Price per unit, in minor units (may have decimals: 2345.6789 is 23,456789 €). */
  price?: number
}

export type Txn = Incoming & {
  id: string
  account: string
  category?: string
  categorySource?: FieldSource
  /** Secondary categories (ids like `category`'s): «Suscripciones» and also «Tech», «Trabajo». Shown with it and found by
   *  them, but its money counts in `category` only. */
  subcategories?: string[]
  tags: string[]
  note: string
  importId?: string
  /** 'bank': brought by a bank's (or Trade Republic's) sync, kept after the bank is disconnected. Older ones have none. */
  source?: 'bank'
  updatedAt?: string
  /** Not stored: in euros at its day's rate (inEuros), for a movement in another currency. */
  eur?: number
}

/** The categories everyone starts with. */
export const TXN_CATEGORIES: { id: string, label: string, icon: string }[] = [
  { id: 'vivienda', label: 'Vivienda', icon: 'i-lucide-house' },
  { id: 'supermercado', label: 'Supermercado', icon: 'i-lucide-shopping-basket' },
  { id: 'transporte', label: 'Transporte', icon: 'i-lucide-car' },
  { id: 'restaurantes', label: 'Restaurantes', icon: 'i-lucide-utensils' },
  { id: 'compras', label: 'Compras', icon: 'i-lucide-shopping-bag' },
  { id: 'ocio', label: 'Ocio', icon: 'i-lucide-ticket' },
  { id: 'suscripciones', label: 'Suscripciones', icon: 'i-lucide-repeat' },
  { id: 'salud', label: 'Salud', icon: 'i-lucide-heart-pulse' },
  { id: 'viajes', label: 'Viajes', icon: 'i-lucide-plane' },
  { id: 'ingresos', label: 'Ingresos', icon: 'i-lucide-arrow-down-left' },
  { id: 'transferencias', label: 'Transferencias', icon: 'i-lucide-arrow-left-right' },
  { id: 'ahorro', label: 'Ahorro', icon: 'i-lucide-piggy-bank' },
  { id: 'inversion', label: 'Inversión', icon: 'i-lucide-chart-line' },
  { id: 'impuestos', label: 'Impuestos', icon: 'i-lucide-landmark' },
  { id: 'otros', label: 'Otros', icon: 'i-lucide-circle-dashed' }
]

/** A category the user made («Mascotas»): spending, like the others but Ingresos, Transferencias, Ahorro and Inversión. */
export type UserCategory = { id: string, label: string, icon: string, color?: CategoryColor }

/** The colours a category of the user's may have; none: the app's accent, like the app's own. */
export const CATEGORY_COLORS = ['red', 'orange', 'yellow', 'green', 'mint', 'teal', 'cyan', 'blue', 'indigo', 'purple', 'pink', 'brown', 'gray'] as const
export type CategoryColor = typeof CATEGORY_COLORS[number]

/** A category's id from its name: «Mascotas y veterinario» → 'mascotas-y-veterinario'. */
export const categoryId = (label: string) => label.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 40).replace(/-+$/, '')

/**
 * The user's own categories as sent or stored → the ones kept: a name (up to 40 characters), its id, a Lucide icon
 * (`i-lucide-tag` by default) and a colour (CATEGORY_COLORS) if it has one. The id comes from the name, or is the one
 * sent: a renamed category keeps the id its movements are filed under. Neither its id nor its name's may be one the
 * app has or another one's; up to 50.
 */
export function cleanCategories(x: unknown): UserCategory[] {
  const out: UserCategory[] = []
  const taken = new Set(TXN_CATEGORIES.map(k => k.id))
  for (const c of Array.isArray(x) ? x : []) {
    const label = String(c?.label ?? '').trim().replace(/\s+/g, ' ').slice(0, 40)
    const name = categoryId(label)
    const id = typeof c?.id === 'string' && c.id.length <= 40 && /^[a-z0-9]+(-[a-z0-9]+)*$/.test(c.id) ? c.id : name
    const icon = typeof c?.icon === 'string' && /^i-lucide-[a-z0-9-]{1,40}$/.test(c.icon) ? c.icon : 'i-lucide-tag'
    const color = CATEGORY_COLORS.find(k => k === c?.color)
    if (name && !taken.has(id) && !taken.has(name)) {
      out.push({ id, label, icon, ...color && { color } })
      taken.add(id).add(name)
    }
  }
  return out.slice(0, 50)
}

const CURRENCY = /^[A-Z]{3}$/
/** Digits after the decimal point in a currency's amounts (EUR 2, JPY 0); 2 for one Intl doesn't know. */
export function exponent(currency: string) {
  try { return new Intl.NumberFormat('en', { style: 'currency', currency }).resolvedOptions().maximumFractionDigits ?? 2 } catch { return 2 }
}

/**
 * A decimal amount as written ("-1234.56", "1234,5" with `decimal` ','; thousands separators allowed) → minor units of
 * `currency`, worked on the digits, never through a float. Digits past the currency's go half away from zero.
 * NaN for anything that isn't an amount.
 */
export function toMinor(value: string | number, currency = 'EUR', decimal: '.' | ',' = '.'): number {
  let s = String(value).trim().replace(/[\s €$£]/g, '')
  if (typeof value === 'number') s = value.toFixed(12) // a JSON number: its own digits
  else s = s.split(decimal === ',' ? '.' : ',').join('').replace(',', '.') // thousands out, the decimal mark a point
  let negative = false
  if (/^\(.*\)$/.test(s)) { negative = true; s = s.slice(1, -1) } // accountants' (12.00)
  if (/^[+-]/.test(s)) { negative = s[0] === '-'; s = s.slice(1) }
  if (s.endsWith('-')) { negative = true; s = s.slice(0, -1) } // 12.00-
  const m = /^(\d*)(?:\.(\d*))?$/.exec(s)
  if (!m || (!m[1] && !m[2])) return NaN
  const e = exponent(currency)
  const frac = (m[2] || '').padEnd(e + 1, '0')
  let minor = Number((m[1] || '0') + frac.slice(0, e))
  if (Number(frac[e]) >= 5) minor += 1
  return negative && minor ? -minor : minor
}

/** An amount a person typed: "12,50" and "1.234,5" (Spanish), or "12.50" (a point with 1–2 decimals) → minor units. */
export const typedAmount = (s: string, currency = 'EUR') => toMinor(s, currency, !s.includes(',') && /\.\d{1,2}$/.test(s.trim()) ? '.' : ',')

/** Minor units → the amount as a number (for charts and the AI; sums stay in minor units). */
export const fromMinor = (minor: number, currency = 'EUR') => minor / 10 ** exponent(currency)

const formats = new Map<string, Intl.NumberFormat>()
/** "1.234,56 €" (es-ES), whatever the currency. */
export function fmtMoney(minor: number, currency = 'EUR', signed = false) {
  const key = `${currency}${signed}`
  if (!formats.has(key)) formats.set(key, new Intl.NumberFormat('es-ES', { style: 'currency', currency: CURRENCY.test(currency) ? currency : 'EUR', signDisplay: signed ? 'exceptZero' : 'auto' }))
  return formats.get(key)!.format(fromMinor(minor, currency))
}

export const shownName = (a: Pick<Account, 'name' | 'customName'>) => a.customName || a.name

/**
 * A movement's key when its provider gives no id (a statement): its day, amount, text and who, and which of the same
 * it is that day (two coffees of 1,50 € at the same bar), so importing the same statement again finds them all.
 */
export function keyOf(t: Pick<Incoming, 'bookingDate' | 'amount' | 'description' | 'counterparty'>, nth = 1) {
  const text = (s: string) => s.toLowerCase().normalize('NFKD').replace(/[^\p{L}\p{N}]+/gu, ' ').trim().slice(0, 80)
  return `${t.bookingDate}|${t.amount}|${text(t.description)}|${text(t.counterparty)}|${nth}`
}

/** keyOf for every movement of a statement, numbering the ones that are the same. */
export function keyRows<T extends Omit<Incoming, 'externalId'> & { externalId?: string }>(rows: T[]): (T & { externalId: string })[] {
  const seen = new Map<string, number>()
  return rows.map((r) => {
    if (r.externalId) return r as T & { externalId: string }
    const base = keyOf(r, 0)
    const nth = (seen.get(base) || 0) + 1
    seen.set(base, nth)
    return { ...r, externalId: keyOf(r, nth) }
  })
}

/** What a provider may change on a movement it sent before; the rest (categories, note, tags) is the user's. */
const PROVIDER_FIELDS = ['kind', 'status', 'amount', 'currency', 'original', 'bookingDate', 'bookedAt', 'valueDate', 'description', 'counterparty', 'isin', 'quantity', 'price'] as const
const daysBetween = (a: string, b: string) => Math.abs(Date.parse(a) - Date.parse(b)) / 86_400_000

/**
 * A provider's or a statement's movements against those stored for the same account → what to write.
 * - A movement already stored (same externalId) is updated if the provider changed it, keeping the user's fields.
 * - Booked movements are never removed: a provider that sends fewer (a shorter history, a hiccup) loses nothing.
 * - Pending ones are the provider's current list: those stored from `from` on that it no longer sends are removed (they
 *   were booked under another id, or cancelled), and the user's category, note and tags go to the booked one that
 *   replaced it (same amount, within 5 days). Nothing pending is removed when nothing came at all.
 * `stored`: the account's movements from a few days before `from` on.
 */
export function mergeTransactions(stored: Txn[], incoming: Incoming[], from: string) {
  const byId = new Map(stored.map(t => [t.externalId, t]))
  const latest = new Map(incoming.map(t => [t.externalId, t])) // a provider repeating one: its last copy
  const insert: (Incoming & Partial<Pick<Txn, 'category' | 'categorySource' | 'subcategories' | 'note' | 'tags'>>)[] = []
  const update: { id: string, patch: Partial<Txn> }[] = []
  for (const t of latest.values()) {
    const old = byId.get(t.externalId)
    if (!old) { insert.push(t); continue }
    const patch: Partial<Txn> = {}
    for (const k of PROVIDER_FIELDS) if (JSON.stringify(t[k] ?? null) !== JSON.stringify(old[k] ?? null)) (patch as any)[k] = t[k] ?? null
    if (Object.keys(patch).length) update.push({ id: old.id, patch })
  }
  const gone = latest.size ? stored.filter(t => t.status === 'pending' && t.bookingDate >= from && !latest.has(t.externalId)) : []
  // What the user said about a pending movement carries over to the booked one that took its place.
  const taken = new Set<object>()
  for (const p of gone) {
    if (p.categorySource !== 'user' && !p.subcategories?.length && !p.note && !p.tags.length) continue
    const heir = insert.find(t => !taken.has(t) && t.status === 'booked' && t.amount === p.amount && daysBetween(t.bookingDate, p.bookingDate) <= 5)
    if (!heir) continue
    taken.add(heir)
    Object.assign(heir, { note: p.note, tags: p.tags }, p.subcategories?.length && { subcategories: p.subcategories }, p.categorySource === 'user' && { category: p.category, categorySource: 'user' })
  }
  return { insert, update, remove: gone.map(t => t.id) }
}

/** Money in and money out of some movements, per currency. */
export function inOut(ts: Pick<Txn, 'amount' | 'currency'>[]) {
  const out: Record<string, { in: number, out: number }> = {}
  for (const t of ts) {
    const c = (out[t.currency] ??= { in: 0, out: 0 })
    if (t.amount > 0) c.in += t.amount
    else c.out += t.amount
  }
  return out
}

/** What an account holds, currency by currency: its one balance, or each of a multi-currency account's. */
export const balancesOf = (a: Pick<Account, 'balance' | 'balances' | 'currency'>) =>
  a.balances?.length ? a.balances : a.balance == null ? [] : [{ currency: a.currency, amount: a.balance }]

/** Minor units of `currency` → euro cents at `rate` (euros for 1 unit). */
const toEur = (amount: number, currency: string, rate: number) => Math.round(fromMinor(amount, currency) * rate * 100)

/** An account's balances in euros at today's `rates`; `missing` lists the currencies with no rate (left out). */
export function accountInEuros(a: Pick<Account, 'balance' | 'balances' | 'currency'>, rates: Record<string, number> = {}) {
  let eur = 0
  const missing: string[] = []
  for (const b of balancesOf(a)) {
    const rate = b.currency === 'EUR' ? 1 : rates[b.currency]
    if (rate) eur += toEur(b.amount, b.currency, rate)
    else missing.push(b.currency)
  }
  return { eur, missing }
}

/**
 * What the accounts that count add up to, in euros (minor units). `rates`: euros for 1 unit of each other currency;
 * a balance in a currency without one is left out and listed in `missing` (never guessed).
 */
export function netWorth(accounts: Account[], rates: Record<string, number> = {}) {
  let total = 0, assets = 0, debts = 0
  const missing = new Set<string>()
  for (const a of accounts) {
    if (!a.inNetWorth || a.archived) continue
    const { eur, missing: none } = accountInEuros(a, rates)
    none.forEach(c => missing.add(c))
    total += eur
    if (eur >= 0) assets += eur
    else debts += eur
  }
  return { total, assets, debts, missing: [...missing] }
}

/** Euros for 1 unit of each currency, day by day: [YYYY-MM-DD, rate] oldest first (market.ts eurHistory). */
export type DayRates = Record<string, [string, number][]>

/** The rate on a day: that day's close, else the last before it (weekends, holidays); none before the series starts. */
export function rateOn(rates: DayRates, currency: string, day: string) {
  if (currency === 'EUR') return 1
  const days = rates[currency]
  if (!days?.length) return undefined
  let lo = 0, hi = days.length - 1, hit: number | undefined
  while (lo <= hi) {
    const mid = (lo + hi) >> 1
    if (days[mid]![0] <= day) { hit = days[mid]![1]; lo = mid + 1 }
    else hi = mid - 1
  }
  return hit
}

/**
 * A movement in euros, as it was on its day: the euros it cost when the bank says them (a payment converted from
 * euros), else its amount at that day's rate. Undefined when there's no rate for its currency (never guessed).
 */
export function inEuros(t: Pick<Txn, 'amount' | 'currency' | 'original' | 'bookingDate'>, rates: DayRates) {
  if (t.currency === 'EUR') return t.amount
  if (t.original?.currency === 'EUR') return t.original.amount
  const rate = rateOn(rates, t.currency, t.bookingDate)
  return rate ? toEur(t.amount, t.currency, rate) : undefined
}

/** Money in and out of some movements in euros, each at its day's rate; `converted` and `missing` say which currencies were and weren't. */
export function inOutEuros(ts: Pick<Txn, 'amount' | 'currency' | 'original' | 'bookingDate'>[], rates: DayRates) {
  const out = { in: 0, out: 0, converted: new Set<string>(), missing: new Set<string>() }
  for (const t of ts) {
    const eur = inEuros(t, rates)
    if (eur === undefined) { out.missing.add(t.currency); continue }
    if (t.currency !== 'EUR') out.converted.add(t.currency)
    if (eur > 0) out.in += eur
    else out.out += eur
  }
  return { in: out.in, out: out.out, converted: [...out.converted], missing: [...out.missing] }
}

/** A real currency to ask a rate for: not euros, not XXX ("no currency": what a bank says for a multi-currency account). */
export const foreign = (c: string) => c !== 'EUR' && c !== 'XXX' && CURRENCY.test(c)

/** An account the user typed in or a client sent → the fields we store, checked. Throws a 400 with what's wrong. */
export function cleanAccount(x: any, partial = false) {
  const bad = (m: string) => { throw Object.assign(new Error(m), { statusCode: 400, statusMessage: m }) }
  const out: Partial<Pick<Account, 'name' | 'customName' | 'type' | 'currency' | 'balance' | 'inNetWorth' | 'hidden' | 'archived'>> = {}
  if (x?.name !== undefined || !partial) out.name = String(x?.name ?? '').trim().slice(0, 80) || bad('Ponle un nombre a la cuenta')
  if (x?.customName !== undefined) out.customName = String(x.customName ?? '').trim().slice(0, 80)
  if (x?.type !== undefined || !partial) out.type = x?.type in ACCOUNT_TYPES ? x.type : bad('Tipo de cuenta no válido')
  if (x?.currency !== undefined || !partial) out.currency = CURRENCY.test(String(x?.currency ?? 'EUR').toUpperCase()) ? String(x?.currency ?? 'EUR').toUpperCase() : bad('Divisa no válida (EUR, USD…)')
  if (x?.balance !== undefined) out.balance = x.balance === null || x.balance === '' ? null : Number.isSafeInteger(x.balance) ? x.balance : bad('Saldo no válido')
  for (const k of ['inNetWorth', 'hidden', 'archived'] as const) if (x?.[k] !== undefined) out[k] = Boolean(x[k])
  return out
}

/** A user's edit of movements, as sent: secondary categories set (`subcategories`), or one more or fewer on each. */
export type TxnEdit = { category?: string, subcategories?: string[], addSubcategories?: string[], removeSubcategories?: string[], note?: string, tags?: string[], kind?: TxnKind }

/**
 * A user's edit of movements → what Parse writes: category, secondary categories, note, tags, kind. Adding or removing
 * secondaries on several at once keeps whatever else each has (Parse's AddUnique and Remove). Throws a 400 for
 * anything else.
 */
export function cleanTxnEdit(x: any) {
  const bad = (m: string) => { throw Object.assign(new Error(m), { statusCode: 400, statusMessage: m }) }
  const out: Partial<Pick<Txn, 'category' | 'categorySource' | 'note' | 'tags' | 'kind'>> & { subcategories?: string[] | { __op: 'AddUnique' | 'Remove', objects: string[] } } = {}
  if (x?.category !== undefined) {
    out.category = String(x.category ?? '').trim().toLowerCase().slice(0, 40)
    out.categorySource = 'user'
  }
  const ids = (v: unknown) => Array.isArray(v) ? [...new Set(v.map(s => String(s).trim().toLowerCase()))].filter(s => /^[a-z0-9-]{1,40}$/.test(s)).slice(0, 10) : bad('Las categorías secundarias deben ser una lista')
  if (x?.subcategories !== undefined) out.subcategories = ids(x.subcategories)
  else if (x?.addSubcategories !== undefined) out.subcategories = { __op: 'AddUnique', objects: ids(x.addSubcategories) }
  else if (x?.removeSubcategories !== undefined) out.subcategories = { __op: 'Remove', objects: ids(x.removeSubcategories) }
  if (x?.note !== undefined) out.note = String(x.note ?? '').slice(0, 1000)
  if (x?.tags !== undefined) out.tags = Array.isArray(x.tags) ? [...new Set(x.tags.map((t: unknown) => String(t).trim().slice(0, 30)).filter(Boolean))].slice(0, 20) as string[] : bad('tags debe ser una lista')
  if (x?.kind !== undefined) out.kind = ['payment', 'transfer', 'buy', 'sell', 'dividend', 'interest', 'fee', 'tax'].includes(x.kind) ? x.kind : bad('Tipo de movimiento no válido')
  if (!Object.keys(out).length) bad('Nada que cambiar')
  return out
}

/** A movement as an edit (TxnEdit) leaves it: for a page to show it changed without reading it again. */
export function applyTxnEdit(t: Txn, e: TxnEdit) {
  const subs = t.subcategories ?? []
  if (e.category !== undefined) Object.assign(t, { category: e.category || undefined, categorySource: 'user' })
  if (e.subcategories) t.subcategories = e.subcategories
  if (e.addSubcategories) t.subcategories = [...new Set([...subs, ...e.addSubcategories])]
  if (e.removeSubcategories) t.subcategories = subs.filter(s => !e.removeSubcategories!.includes(s))
  if (e.note !== undefined) t.note = e.note
  if (e.tags) t.tags = e.tags
  if (e.kind) t.kind = e.kind
  return t
}

/**
 * A card's next charge to the account that pays it: what it owes now, around the day of the month it was paid last
 * (the first such day from today on). Null for one that owes nothing or was never seen paid.
 * ponytail: monthly and the whole debt (an Amex-like charge card); a revolving card's minimum isn't known.
 */
export function nextCharge(a: Pick<Account, 'type' | 'balance' | 'currency' | 'repay'>, today: string) {
  if (!owes(a.type) || !a.repay || a.balance == null || a.balance >= 0) return null
  const day = Number(a.repay.last.slice(8, 10))
  let [y, m] = [Number(a.repay.last.slice(0, 4)), Number(a.repay.last.slice(5, 7))]
  let date = a.repay.last
  while (date <= today || date === a.repay.last) {
    if (++m > 12) [y, m] = [y + 1, 1]
    const last = new Date(Date.UTC(y, m, 0)).getUTCDate()
    date = `${y}-${String(m).padStart(2, '0')}-${String(Math.min(day, last)).padStart(2, '0')}`
  }
  return { amount: -a.balance, currency: a.currency, date, from: a.repay.from }
}
