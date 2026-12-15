// Payslip domain logic, shared by server (LLM context, validation) and app (dashboards).
// Ported from the original "Mi nómina" HTML: same categories, same IRPF estimate.

export type Item = [concept: string, earning: number, deduction: number]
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

export const MONTHS = ['Enero', 'Febrero', 'Marzo', 'Abril', 'Mayo', 'Junio', 'Julio', 'Agosto', 'Septiembre', 'Octubre', 'Noviembre', 'Diciembre']
export const FIXED = ['Salario Base', 'Complemento Personal', 'Complemento de Puesto', 'Paga Extra Prorrateada']

const eurFmt = new Intl.NumberFormat('es-ES', { style: 'currency', currency: 'EUR' })
export const eur = (v: number) => eurFmt.format(Math.abs(v) < 0.005 ? 0 : v)
export const pct = (v: number) => `${v.toLocaleString('es-ES', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} %`
export const sum = <T>(arr: T[], fn: (x: T) => number) => arr.reduce((s, x) => s + (fn(x) || 0), 0)
export const round = (v: number) => Math.round((v + Number.EPSILON) * 100) / 100

export const isTax = (n: string) => n.startsWith('Retención') || n === 'Atrasos IRPF'
const isSS = (n: string) => n.startsWith('Cotización') || n === 'Atrasos Cotización'

/** Where each euro of gross goes. Order = stacking order in charts. */
export const CATEGORIES = [
  { key: 'net', label: 'Líquido', color: 'var(--chart-1)' },
  { key: 'tax', label: 'IRPF', color: 'var(--chart-2)' },
  { key: 'ss', label: 'Seguridad Social', color: 'var(--chart-3)' },
  { key: 'espp', label: 'Acciones ESPP', color: 'var(--chart-4)' },
  { key: 'cps', label: 'Anticipos CPS', color: 'var(--chart-5)' },
  { key: 'kind', label: 'En especie', color: 'var(--chart-6)' },
  { key: 'benefit', label: 'Otros y flex', color: 'var(--chart-7)' }
] as const
export type Cat = typeof CATEGORIES[number]['key']
export type Cats = Record<Cat, number>

export const category = (n: string): Exclude<Cat, 'net'> =>
  isTax(n) ? 'tax' : isSS(n) ? 'ss' : n.includes('ESPP') ? 'espp' : n === 'Anticipo CPS' ? 'cps' : n === 'Total Especies' ? 'kind' : 'benefit'

export function cats(p: Payslip): Cats {
  const c: Cats = { net: p.net, tax: 0, ss: 0, espp: 0, cps: 0, kind: 0, benefit: 0 }
  for (const [n, d, e] of p.items) c[category(n)] += e - (isTax(n) ? d : 0)
  return c
}

const itemSum = (ps: Payslip[], pred: (n: string) => boolean, col: 1 | 2 = 1) => sum(ps, p => sum(p.items, x => pred(x[0]) ? x[col] : 0))

export const byPeriod = (a: Payslip, b: Payslip) => a.year - b.year || a.month - b.month || String(a.createdAt).localeCompare(String(b.createdAt))

export const periodLabel = (p: Pick<Payslip, 'month' | 'year'>) => `${MONTHS[p.month - 1]} ${p.year}`

type Slip = Pick<Payslip, 'year' | 'month' | 'kind' | 'gross' | 'net'>
/** The stored payslip a new reading is for: same period and amounts, else same period and kind (none = Ordinaria). */
export function sameSlip<T extends Slip>(ps: T[], d: Slip): T | undefined {
  const near = (a: number, b: number) => Math.abs(a - b) < 0.05
  const kind = (k?: string) => (k || 'Ordinaria').toLowerCase()
  const period = ps.filter(p => p.year === d.year && p.month === d.month)
  return period.find(p => near(p.gross, d.gross) && near(p.net, d.net)) ?? period.find(p => kind(p.kind) === kind(d.kind))
}

// IRPF 2025 scales: state + Comunidad de Madrid. [upper limit, rate]
export const STATE: [number, number][] = [[12450, 0.095], [20200, 0.12], [35200, 0.15], [60000, 0.185], [300000, 0.225], [Infinity, 0.245]]
export const MADRID: [number, number][] = [[13362.22, 0.085], [19004.63, 0.107], [35425.68, 0.128], [57320.40, 0.174], [Infinity, 0.205]]
const MIN_STATE = 5550
const MIN_MADRID = 5956.65

export function charge(base: number, scale: [number, number][]) {
  let prev = 0
  return sum(scale, ([limit, rate]) => { const v = Math.max(0, Math.min(base, limit) - prev) * rate; prev = limit; return v })
}

export type TaxInput = { income: number, ss: number, contrib: number, reduction: number, expenses: number, extraDed: number, withheld: number }

export function taxcalc(i: TaxInput) {
  const base = Math.max(0, i.income + i.contrib - i.ss - i.expenses - i.reduction)
  const state = charge(base, STATE) - charge(Math.min(base, MIN_STATE), STATE)
  const madrid = charge(base, MADRID) - charge(Math.min(base, MIN_MADRID), MADRID)
  const tax = Math.max(0, state + madrid - i.extraDed)
  const rateAt = (s: [number, number][]) => s.find(x => base < x[0])![1]
  return {
    base, state, madrid, tax,
    refund: i.withheld - tax,
    marginal: (rateAt(STATE) + rateAt(MADRID)) * 100,
    effective: i.income > 0 ? tax / i.income * 100 : 0
  }
}

export type Annual = ReturnType<typeof annual>

/** One year's figures. `next` = the following year's payslips (incentives paid late belong to this year's work). */
export function annual(year: number, ps: Payslip[], next: Payslip[] = []) {
  ps = [...ps].sort(byPeriod)
  const last = ps.at(-1)!
  const prior = itemSum(ps, n => n === 'Incentivo Año Anterior')
  const nextPrior = itemSum(next, n => n === 'Incentivo Año Anterior')
  const fixed = itemSum(ps, n => FIXED.includes(n))
  const variable = itemSum(ps, n => n === 'Incentivos')
  const arrears = itemSum(ps, n => n === 'Atrasos Devengos')
  const salary = fixed + prior + variable + arrears
  const pension = (last.pensionMonthly || 0) * 12
  const taxIn: TaxInput = {
    income: last.taxbaseacc + itemSum(ps, isTax), ss: last.ssacc, contrib: pension, reduction: pension,
    expenses: 2000, extraDed: 0, withheld: last.taxacc
  }
  const c = Object.fromEntries(CATEGORIES.map(({ key }) => [key, 0])) as Cats
  for (const p of ps) for (const [k, v] of Object.entries(cats(p))) c[k as Cat] += v
  return {
    year, count: ps.length, last, taxIn, cats: c,
    salary, earned: salary - prior + nextPrior, fixed, prior, nextPrior, variable, arrears,
    gross: sum(ps, p => p.gross), ded: sum(ps, p => p.ded), net: sum(ps, p => p.net),
    espp: itemSum(ps, n => n.includes('ESPP'), 2), rsu: itemSum(ps, n => n === 'Acciones RSU (Especie)'),
    cps: itemSum(ps, n => n === 'Anticipo CPS', 2), employerSS: sum(ps, p => sum(p.employer, x => x[1])),
    pension, ss: last.ssacc, withheld: last.taxacc,
    estimate: taxcalc(taxIn)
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
    .filter((x: any) => Array.isArray(x) && x[0]).map((x: any) => [str(x[0]), num(x[1]), num(x[2])] as Item)
  const employer = (Array.isArray(i.employer) ? i.employer : []).slice(0, 50)
    .filter((x: any) => Array.isArray(x) && x[0]).map((x: any) => [str(x[0]), num(x[1])] as [string, number])
  return { year, month, kind: str(i.kind, 40), items, employer, ...Object.fromEntries(NUMBERS.map(k => [k, num(i[k])])) as Record<typeof NUMBERS[number], number> }
}
