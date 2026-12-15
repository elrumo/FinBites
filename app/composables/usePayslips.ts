// The signed-in user's payslips and the year being looked at, shared by every page.
export function usePayslips() {
  const { data, status, refresh } = useFetch<Payslip[]>('/api/payslips', { key: 'payslips', default: () => [] })
  const grouped = computed(() => byYear(data.value))
  const years = computed(() => [...grouped.value.keys()].sort((a, b) => b - a))
  // Derived, not synced by a watcher: the server render and the client agree on the year.
  const picked = useState<number | undefined>('year')
  const year = computed<number | undefined>({
    get: () => picked.value && grouped.value.has(picked.value) ? picked.value : years.value[0],
    set: (v) => { picked.value = v }
  })

  const list = computed(() => (year.value && grouped.value.get(year.value)) || [])
  const summary = (y: number) => grouped.value.has(y) ? annual(y, grouped.value.get(y)!, grouped.value.get(y + 1)) : undefined
  const current = computed(() => year.value ? summary(year.value) : undefined)
  const previous = computed(() => year.value ? summary(year.value - 1) : undefined)
  const all = computed(() => [...years.value].reverse().map(summary).filter(a => !!a))

  return { data, status, refresh, years, year, list, current, previous, all }
}

/** Download text as a file. */
export function download(name: string, text: string, type = 'application/json') {
  const a = Object.assign(document.createElement('a'), { href: URL.createObjectURL(new Blob([text], { type })), download: name })
  a.click()
  URL.revokeObjectURL(a.href)
}

/** "+3,2 %" change between two amounts, for KPI hints. */
export const delta = (now: number, before?: number) =>
  before ? `${now >= before ? '+' : ''}${((now - before) / Math.abs(before) * 100).toLocaleString('es-ES', { maximumFractionDigits: 1 })} % vs año anterior` : ''

/** A right-aligned euro column for UTable. */
export const money = <T>(key: string, header: string, get: (row: T) => number = (r: any) => r[key], total?: () => number) => ({
  id: key, header, meta: { class: { th: 'text-right', td: 'text-right num' } },
  cell: ({ row }: { row: { original: T } }) => { const v = get(row.original); return Math.abs(v) < 0.005 ? '—' : eur(v) },
  footer: total && (() => totalCell(total()))
})

/** A table total. Footer cells take the column's `th` class, so the amount carries its own `num`. */
export const totalCell = (v: number) => h('span', { class: 'num' }, eur(v))

/** Whole euros, for chart axes and tooltips. */
export const eur0 = (v: number) => v.toLocaleString('es-ES', { style: 'currency', currency: 'EUR', maximumFractionDigits: 0 })

/** Month labels that stay unique when a month has a second (complementary) payslip. */
export function monthLabels(ps: Payslip[]) {
  const seen = new Map<string, number>()
  return ps.map((p) => {
    const m = MONTHS[p.month - 1]!.slice(0, 3)
    const n = (seen.get(m) || 0) + 1
    seen.set(m, n)
    return n > 1 ? `${m} ${n}` : m
  })
}
