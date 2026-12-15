<script setup lang="ts">
import type { TableColumn } from '@nuxt/ui'

useHead({ title: 'Resumen · financeBites' })
const { data, list, current: a, previous: p, all } = usePayslips()

const view = ref<'cats' | 'net'>('cats')
const views = [{ label: 'Reparto', value: 'cats' }, { label: 'Bruto y líquido', value: 'net' }]
const rows = computed(() => {
  const labels = monthLabels(list.value)
  return list.value.map((ps, i) => ({ id: ps.id, mes: labels[i], ...cats(ps), bruto: ps.gross, liquido: ps.net }))
})
// The chart's points are long-format ({ x: label, category, value }): map the label back to its payslip.
const openMonth = (pt: { datum: { x: string } } | null) => {
  const id = pt && rows.value.find(r => r.mes === pt.datum.x)?.id
  if (id) navigateTo({ path: '/nominas', query: { id } })
}
const series = computed(() => view.value === 'cats'
  ? CATEGORIES.map(c => ({ key: c.key, label: c.label, color: c.color }))
  : [{ key: 'bruto', label: 'Bruto', color: 'var(--chart-2)' }, { key: 'liquido', label: 'Líquido', color: 'var(--chart-1)' }])

const breakdown = computed(() => {
  if (!a.value) return []
  const total = sum(Object.values(a.value.cats), v => v)
  return CATEGORIES.map(c => ({ ...c, value: a.value!.cats[c.key], pct: a.value!.cats[c.key] / total * 100 })).filter(c => c.value > 0.5)
})

const refund = computed(() => a.value?.estimate.refund ?? 0)

// The year's withholding rate as Evolución draws it: withheld over gross; the hint has its change on the
// year before (same months, in points) and the rate printed on the payslips.
const withholding = computed(() => {
  const year = String(a.value?.year)
  const now = perYear(data.value).find(r => r.x === year)
  const change = perYear(data.value, 'yoy').find(r => r.x === year)?.rate
  if (!now || !Number.isFinite(now.rate)) return
  const hint = [
    change !== undefined && Number.isFinite(change) && `${change >= 0 ? '+' : ''}${change.toLocaleString('es-ES', { maximumFractionDigits: 1 })} p.p. vs año anterior`,
    Number.isFinite(now.printed) && `en nómina ${pct(now.printed)}`
  ].filter(Boolean).join(' · ')
  return { value: pct(now.rate), hint: hint.charAt(0).toUpperCase() + hint.slice(1) }
})
const columns: TableColumn<Annual>[] = [
  { accessorKey: 'year', header: 'Año' },
  { accessorKey: 'count', header: 'Nóminas', meta: { class: { th: 'text-right', td: 'text-right num' } } },
  money<Annual>('salary', 'Bruto salarial'),
  money<Annual>('earned', 'Atribuido al año'),
  money<Annual>('net', 'Líquido'),
  money<Annual>('withheld', 'IRPF retenido'),
  money<Annual>('ss', 'Seg. Social'),
  money<Annual>('espp', 'ESPP'),
  money<Annual>('refund', 'Renta estimada', r => r.estimate.refund)
]
</script>

<template>
  <UDashboardPanel id="home">
    <template #header>
      <AppNavbar title="Resumen" />
    </template>

    <template #body>
      <NoData v-if="!data.length" />
      <template v-else-if="a">
        <div class="grid gap-3 grid-cols-2 md:grid-cols-3 xl:grid-cols-5">
          <StatCard label="Bruto" icon="i-lucide-banknote" :value="eur(a.gross)" :hint="delta(a.gross, p?.gross) || `${a.count} nóminas`" />
          <StatCard label="Líquido" icon="i-lucide-wallet" :value="eur(a.net)" :hint="delta(a.net, p?.net) || `${pct(a.net / a.gross * 100)} del bruto`" />
          <StatCard label="IRPF retenido" icon="i-lucide-receipt" :value="eur(a.withheld)" :hint="`Tipo medio ${pct(a.withheld / a.estimate.base * 100 || 0)}`" />
          <StatCard v-if="withholding" label="Retenido / bruto" icon="i-lucide-percent" :value="withholding.value" :hint="withholding.hint" />
          <StatCard
            :label="refund >= 0 ? 'Renta: a devolver' : 'Renta: a pagar'"
            icon="i-lucide-landmark"
            :value="eur(Math.abs(refund))"
            :tone="refund >= 0 ? 'success' : 'error'"
            :hint="`Estimación · tramo marginal ${pct(a.estimate.marginal)}`"
          />
        </div>

        <div class="grid gap-4 lg:grid-cols-5">
          <UCard class="lg:col-span-3">
            <template #header>
              <div class="flex flex-wrap items-center justify-between gap-2">
                <div>
                  <h2 class="card-title">Mes a mes</h2>
                  <p class="text-xs text-muted">Pulsa un mes para abrir la nómina.</p>
                </div>
                <UTabs v-model="view" :items="views" :content="false" size="xs" />
              </div>
            </template>
            <UChart
              :key="view"
              type="bar"
              :data="rows"
              index="mes"
              :categories="series"
              :stacked="view === 'cats'"
              :format="eur0"
              :height="300"
              :aria-label="`Nóminas de ${a.year}, mes a mes`"
              class="cursor-pointer"
              @select="openMonth"
            />
          </UCard>
          <UCard class="lg:col-span-2">
            <template #header>
              <h2 class="card-title">A dónde va tu bruto</h2>
              <p class="text-xs text-muted">{{ a.year }} · <span class="num">{{ eur(a.gross) }}</span></p>
            </template>
            <div class="flex h-3 overflow-hidden rounded-full" role="img" :aria-label="breakdown.map(c => `${c.label} ${pct(c.pct)}`).join(', ')">
              <UTooltip v-for="c in breakdown" :key="c.key" :text="`${c.label}: ${eur(c.value)} · ${pct(c.pct)}`" :ui="{ text: 'private' }">
                <span class="h-full transition-opacity hover:opacity-80" :style="{ width: `${c.pct}%`, background: c.color }" />
              </UTooltip>
            </div>
            <ul class="mt-4">
              <li v-for="c in breakdown" :key="c.key" class="row-line">
                <span class="flex items-center gap-2"><i class="dot" :style="{ background: c.color }" />{{ c.label }}</span>
                <span class="num"><span class="text-muted text-xs mr-2">{{ pct(c.pct) }}</span>{{ eur(c.value) }}</span>
              </li>
            </ul>
          </UCard>
        </div>

        <TrendChart />

        <UCard :ui="{ body: 'p-0 sm:p-0' }">
          <template #header>
            <h2 class="card-title">Comparativa anual</h2>
            <p class="text-xs text-muted">«Atribuido al año» cuenta los incentivos cobrados al año siguiente.</p>
          </template>
          <UTable :data="[...all].reverse()" :columns="columns" class="text-sm" />
        </UCard>
      </template>
    </template>
  </UDashboardPanel>
</template>
