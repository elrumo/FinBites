// The tax return beyond the payslips: one profile per fiscal year with what the user told the renta wizard or the
// assistant (facts) and the amounts that adds to the estimate (items, each into one TaxInput field). Stored in Parse
// (class TaxProfile, server/utils/renta.ts) or, in lite, in this browser (app/composables/useRenta.ts).
import type { TaxInput } from './payroll'

/** Where an item's amount goes: the TaxInput field it adds to. */
export const RENTA_KINDS = {
  general: 'Otros ingresos (base general)',
  savings: 'Base del ahorro',
  expenses: 'Gastos deducibles',
  reduction: 'Reducciones de la base',
  family: 'Mínimo familiar',
  extraDed: 'Deducciones en la cuota',
  withheld: 'Retenciones y pagos a cuenta'
} as const
export type RentaKind = keyof typeof RENTA_KINDS
export type RentaItem = { kind: RentaKind, label: string, amount: number, note: string }
export type RentaQuestion = { text: string, why: string, options: string[], input: 'text' | 'number' }
/**
 * Movements the AI found in the bank accounts that change the return (Renta › Lo que dicen tus cuentas): an item to
 * add, and the movements (`ids`) it comes from. A `sale` is money a sale of shares brought in (amount): its gain is
 * worked out by FIFO (taxable.ts) once `security` says which shares were sold.
 */
export type TaxFound = RentaItem & { ids: string[], sale?: true, security?: string }
/**
 * next: the wizard's question waiting for an answer (null: nothing left to ask, or not started). On the year of the
 * payslips they're in, `links`: the security each of their share lots is (slipLots' key → ISIN or ticker). `found`:
 * what the AI found in that year's movements; `skipped`: movements the user said don't count, left out of the next search.
 */
export type TaxProfile = { year: number, facts: string[], items: RentaItem[], next: RentaQuestion | null, summary: string, links?: Record<string, string>, found?: TaxFound[], skipped?: string[] }

export const emptyProfile = (year: number): TaxProfile => ({ year, facts: [], items: [], next: null, summary: '' })

// A loss can be negative; a deduction or a minimum can't.
const NEGATIVE = new Set<RentaKind>(['general', 'savings'])
const str = (v: unknown, max: number) => String(v ?? '').trim().slice(0, max)
const list = (v: unknown) => Array.isArray(v) ? v : []

/** Untrusted items (the model, the browser) → the ones the estimate can use. */
export function cleanRentaItems(v: unknown): RentaItem[] {
  return list(v).slice(0, 40).flatMap((x: any) => {
    const kind = x?.kind as RentaKind
    const label = str(x?.label, 80)
    const amount = Math.round(Number(x?.amount) * 100) / 100
    const ok = Object.hasOwn(RENTA_KINDS, kind) && label && Number.isFinite(amount) && (amount > 0 || (amount < 0 && NEGATIVE.has(kind)))
    return ok ? [{ kind, label, amount, note: str(x.note, 500) }] : []
  })
}

export function cleanRentaQuestion(q: any): RentaQuestion | null {
  const text = str(q?.text, 300)
  if (!text) return null
  return { text, why: str(q.why, 300), options: list(q.options).map(o => str(o, 60)).filter(Boolean).slice(0, 6), input: q.input === 'number' ? 'number' : 'text' }
}

/** An ISIN or a ticker; a payslips' share lot's key; a movement's id. */
export const SECURITY = /^[A-Z0-9][A-Z0-9.-]{0,19}$/
const LOT = /^\d{4}-\d{2}:(espp|rsu)$/
const ID = /^[\w-]{1,32}$/
const ids = (v: unknown, max: number) => [...new Set(list(v).map(String).filter(i => ID.test(i)))].slice(-max)

export function cleanFound(v: unknown): TaxFound[] {
  return list(v).slice(0, 60).flatMap((x: any) => {
    const [item] = cleanRentaItems([x])
    const found = ids(x?.ids, 500)
    if (!item || !found.length) return []
    const security = SECURITY.test(x.security) ? x.security as string : undefined
    return [{ ...item, ids: found, ...(x.sale === true && { sale: true as const }), ...(security && { security }) }]
  })
}

/** Untrusted profile → one safe to store. Throws a 400 (h3 reads statusCode) on a bad year. */
export function cleanProfile(p: any): TaxProfile {
  const year = Math.trunc(Number(p?.year))
  if (!(year >= 2000 && year <= 2100)) throw Object.assign(new Error('Ejercicio no válido'), { statusCode: 400, statusMessage: 'Ejercicio no válido' })
  const links = Object.fromEntries(Object.entries(p.links && typeof p.links === 'object' ? p.links : {}).filter(([k, v]) => LOT.test(k) && SECURITY.test(String(v))).slice(0, 100)) as Record<string, string>
  const found = cleanFound(p.found)
  const skipped = ids(p.skipped, 2000)
  return {
    year,
    facts: [...new Set(list(p.facts).map(f => str(f, 600)).filter(Boolean))].slice(-80),
    items: cleanRentaItems(p.items),
    next: cleanRentaQuestion(p.next),
    summary: str(p.summary, 1500),
    // Sent empty: cleared. Not sent (an app build that doesn't know them): left as stored (saveProfile).
    ...((Object.keys(links).length || 'links' in p) && { links }),
    ...((found.length || 'found' in p) && { found }),
    ...((skipped.length || 'skipped' in p) && { skipped })
  }
}

/** A list of untrusted profiles (what the lite browser sends) → the valid ones. */
export const cleanProfiles = (v: unknown) => list(v).slice(0, 50).flatMap((p) => {
  try { return [cleanProfile(p)] } catch { return [] }
})

/** New facts appended, and items put in by label: one with a label already there replaces it, amount 0 removes it. */
export function mergeProfile(p: TaxProfile, facts: unknown, items: unknown): TaxProfile {
  const key = (x: any) => str(x?.label, 80).toLowerCase()
  const changed = new Set(list(items).map(key))
  return cleanProfile({ ...p, facts: [...p.facts, ...list(facts)], items: [...p.items.filter(x => !changed.has(key(x))), ...cleanRentaItems(items)] })
}

/** The payslips' tax input with the profile's items added. */
export function withProfile(i: TaxInput, p?: Pick<TaxProfile, 'items'>): TaxInput {
  const out = { ...i }
  for (const x of p?.items || []) out[x.kind] += x.amount
  return out
}
