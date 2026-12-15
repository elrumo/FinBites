// Payslip domain logic, shared by server (LLM context, validation) and app (dashboards).
// Ported from the original "Mi nómina" HTML: same categories, same IRPF estimate.
import { lawFor, type RentaLaw } from './rentaLaw'

/**
 * What a concept is, whatever the company calls it: the extraction tags each line, and `tagOf` guesses from the name
 * for lines without one (payslips read before tags existed). Earnings and deductions each have their own; tax,
 * shares, kind and other are in both (shares: RSU received as an earning, ESPP bought as a deduction).
 */
export const EARNING_TAGS = ['fixed', 'variable', 'prior', 'arrears', 'kind', 'shares', 'allowance', 'tax', 'other'] as const
export const DEDUCTION_TAGS = ['tax', 'ss', 'shares', 'advance', 'kind', 'other'] as const
export type Tag = typeof EARNING_TAGS[number] | typeof DEDUCTION_TAGS[number]
export type Item = [concept: string, earning: number, deduction: number, tag?: Tag]
export type Payslip = {
  id: string
  year: number
  month: number
  kind?: string
  items: Item[]
  employer: [string, number][]
  gross: number
  ded: number
  net: number
  rate: number
  ssbase: number
  ssacc: number
  taxbaseacc: number
  taxacc: number
  pensionMonthly: number
  status: 'ok' | 'review'
  note?: string
  fileName?: string
  hasPdf?: boolean
  createdAt?: string
}

/**
 * How far the reading of an uploaded PDF has gone, sent while it runs (extractPayslips): each update patches the last.
 * Stages in order: upload (the browser sending it), text (its text, account numbers and ids taken out), ai, save.
 */
export type Progress = {
  stage: 'upload' | 'text' | 'ai' | 'save'
  pages?: number
  /** A long document: the AI is finding where each payslip in it starts. */
  split?: boolean
  /** The payslips (or sections of the document) the AI reads, and how many it has read. */
  parts?: number
  read?: number
  /** What didn't add up in a reading while the AI reads it again; [] once it has. */
  retry?: string[]
}

export const MONTHS = ['Enero', 'Febrero', 'Marzo', 'Abril', 'Mayo', 'Junio', 'Julio', 'Agosto', 'Septiembre', 'Octubre', 'Noviembre', 'Diciembre']

const eurFmt = new Intl.NumberFormat('es-ES', { style: 'currency', currency: 'EUR' })
export const eur = (v: number) => eurFmt.format(Math.abs(v) < 0.005 ? 0 : v)
export const pct = (v: number) => `${v.toLocaleString('es-ES', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} %`
export const sum = <T>(arr: T[], fn: (x: T) => number) => arr.reduce((s, x) => s + (fn(x) || 0), 0)
export const round = (v: number) => Math.round((v + Number.EPSILON) * 100) / 100

// Spanish payroll vocabulary, first match wins. Names are compared lowercase and without accents.
const TAX = /irpf|i\.r\.p\.f|retenc/
const EARNING_RULES: [Tag, RegExp][] = [
  ['tax', TAX], ['shares', /\brsu\b|accion|stock|share/], ['kind', /especie/], ['arrears', /atraso/],
  ['prior', /(ano|ejercicio) anterior/],
  ['allowance', /dieta|kilomet|locomocion|transporte|desplazamiento|indemniz|suplido|teletrabajo|quebranto/],
  ['variable', /incentiv|bonus|\bbono\b|comision|objetivo|productividad|horas? extra|variable|beneficio|guardia|disponibilidad|nocturnidad/],
  ['fixed', /salario|sueldo|complemento|plus|antiguedad|trienio|quinquenio|paga|mejora|prorrat/]
]
const DEDUCTION_RULES: [Tag, RegExp][] = [
  ['tax', TAX], ['ss', /cotiz|contingencia|desempleo|formacion prof|\bmei\b|seg(\.|uridad)? ?social|\bs\.?s\.?\b|solidaridad/],
  ['shares', /espp|accion|stock|share/], ['advance', /anticipo|adelanto/], ['kind', /especie/]
]

/** The line's tag when it has a valid one for its column (a deduction, or both columns, = deduction), else a guess from its name. */
export function tagOf([name, , deduction, t]: Item): Tag {
  const [tags, rules] = deduction ? [DEDUCTION_TAGS, DEDUCTION_RULES] as const : [EARNING_TAGS, EARNING_RULES] as const
  if (t && (tags as readonly string[]).includes(t)) return t
  const n = name.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase()
  return rules.find(([, re]) => re.test(n))?.[0] ?? 'other'
}
const is = (...tags: Tag[]) => (x: Item) => tags.includes(tagOf(x))

/** Where each euro of gross goes. Order = stacking order in charts. */
export const CATEGORIES = [
  { key: 'net', label: 'Líquido', color: 'var(--chart-1)' },
  { key: 'tax', label: 'IRPF', color: 'var(--chart-2)' },
  { key: 'ss', label: 'Seguridad Social', color: 'var(--chart-3)' },
  { key: 'espp', label: 'Acciones ESPP', color: 'var(--chart-4)' },
  { key: 'cps', label: 'Anticipos', color: 'var(--chart-5)' },
  { key: 'kind', label: 'En especie', color: 'var(--chart-6)' },
  { key: 'benefit', label: 'Otros y flex', color: 'var(--chart-7)' }
] as const
export type Cat = typeof CATEGORIES[number]['key']
export type Cats = Record<Cat, number>

// `cps` keeps its old key (saved charts read it); it holds every advance now.
const CAT: Partial<Record<Tag, Exclude<Cat, 'net'>>> = { tax: 'tax', ss: 'ss', shares: 'espp', advance: 'cps', kind: 'kind' }
export const category = (x: Item): Exclude<Cat, 'net'> => CAT[tagOf(x)] ?? 'benefit'

/** The deductions by category. A tax line's earning (IRPF paid by the company, not passed on) comes off its deduction. */
export function cats(p: Payslip): Cats {
  const c: Cats = { net: p.net, tax: 0, ss: 0, espp: 0, cps: 0, kind: 0, benefit: 0 }
  for (const x of p.items) c[category(x)] += x[2] - (tagOf(x) === 'tax' ? x[1] : 0)
  return c
}

const itemSum = (ps: Payslip[], pred: (x: Item) => boolean, col: 1 | 2 = 1) => sum(ps, p => sum(p.items, x => pred(x) ? x[col] : 0))

export const byPeriod = (a: Payslip, b: Payslip) => a.year - b.year || a.month - b.month || String(a.createdAt).localeCompare(String(b.createdAt))

export const periodLabel = (p: Pick<Payslip, 'month' | 'year'>) => `${MONTHS[p.month - 1]} ${p.year}`
/** The periods of some payslips, each once: "Junio 2025, Julio 2025". */
export const periodsLabel = (ps: Pick<Payslip, 'month' | 'year'>[]) => [...new Set(ps.map(periodLabel))].join(', ')

type Slip = Pick<Payslip, 'year' | 'month' | 'kind' | 'gross' | 'net'>
/** The stored payslip a new reading is for: same period and amounts, else same period and kind (none = Ordinaria). */
export function sameSlip<T extends Slip>(ps: T[], d: Slip): T | undefined {
  const near = (a: number, b: number) => Math.abs(a - b) < 0.05
  const kind = (k?: string) => (k || 'Ordinaria').toLowerCase()
  const period = ps.filter(p => p.year === d.year && p.month === d.month)
  return period.find(p => near(p.gross, d.gross) && near(p.net, d.net)) ?? period.find(p => kind(p.kind) === kind(d.kind))
}

/** Of the payslips read from a PDF, the one for stored payslip `p`: as sameSlip finds it, else the only one of its period. */
export function readingFor<T extends Slip>(readings: T[], p: Slip): T | undefined {
  const period = readings.filter(d => d.year === p.year && d.month === p.month)
  return sameSlip(readings, p) ?? (period.length === 1 ? period[0] : undefined)
}

// IRPF 2025 scales: state + Comunidad de Madrid. [upper limit, rate]
export const STATE: [number, number][] = [[12450, 0.095], [20200, 0.12], [35200, 0.15], [60000, 0.185], [300000, 0.225], [Infinity, 0.245]]
export const MADRID: [number, number][] = [[13362.22, 0.085], [19004.63, 0.107], [35425.68, 0.128], [57320.40, 0.174], [Infinity, 0.205]]
// Savings base (gains, dividends, interest): the state and the region charge half each of 19 / 21 / 23 / 27 / 30 %.
export const SAVINGS: [number, number][] = [[6000, 0.095], [50000, 0.105], [200000, 0.115], [300000, 0.135], [Infinity, 0.15]]
const MIN_STATE = 5550
const MIN_MADRID = 5956.65

export function charge(base: number, scale: [number, number][]) {
  let prev = 0
  return sum(scale, ([limit, rate]) => { const v = Math.max(0, Math.min(base, limit) - prev) * rate; prev = limit; return v })
}

/**
 * What the estimate adds up. From the payslips: income, ss, contrib, reduction (the employer's pension contribution),
 * expenses (2.000 € general), withheld. general, savings, family and the rest of each come from the renta profile
 * (shared/utils/renta.ts): other income of the general base, the savings base (negative = a net loss), and the
 * family and disability minimum on top of the personal one.
 */
export type TaxInput = { income: number, ss: number, contrib: number, reduction: number, expenses: number, general: number, savings: number, family: number, extraDed: number, withheld: number }

type Law = Pick<RentaLaw, 'state' | 'madrid' | 'savings' | 'minimum'>
const FALLBACK: Law = { state: STATE, madrid: MADRID, savings: SAVINGS, minimum: { state: MIN_STATE, madrid: MIN_MADRID } }

/** The estimate with a fiscal year's rules (lawFor(year), shared/utils/rentaLaw.ts). */
export function taxcalc(i: TaxInput, law: Law = FALLBACK) {
  const { state: STATE, madrid: MADRID, savings: SAVINGS, minimum: { state: MIN_STATE, madrid: MIN_MADRID } } = law
  const base = Math.max(0, i.income + i.contrib + i.general - i.ss - i.expenses - i.reduction)
  // ponytail: a net loss in the savings base counts as 0 (no offset against the general base, no carry-forward to later years).
  const savings = Math.max(0, i.savings)
  // The personal and family minimum comes off the general base first and the rest off the savings base (art. 56 LIRPF).
  // ponytail: the family minimum is the state's for Madrid too (Madrid's own amounts are a few % higher).
  const quota = (scale: [number, number][], min: number) => {
    const inGeneral = Math.min(base, min)
    return charge(base, scale) - charge(inGeneral, scale) + charge(savings, SAVINGS) - charge(Math.min(savings, min - inGeneral), SAVINGS)
  }
  const state = quota(STATE, MIN_STATE + i.family)
  const madrid = quota(MADRID, MIN_MADRID + i.family)
  const tax = Math.max(0, state + madrid - i.extraDed)
  const rateAt = (s: [number, number][]) => s.find(x => base < x[0])![1]
  const income = i.income + i.general + savings
  return {
    base, savings, state, madrid, tax,
    refund: i.withheld - tax,
    marginal: (rateAt(STATE) + rateAt(MADRID)) * 100,
    effective: income > 0 ? tax / income * 100 : 0
  }
}

export type Annual = ReturnType<typeof annual>

/** One year's figures. `next` = the following year's payslips (incentives paid late belong to this year's work). */
export function annual(year: number, ps: Payslip[], next: Payslip[] = []) {
  ps = [...ps].sort(byPeriod)
  const last = ps.at(-1)!
  const prior = itemSum(ps, is('prior'))
  const nextPrior = itemSum(next, is('prior'))
  const fixed = itemSum(ps, is('fixed'))
  const variable = itemSum(ps, is('variable'))
  const arrears = itemSum(ps, is('arrears'))
  const salary = fixed + prior + variable + arrears
  const pension = (last.pensionMonthly || 0) * 12
  // The year's running totals from its last payslip; templates that don't print them get the payslips added up.
  // ponytail: added up, exempt allowances (dietas within the limits) count as IRPF income; the payslip's own base leaves them out.
  const ss = last.ssacc || itemSum(ps, is('ss'), 2)
  const withheld = last.taxacc || itemSum(ps, is('tax'), 2)
  const income = last.taxbaseacc ? last.taxbaseacc + itemSum(ps, is('tax')) : sum(ps, p => p.gross)
  const taxIn: TaxInput = {
    income, ss, contrib: pension, reduction: pension,
    expenses: 2000, general: 0, savings: 0, family: 0, extraDed: 0, withheld
  }
  const c = Object.fromEntries(CATEGORIES.map(({ key }) => [key, 0])) as Cats
  for (const p of ps) for (const [k, v] of Object.entries(cats(p))) c[k as Cat] += v
  return {
    year, count: ps.length, last, taxIn, cats: c,
    salary, earned: salary - prior + nextPrior, fixed, prior, nextPrior, variable, arrears,
    gross: sum(ps, p => p.gross), ded: sum(ps, p => p.ded), net: sum(ps, p => p.net),
    espp: itemSum(ps, is('shares'), 2), rsu: itemSum(ps, is('shares')),
    cps: itemSum(ps, is('advance'), 2), employerSS: sum(ps, p => sum(p.employer, x => x[1])),
    pension, ss, withheld,
    estimate: taxcalc(taxIn, lawFor(year))
  }
}

/** Payslips grouped by year, ascending. */
export function byYear(ps: Payslip[]) {
  const map = new Map<number, Payslip[]>()
  for (const p of [...ps].sort(byPeriod)) map.set(p.year, [...(map.get(p.year) || []), p])
  return map
}

/** Gross − deductions = net, and the items add up to both. The LLM's output is only trusted when this holds. */
export function check(p: Pick<Payslip, 'items' | 'gross' | 'ded' | 'net'>): string | undefined {
  const near = (a: number, b: number) => Math.abs(a - b) < 0.05
  if (!near(p.gross - p.ded, p.net)) return `Bruto − deducciones (${eur(p.gross - p.ded)}) no cuadra con el líquido (${eur(p.net)})`
  if (!near(sum(p.items, x => x[1]), p.gross)) return `La suma de devengos (${eur(sum(p.items, x => x[1]))}) no cuadra con el bruto (${eur(p.gross)})`
  if (!near(sum(p.items, x => x[2]), p.ded)) return `La suma de deducciones (${eur(sum(p.items, x => x[2]))}) no cuadra con el total (${eur(p.ded)})`
}

/** A reading with its status: trusted ('ok') only when `check` holds. */
export function checked<T extends Pick<Payslip, 'items' | 'gross' | 'ded' | 'net'>>(d: T) {
  const note = check(d)
  return { ...d, status: (note ? 'review' : 'ok') as Payslip['status'], note: note || '' }
}

export const NUMBERS = ['gross', 'ded', 'net', 'rate', 'ssbase', 'ssacc', 'taxbaseacc', 'taxacc', 'pensionMonthly'] as const
const TAGS = new Set<unknown>([...EARNING_TAGS, ...DEDUCTION_TAGS])
const num = (v: unknown) => { const n = Number(v); return Number.isFinite(n) ? Math.round(n * 100) / 100 : 0 }
const str = (v: unknown, max = 120) => String(v ?? '').trim().slice(0, max)

/** Untrusted input (LLM output, an imported JSON) → the fields we store. Throws a 422 (h3 reads statusCode) on a bad period. */
export function clean(i: any) {
  const year = Math.trunc(Number(i?.year)), month = Math.trunc(Number(i?.month))
  if (!(year >= 1990 && year <= 2100 && month >= 1 && month <= 12)) {
    const statusMessage = 'No se reconoce el periodo de la nómina'
    throw Object.assign(new Error(statusMessage), { statusCode: 422, statusMessage })
  }
  const items = (Array.isArray(i.items) ? i.items : []).slice(0, 200)
    .filter((x: any) => Array.isArray(x) && x[0])
    .map((x: any) => [str(x[0]), num(x[1]), num(x[2]), ...(TAGS.has(x[3]) ? [x[3]] : [])] as Item)
  const employer = (Array.isArray(i.employer) ? i.employer : []).slice(0, 50)
    .filter((x: any) => Array.isArray(x) && x[0]).map((x: any) => [str(x[0]), num(x[1])] as [string, number])
  return { year, month, kind: str(i.kind, 40), items, employer, ...Object.fromEntries(NUMBERS.map(k => [k, num(i[k])])) as Record<typeof NUMBERS[number], number> }
}
