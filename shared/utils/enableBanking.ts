// Enable Banking's shapes (https://enablebanking.com/docs/api/reference/) → ours (money.ts). Pure, so they're tested on
// sanitised samples of what the API returns, with no network.
import { keyOf, toMinor, type AccountType, type Incoming } from './money'

export type EbAmount = { currency: string, amount: string }
export type EbTransaction = {
  entry_reference?: string | null
  transaction_id?: string | null
  transaction_amount: EbAmount
  credit_debit_indicator?: 'CRDT' | 'DBIT'
  status?: string
  booking_date?: string | null
  value_date?: string | null
  transaction_date?: string | null
  creditor?: { name?: string | null } | null
  debtor?: { name?: string | null } | null
  remittance_information?: string[] | null
  bank_transaction_code?: { description?: string | null } | null
  exchange_rate?: { instructed_amount?: EbAmount | null } | null
}
export type EbBalance = { name?: string, balance_amount: EbAmount, balance_type: string, last_change_date_time?: string | null, reference_date?: string | null }
export type EbAccount = {
  uid: string
  identification_hash?: string
  account_id?: { iban?: string | null, other?: { identification?: string } | null } | null
  name?: string | null
  details?: string | null
  product?: string | null
  cash_account_type?: string | null
  currency?: string | null
}

/** A movement from the bank → ours; null for one that didn't happen (cancelled, rejected) or isn't settled yet (on hold). */
export function fromEbTransaction(t: EbTransaction): Incoming | null {
  const status = t.status === 'BOOK' ? 'booked' : t.status === 'PDNG' ? 'pending' : t.status ? null : 'booked'
  if (!status) return null
  const currency = (t.transaction_amount?.currency || 'EUR').toUpperCase()
  const raw = toMinor(t.transaction_amount?.amount ?? '', currency)
  const date = (t.booking_date || t.value_date || t.transaction_date || '').slice(0, 10)
  if (Number.isNaN(raw) || !/^\d{4}-\d{2}-\d{2}$/.test(date)) return null
  // The indicator says the direction; a bank that also signs the amount must not flip it twice.
  const amount = t.credit_debit_indicator === 'DBIT' ? -Math.abs(raw) : t.credit_debit_indicator === 'CRDT' ? Math.abs(raw) : raw
  const counterparty = ((amount < 0 ? t.creditor?.name : t.debtor?.name) || '').trim()
  const description = (t.remittance_information || []).join(' ').replace(/\s+/g, ' ').trim() || t.bank_transaction_code?.description?.trim() || counterparty || 'Movimiento'
  const original = t.exchange_rate?.instructed_amount
  const row: Omit<Incoming, 'externalId'> = {
    kind: 'payment', status, amount, currency, bookingDate: date,
    valueDate: t.value_date?.slice(0, 10) || undefined,
    description: description.slice(0, 300), counterparty: counterparty.slice(0, 120),
    ...(original && original.currency && original.currency.toUpperCase() !== currency && {
      original: { amount: Math.sign(amount) * Math.abs(toMinor(original.amount, original.currency.toUpperCase())), currency: original.currency.toUpperCase() }
    })
  }
  // entry_reference is the bank's own and stays; Enable Banking says transaction_id may change between fetches, so
  // without the first the movement is known by its contents (keyOf), never by the second.
  return { externalId: t.entry_reference ? `ref:${t.entry_reference}` : '', ...row }
}

/** The movements of one fetch, with keys for those without a reference (the same ones on a day numbered). */
export function fromEbTransactions(ts: EbTransaction[]): Incoming[] {
  const rows = ts.map(fromEbTransaction).filter((t): t is Incoming => !!t)
  const seen = new Map<string, number>()
  return rows.map((r) => {
    if (r.externalId) return r
    const base = keyOf(r, 0) + r.status
    const nth = (seen.get(base) || 0) + 1
    seen.set(base, nth)
    return { ...r, externalId: `${r.status === 'pending' ? 'p:' : ''}${keyOf(r, nth)}` }
  })
}

const BOOKED = ['CLBD', 'ITBD', 'XPCD', 'OTHR', 'INFO', 'VALU', 'PRCD', 'OPBD']
const AVAILABLE = ['ITAV', 'CLAV', 'FWAV', 'OPAV', 'XPCD']
/**
 * The balances the bank gives → the account's balance (booked) and what's available, and when the bank said them;
 * `balances`: one per currency, for an account that holds several (PayPal gives one balance for each).
 * `owed`: a card's or a loan's, which some banks print as a debt (positive) and others as negative: ours is what's
 * owed, negative either way. ponytail: a card in credit (paid more than spent) reads as owed; rare, and a sync fixes it.
 */
export function fromEbBalances(bs: EbBalance[], now = new Date().toISOString(), owed = false) {
  const cur = (b: EbBalance) => b.balance_amount.currency.toUpperCase()
  const pick = (order: string[], list = bs) => order.map(t => list.find(b => b.balance_type === t)).find(Boolean)
  const booked = pick(BOOKED) ?? bs[0]
  const available = pick(AVAILABLE)
  const minor = (b?: EbBalance, debt = owed) => b ? (debt ? -Math.abs(toMinor(b.balance_amount.amount, cur(b))) : toMinor(b.balance_amount.amount, cur(b))) : null
  const currencies = [...new Set(bs.map(cur))]
  return {
    balance: minor(booked),
    // What's left to spend on a card is credit, never a debt.
    available: minor(available, false),
    currency: (booked ?? available) && cur((booked ?? available)!),
    balances: currencies.map((currency) => {
      const mine = bs.filter(b => cur(b) === currency)
      return { currency, amount: minor(pick(BOOKED, mine) ?? pick(AVAILABLE, mine) ?? mine[0])! }
    }),
    balanceAt: booked?.last_change_date_time || (booked?.reference_date ? `${booked.reference_date.slice(0, 10)}T00:00:00.000Z` : now)
  }
}

// Issuers whose every account is a card (Amex isn't a bank), and how a product says it's a credit card.
// ponytail: a short list; the user sets the type of any other in Cuentas.
const CARD_ISSUER = /\b(american express|amex|diners)\b/i
const CARD_PRODUCT = /\b(tarjeta|credit ?card|kreditkarte|carte de cr[eé]dit|carta di credito)\b/i
/** A card, though the bank doesn't say CARD: the issuer only issues cards, or the product is named one. */
export const cardLike = (institution = '', product = '') => CARD_ISSUER.test(institution) || CARD_PRODUCT.test(product)

const KIND: Partial<Record<AccountType, string>> = { checking: 'Cuenta', savings: 'Ahorro', card: 'Tarjeta', loan: 'Préstamo' }
/** An account in a session (of `institution`) → the fields of ours. `matchKey` (identification_hash) stays the same
 *  across consents. The bank's `name` is the holder's name, so the account is named by its product, else by its kind
 *  and last digits. */
export function fromEbAccount(a: EbAccount, institution = '') {
  const id = a.account_id?.iban || a.account_id?.other?.identification || ''
  const type: AccountType = a.cash_account_type === 'CARD' || cardLike(institution, `${a.product || ''} ${a.details || ''}`) ? 'card'
    : a.cash_account_type === 'SVGS' ? 'savings' : a.cash_account_type === 'LOAN' ? 'loan' : 'checking'
  const mask = id.replace(/\s/g, '').slice(-4) || undefined
  return {
    externalId: a.uid,
    matchKey: a.identification_hash || a.uid,
    name: (a.product?.trim() || a.details?.trim() || `${KIND[type]}${mask ? ` ··${mask}` : ''}`).slice(0, 80),
    type,
    currency: (a.currency || 'EUR').toUpperCase(),
    mask
  }
}
