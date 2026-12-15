<script setup lang="ts">
// Evolución: the picked figures over every payslip, per year or per month, as they are or as change on an earlier period.
const { data } = usePayslips()
const mobile = useIsMobile()

const period = ref<'year' | 'month'>('year')
const compare = ref<Compare>('value')
const PERIODS = [{ label: 'Años', value: 'year' }, { label: 'Meses', value: 'month' }]
const compares = computed(() => [
  { label: 'Valor', value: 'value' },
  ...(byYear(data.value).size > 1 ? [{ label: 'Año contra año', value: 'yoy' }] : []),
  ...(period.value === 'month' ? [{ label: 'Mes contra mes', value: 'mom' }] : [])
])
watch(period, (p) => { if (p === 'year' && compare.value === 'mom') compare.value = 'yoy' })

const months = computed(() => period.value === 'month')
const base = computed(() => compare.value === 'mom' ? 'el mes anterior' : months.value ? 'el mismo mes del año anterior' : 'el año anterior, en los meses que tienen los dos')
const click = computed(() => months.value ? ' Pulsa un mes para abrir la nómina.' : '')
const hint = computed(() => (compare.value === 'value' ? (months.value ? 'Cada mes, con sus pagas extra.' : 'Total de cada año.') : `Variación sobre ${base.value}.`) + click.value)
const rateHint = computed(() => compare.value === 'value'
  ? `IRPF retenido sobre el bruto, y el tipo que figura en la nómina${months.value ? '' : ' (media ponderada por el bruto)'}.`
  : `Puntos de diferencia con ${base.value}.`)
const view = computed(() => `${PERIODS.find(p => p.value === period.value)!.label}, ${compares.value.find(c => c.value === compare.value)?.label}`)

const picked = ref<Metric[]>(['gross', 'net', 'tax', 'espp'])
const on = (k: Metric) => picked.value.includes(k)
const toggle = (k: Metric) => {
  if (!on(k)) picked.value = [...picked.value, k]
  else if (picked.value.length > 1) picked.value = picked.value.filter(x => x !== k)
}
// In METRICS order, whatever the click order: a figure keeps its colour and its place.
const series = computed(() => METRICS.filter(m => on(m.key)))

const rows = computed(() => (months.value ? perMonth : perYear)(data.value, compare.value))
const signed = (v: number, unit = '%') => `${v > 0 ? '+' : ''}${v.toLocaleString('es-ES', { maximumFractionDigits: 1 })} ${unit}`
const points = (v: number) => signed(v, 'p.p.')
// The printed rate is the reference line: neutral, so it takes no colour from a figure above.
const RATES = [
  { key: 'rate', label: 'Retenido sobre bruto', color: 'var(--chart-2)' },
  { key: 'printed', label: 'Tipo en la nómina', color: 'var(--ui-text-muted)' }
]
const openMonth = (pt: { datum: { x: string } } | null) => {
  const id = months.value && pt && rows.value.find(r => r.x === pt.datum.x)?.id
  if (id) navigateTo({ path: '/nominas', query: { id } })
}
</script>

<template>
  <UCard>
    <template #header>
      <div class="flex flex-wrap items-center justify-between gap-2">
        <div>
          <h2 class="card-title">
            Evolución
          </h2>
          <p class="card-hint">
            {{ hint }}
          </p>
        </div>
        <div class="flex flex-wrap gap-2">
          <UTabs v-model="period" :items="PERIODS" :content="false" size="xs" aria-label="Periodo" />
          <UTabs v-model="compare" :items="compares" :content="false" size="xs" aria-label="Comparar" />
        </div>
      </div>
      <div class="mt-3 flex flex-wrap gap-1.5" role="group" aria-label="Cifras del gráfico">
        <UButton
          v-for="m in METRICS"
          :key="m.key"
          size="xs"
          color="neutral"
          :variant="on(m.key) ? 'soft' : 'outline'"
          class="rounded-full"
          :class="{ 'text-muted': !on(m.key) }"
          :aria-pressed="on(m.key)"
          @click="toggle(m.key)"
        >
          <i class="dot" :style="{ background: on(m.key) ? m.color : 'var(--ui-border-accented)' }" />
          {{ m.label }}
        </UButton>
      </div>
    </template>
    <UChart
      :key="period + compare"
      :type="months ? 'line' : 'bar'"
      :data="rows"
      index="x"
      :categories="series"
      :legend="false"
      :format="compare === 'value' ? eur0 : signed"
      :height="mobile ? 240 : 300"
      :aria-label="`Evolución de ${series.map(s => s.label).join(', ')}: ${view}`"
      :class="{ 'cursor-pointer': months }"
      @select="openMonth"
    />

    <div class="mt-6 border-t border-default pt-4">
      <h3 class="card-title">
        Tipo de retención
      </h3>
      <p class="card-hint">
        {{ rateHint }}
      </p>
      <UChart
        :key="period + compare"
        :type="months ? 'line' : 'bar'"
        :data="rows"
        index="x"
        :categories="RATES"
        :format="compare === 'value' ? pct : points"
        :height="220"
        :aria-label="`Tipo de retención: ${view}`"
        :class="['mt-2', { 'cursor-pointer': months }]"
        @select="openMonth"
      />
    </div>
  </UCard>
</template>
