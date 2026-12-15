// The signed-in user's payslips (lite: this browser's) and the year being looked at, shared by every page.
export function usePayslips() {
  const { data, status, refresh } = useRuntimeConfig().public.lite
    ? useLocalPayslips()
    : useFetch<Payslip[]>('/api/payslips', { key: 'payslips', default: () => [] })
  const grouped = computed(() => byYear(data.value))
  const years = computed(() => [...grouped.value.keys()].sort((a, b) => b - a))
  // Derived, not synced by a watcher: the server render and the client agree on the year.
  const picked = useState<number | undefined>('year')
  const year = computed<number | undefined>({
    get: () => picked.value && grouped.value.has(picked.value) ? picked.value : years.value[0],
    set: (v) => { picked.value = v }
  })

  const list = computed(() => (year.value && grouped.value.get(year.value)) || [])
  // The renta estimate counts what the renta wizard or the assistant added for that year (useRenta).
  const renta = useRenta().profiles
  const summary = (y: number) => {
    if (!grouped.value.has(y)) return undefined
    const a = annual(y, grouped.value.get(y)!, grouped.value.get(y + 1))
    return { ...a, estimate: taxcalc(withProfile(a.taxIn, renta.value.find(p => p.year === y)), lawFor(y)) }
  }
  const current = computed(() => year.value ? summary(year.value) : undefined)
  const previous = computed(() => year.value ? summary(year.value - 1) : undefined)
  const all = computed(() => [...years.value].reverse().map(summary).filter(a => !!a))

  return { data, status, refresh, years, year, list, current, previous, all }
}

const pdfForm = (file: File, model?: string) => {
  const body = new FormData()
  body.append('file', file)
  if (model) body.append('model', model)
  return body
}
/** The account's payslips on the server. `localApi` (app/utils/lite.ts) does the same in the browser. */
const serverApi: typeof localApi = {
  upload: (file, model) => $fetch<Payslip>('/api/payslips', { method: 'POST', body: pdfForm(file, model) }),
  importRows: body => $fetch<{ imported: number, skipped: number }>('/api/payslips/import', { method: 'POST', body: body as any }),
  remove: async (id) => { await $fetch(`/api/payslips/${id}`, { method: 'DELETE' }) },
  reparse: (id, model) => $fetch<Payslip>(`/api/payslips/${id}/reparse`, { method: 'POST', body: { model } }),
  replacePdf: (id, file, model) => $fetch<Payslip>(`/api/payslips/${id}/pdf`, { method: 'POST', body: pdfForm(file, model) }),
  pdfUrl: async id => `/api/payslips/${id}/pdf`
}
export const usePayslipApi = () => useRuntimeConfig().public.lite ? localApi : serverApi

/** Models the user may pick, default first: the server's allowed list, or (lite) the ones saved in Ajustes. */
export function useModels() {
  if (useRuntimeConfig().public.lite) return useState<string[]>('models', () => readAi().models)
  return useFetch<string[]>('/api/models', { key: 'models', default: () => [], server: false }).data
}

/** Download text as a file. */
export function download(name: string, text: string, type = 'application/json') {
  const a = Object.assign(document.createElement('a'), { href: URL.createObjectURL(new Blob([text], { type })), download: name })
  a.click()
  URL.revokeObjectURL(a.href)
}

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
