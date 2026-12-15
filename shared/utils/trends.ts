// "Evolución" on Resumen: payslip figures per year or per month, as they are or as change on an earlier period.
import { byPeriod, byYear, cats, MONTHS, sum, type Payslip } from './payroll'

const earned = (p: Payslip, names: string[]) => sum(p.items, x => names.includes(x[0]) ? x[1] : 0)

/** Colours are checked as a set: any two stay apart for colour-blind readers. A new metric needs a new check. */
export const METRICS = [
  { key: 'gross', label: 'Bruto', color: 'var(--chart-10)', get: (p: Payslip) => p.gross },
  { key: 'net', label: 'Líquido', color: 'var(--chart-1)', get: (p: Payslip) => p.net },
  { key: 'tax', label: 'IRPF retenido', color: 'var(--chart-2)', get: (p: Payslip) => cats(p).tax },
  { key: 'ss', label: 'Seguridad Social', color: 'var(--chart-3)', get: (p: Payslip) => cats(p).ss },
  { key: 'espp', label: 'Acciones ESPP', color: 'var(--chart-4)', get: (p: Payslip) => cats(p).espp },
  { key: 'rsu', label: 'Acciones RSU', color: 'var(--chart-8)', get: (p: Payslip) => earned(p, ['Acciones RSU (Especie)']) },
  { key: 'bonus', label: 'Incentivos', color: 'var(--chart-9)', get: (p: Payslip) => earned(p, ['Incentivos', 'Incentivo Año Anterior']) }
] as const
export type Metric = typeof METRICS[number]['key']
/** value: as they are. yoy: change on the same period a year before. mom: on the month before (months only). */
export type Compare = 'value' | 'yoy' | 'mom'
/**
 * `rate` = IRPF retenido over Bruto, in %. `printed` = the IRPF % printed on the payslips, weighted by their gross
 * (payslips without one left out). Compared, metrics are a % change and both rates a difference in points.
 */
type Totals = Record<Metric, number> & { rate: number, printed: number }
export type TrendRow = { x: string, id?: string } & Totals

function totals(ps: Payslip[]): Totals {
  const t = Object.fromEntries(METRICS.map(m => [m.key, sum(ps, m.get)])) as Record<Metric, number>
  const rated = ps.filter(p => p.rate > 0)
  const ratedGross = sum(rated, p => p.gross)
  return { ...t, rate: t.gross ? t.tax / t.gross * 100 : NaN, printed: ratedGross ? sum(rated, p => p.rate * p.gross) / ratedGross : NaN }
}

/** NaN = no base to compare with. */
const diff = (now: Totals, before: Totals) => ({
  ...Object.fromEntries(METRICS.map(({ key: k }) => [k, before[k] > 0.5 ? (now[k] - before[k]) / before[k] * 100 : NaN])),
  rate: now.rate - before.rate,
  printed: now.printed - before.printed
}) as Totals

/** Compared, a year is set against the one before over the months both have: a year in progress, or a first partial year, compares fairly. */
export function perYear(ps: Payslip[], compare: Compare = 'value'): TrendRow[] {
  const years = byYear(ps)
  const shared = (a: Payslip[], b: Payslip[]) => a.filter(p => b.some(q => q.month === p.month))
  return [...years].flatMap(([y, cur]) => {
    if (compare === 'value') return [{ x: String(y), ...totals(cur) }]
    const prev = years.get(y - 1)
    return prev ? [{ x: String(y), ...diff(totals(shared(cur, prev)), totals(shared(prev, cur))) }] : []
  })
}

/** One row per month that has payslips (extra pays added in), oldest first; compared, only months whose base has payslips. `id` = its first payslip. */
export function perMonth(ps: Payslip[], compare: Compare = 'value'): TrendRow[] {
  const months = new Map<string, Payslip[]>()
  const key = (y: number, m: number) => `${y}-${m}`
  for (const p of [...ps].sort(byPeriod)) months.set(key(p.year, p.month), [...(months.get(key(p.year, p.month)) || []), p])
  return [...months.values()].flatMap((list) => {
    const { year: y, month: m, id } = list[0]!
    const row = { x: `${MONTHS[m - 1]!.slice(0, 3)} ${String(y).slice(2)}`, id }
    if (compare === 'value') return [{ ...row, ...totals(list) }]
    const base = months.get(compare === 'yoy' ? key(y - 1, m) : m === 1 ? key(y - 1, 12) : key(y, m - 1))
    return base ? [{ ...row, ...diff(totals(list), totals(base)) }] : []
  })
}
