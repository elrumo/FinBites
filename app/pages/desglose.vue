<script setup lang="ts">
import type { TableColumn } from '@nuxt/ui'

const { t } = useI18n()
useHead({ title: `${t('Desglose')} · FinBites` })
const UBadge = resolveComponent('UBadge')
const { data, list, current: a } = usePayslips()
const search = ref('')
// The year's ESPP and RSU at today's price (Resumen › Tus acciones has the ticker).
const { quote, lots } = useShares()
const today = (kind: Lot['kind'], fallback: string) => {
  const x = holding(lots.value.filter(l => l.year === a.value?.year && l.kind === kind))
  return quote.value && x.shares ? t('Hoy valen {value} ({change})', { value: eur(x.value), change: `${x.pct >= 0 ? '+' : ''}${pct(x.pct)}` }) : fallback
}

const donut = computed(() => CATEGORIES.map(c => ({ name: t(c.label), value: Math.round(a.value?.cats[c.key] || 0) })).filter(d => d.value > 0))
const colorOf = Object.fromEntries(CATEGORIES.map(c => [t(c.label), c.color]))

type Row = { concept: string, cat: string, earning: number, deduction: number, months: number }
const LABEL = Object.fromEntries(CATEGORIES.map(c => [c.key, t(c.label)])) as Record<Cat, string>
const concepts = computed(() => {
  const map = new Map<string, Row>()
  for (const p of list.value) for (const x of p.items) {
    const [concept, e, d] = x
    const r = map.get(concept) || { concept, cat: d ? LABEL[category(x)] : t('Devengo'), earning: 0, deduction: 0, months: 0 }
    Object.assign(r, { earning: r.earning + e, deduction: r.deduction + d, months: r.months + 1 })
    map.set(concept, r)
  }
  return [...map.values()].sort((x, y) => y.deduction - x.deduction || y.earning - x.earning)
})

// Narrowed by kind (chips) and by name (search), for both the table and the phone list.
const kind = ref<'all' | 'earning' | 'deduction'>('all')
const kinds = [{ label: t('Todos'), value: 'all' }, { label: t('Devengos'), value: 'earning' }, { label: t('Deducciones'), value: 'deduction' }]
const shown = computed(() => {
  const q = search.value.trim().toLocaleLowerCase('es')
  return concepts.value.filter(r => (kind.value === 'all' || (kind.value === 'earning' ? r.earning : r.deduction))
    && (!q || r.concept.toLocaleLowerCase('es').includes(q) || r.cat.toLocaleLowerCase('es').includes(q)))
})
const total = computed(() => sum(donut.value, d => d.value))

const columns: TableColumn<Row>[] = [
  { accessorKey: 'concept', header: t('Concepto'), meta: { class: { td: 'whitespace-normal font-medium text-highlighted' } } },
  { accessorKey: 'cat', header: t('Grupo'), cell: ({ row }) => h(UBadge, { label: row.original.cat, color: row.original.cat === t('Devengo') ? 'primary' : 'neutral', variant: 'subtle' }) },
  money<Row>('earning', t('Devengo')),
  money<Row>('deduction', t('Deducción')),
  { accessorKey: 'months', header: t('Meses'), meta: { class: { th: 'text-right', td: 'text-right num text-muted' } } }
]
</script>

<template>
  <UDashboardPanel id="breakdown">
    <template #header>
      <AppNavbar section="sueldo" :title="t('Desglose')" :description="a ? t('Lo que cobras en acciones, lo que paga tu empresa y cada concepto de {year}', { year: a.year }) : undefined" />
    </template>

    <template #body>
      <NoData v-if="!data.length" />
      <template v-else-if="a">
        <div class="grid-stats shrink-0">
          <StatCard :label="t('Acciones ESPP')" icon="i-lucide-chart-candlestick" :value="eur(a.espp)" :hint="today('espp', t('Aportado desde la nómina'))" class="rise" />
          <StatCard :label="t('RSU devengadas')" icon="i-lucide-gem" :value="eur(a.rsu)" :hint="today('rsu', t('Bruto en especie, no acciones netas'))" class="rise" style="--i: 1" />
          <StatCard :label="t('Cotiza la empresa')" icon="i-lucide-building-2" :value="eur(a.employerSS)" :hint="t('Lo paga aparte: no sale de tu sueldo')" class="rise" style="--i: 2" />
          <StatCard :label="t('Plan de pensiones')" icon="i-lucide-piggy-bank" :value="eur(a.pension)" :hint="t('Aportación de la empresa')" class="rise" style="--i: 3" />
        </div>

        <div class="grid gap-5 sm:gap-6 lg:grid-cols-3">
          <UCard>
            <template #header>
              <h2 class="card-title">
                {{ t('Reparto del bruto') }}
              </h2>
              <p class="card-hint">
                {{ t('Cada euro bruto de {year}, por destino.', { year: a.year }) }}
              </p>
            </template>
            <UChart type="donut" :data="donut" index="name" :categories="['value']" :legend="false" :thickness="26" :colors="donut.map(d => colorOf[d.name]!)" :format="eur0" :height="220" :aria-label="t('Reparto del bruto de {year}', { year: a.year })">
              <template #center>
                <div class="text-center">
                  <p class="eyebrow">
                    {{ t('Bruto') }}
                  </p>
                  <p class="num font-semibold text-highlighted">
                    {{ eur0(a.gross) }}
                  </p>
                </div>
              </template>
            </UChart>
            <ul class="mt-4">
              <li v-for="d in donut" :key="d.name" class="row-line">
                <span class="flex min-w-0 items-center gap-2.5"><i class="dot" :style="{ background: colorOf[d.name] }" /><span class="truncate">{{ d.name }}</span></span>
                <span class="num"><span class="mr-2 text-xs text-muted">{{ pct(d.value / total * 100) }}</span><span class="font-medium text-highlighted">{{ eur0(d.value) }}</span></span>
              </li>
            </ul>
          </UCard>

          <UCard class="lg:col-span-2" :ui="{ body: 'p-0 sm:p-0' }">
            <template #header>
              <div class="flex flex-wrap items-center justify-between gap-3">
                <div>
                  <h2 class="card-title">
                    {{ t('Todos los conceptos de {year}', { year: a.year }) }}
                  </h2>
                  <p class="card-hint">
                    {{ t('Sumados entre todas tus nóminas del año.') }}
                  </p>
                </div>
                <UInput v-model="search" icon="i-lucide-search" :placeholder="t('Buscar concepto')" :aria-label="t('Buscar concepto')" class="max-sm:w-full sm:w-56" />
              </div>
              <UTabs v-model="kind" :items="kinds" :content="false" size="xs" class="mt-3 w-fit" />
            </template>
            <!-- Phones: a row per concept with its amount signed (+ cobrado, − descontado). -->
            <ul class="divide-y divide-default sm:hidden">
              <li v-for="r in shown" :key="r.concept" class="flex items-center justify-between gap-3 px-5 py-3">
                <div class="min-w-0">
                  <p class="text-sm font-medium text-highlighted">
                    {{ r.concept }}
                  </p>
                  <p class="text-xs text-muted">
                    {{ r.cat }} · {{ t('{n} meses', { n: r.months }) }}
                  </p>
                </div>
                <p class="text-right text-sm">
                  <span v-if="r.earning" class="num block font-medium text-highlighted">+{{ eur(r.earning) }}</span>
                  <span v-if="r.deduction" class="num block text-muted">−{{ eur(r.deduction) }}</span>
                </p>
              </li>
              <li v-if="!shown.length" class="px-5 py-8 text-center text-sm text-muted">
                {{ t('Ningún concepto coincide.') }}
              </li>
            </ul>
            <UTable :data="shown" :columns="columns" sticky class="max-h-[32rem] text-sm max-sm:hidden" :empty="t('Ningún concepto coincide.')" />
          </UCard>
        </div>
      </template>
    </template>
  </UDashboardPanel>
</template>
