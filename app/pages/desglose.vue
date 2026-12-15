<script setup lang="ts">
import type { TableColumn } from '@nuxt/ui'

useHead({ title: 'Desglose · financeBites' })
const UBadge = resolveComponent('UBadge')
const { data, list, current: a } = usePayslips()
const search = ref('')
// The year's ESPP and RSU at today's price (Resumen › Tus acciones has the ticker).
const { quote, lots } = useShares()
const today = (kind: Lot['kind'], fallback: string) => {
  const t = holding(lots.value.filter(l => l.year === a.value?.year && l.kind === kind))
  return quote.value && t.shares ? `Hoy valen ${eur(t.value)} (${t.pct >= 0 ? '+' : ''}${pct(t.pct)})` : fallback
}

const donut = computed(() => CATEGORIES.map(c => ({ name: c.label, value: Math.round(a.value?.cats[c.key] || 0) })).filter(d => d.value > 0))
const colorOf = Object.fromEntries(CATEGORIES.map(c => [c.label, c.color]))

type Row = { concept: string, cat: string, earning: number, deduction: number, months: number }
const LABEL = Object.fromEntries(CATEGORIES.map(c => [c.key, c.label])) as Record<Cat, string>
const concepts = computed(() => {
  const map = new Map<string, Row>()
  for (const p of list.value) for (const x of p.items) {
    const [concept, e, d] = x
    const r = map.get(concept) || { concept, cat: d ? LABEL[category(x)] : 'Devengo', earning: 0, deduction: 0, months: 0 }
    Object.assign(r, { earning: r.earning + e, deduction: r.deduction + d, months: r.months + 1 })
    map.set(concept, r)
  }
  return [...map.values()].sort((x, y) => y.deduction - x.deduction || y.earning - x.earning)
})

const columns: TableColumn<Row>[] = [
  { accessorKey: 'concept', header: 'Concepto', meta: { class: { td: 'whitespace-normal font-medium text-highlighted' } } },
  { accessorKey: 'cat', header: 'Grupo', cell: ({ row }) => h(UBadge, { label: row.original.cat, color: row.original.cat === 'Devengo' ? 'primary' : 'neutral', variant: 'subtle' }) },
  money<Row>('earning', 'Devengo'),
  money<Row>('deduction', 'Deducción'),
  { accessorKey: 'months', header: 'Meses', meta: { class: { th: 'text-right', td: 'text-right num text-muted' } } }
]
</script>

<template>
  <UDashboardPanel id="breakdown">
    <template #header>
      <AppNavbar title="Desglose" />
    </template>

    <template #body>
      <NoData v-if="!data.length" />
      <template v-else-if="a">
        <div class="grid-stats">
          <StatCard label="Acciones ESPP" icon="i-lucide-chart-candlestick" :value="eur(a.espp)" :hint="today('espp', 'Aportado desde la nómina')" />
          <StatCard label="RSU devengadas" icon="i-lucide-gem" :value="eur(a.rsu)" :hint="today('rsu', 'Bruto en especie, no acciones netas')" />
          <StatCard label="Cotiza la empresa" icon="i-lucide-building-2" :value="eur(a.employerSS)" hint="Informativo, no sale de tu sueldo" />
          <StatCard label="Plan de pensiones" icon="i-lucide-piggy-bank" :value="eur(a.pension)" hint="Aportación de la empresa" />
        </div>

        <div class="grid gap-4 lg:grid-cols-3">
          <UCard>
            <template #header>
              <h2 class="card-title">Reparto del bruto</h2>
            </template>
            <UChart type="donut" :data="donut" index="name" :categories="['value']" :thickness="28" :colors="donut.map(d => colorOf[d.name]!)" :format="eur0" :height="260" :aria-label="`Reparto del bruto de ${a.year}`">
              <template #center>
                <div class="text-center">
                  <p class="eyebrow">Bruto</p>
                  <p class="num font-semibold text-highlighted">{{ eur0(a.gross) }}</p>
                </div>
              </template>
            </UChart>
          </UCard>

          <UCard class="lg:col-span-2" :ui="{ body: 'p-0 sm:p-0' }">
            <template #header>
              <div class="flex flex-wrap items-center justify-between gap-2">
                <h2 class="card-title">Todos los conceptos de {{ a.year }}</h2>
                <UInput v-model="search" icon="i-lucide-search" placeholder="Buscar concepto" size="sm" aria-label="Buscar concepto" class="w-52" />
              </div>
            </template>
            <UTable v-model:global-filter="search" :data="concepts" :columns="columns" sticky class="text-sm max-h-[32rem]" />
          </UCard>
        </div>
      </template>
    </template>
  </UDashboardPanel>
</template>
