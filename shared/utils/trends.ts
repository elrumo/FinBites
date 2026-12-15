// "Evolución" on Resumen: payslip figures summed per year or per month, or each year's change on the one before.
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
/** `rate` = IRPF retenido over Bruto, in %; its change on the year before is in points. */
export type TrendRow = { x: string, id?: string, rate: number } & Record<Metric, number>

function totals(ps: Payslip[]) {
  const t = Object.fromEntries(METRICS.map(m => [m.key, sum(ps, m.get)])) as Record<Metric, number>
  return { ...t, rate: t.gross ? t.tax / t.gross * 100 : NaN }
}

export const perYear = (ps: Payslip[]): TrendRow[] => [...byYear(ps)].map(([y, list]) => ({ x: String(y), ...totals(list) }))

/** One row per month that has payslips (extra pays added in), oldest first. `id` = its first payslip. */
export function perMonth(ps: Payslip[]): TrendRow[] {
  const months = new Map<string, Payslip[]>()
  for (const p of [...ps].sort(byPeriod)) months.set(`${p.year}-${p.month}`, [...(months.get(`${p.year}-${p.month}`) || []), p])
  return [...months.values()].map(([p, ...rest]) => ({ x: `${MONTHS[p!.month - 1]!.slice(0, 3)} ${String(p!.year).slice(2)}`, id: p!.id, ...totals([p!, ...rest]) }))
}

/** % change on the year before, over the months both have: a year in progress, or a first partial year, compares fairly. NaN = no base. */
export function perYearChange(ps: Payslip[]): TrendRow[] {
  const years = byYear(ps)
  const shared = (a: Payslip[], b: Payslip[]) => a.filter(p => b.some(q => q.month === p.month))
  return [...years].flatMap(([y, cur]) => {
    const prev = years.get(y - 1)
    if (!prev) return []
    const [now, before] = [totals(shared(cur, prev)), totals(shared(prev, cur))]
    const change = Object.fromEntries(METRICS.map(({ key: k }) => [k, before[k] > 0.5 ? (now[k] - before[k]) / before[k] * 100 : NaN]))
    return [{ x: String(y), ...change, rate: now.rate - before.rate } as TrendRow]
  })
}
