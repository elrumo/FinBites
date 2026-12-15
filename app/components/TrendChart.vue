<script setup lang="ts">
// Evolución: the picked figures over every payslip, per year, as change on the year before, or per month.
const { data } = usePayslips()

type Mode = 'year' | 'change' | 'month'
const mode = ref<Mode>('year')
const modes = computed(() => [
  { label: 'Por año', value: 'year' },
  ...(byYear(data.value).size > 1 ? [{ label: 'Año contra año', value: 'change' }] : []),
  { label: 'Por mes', value: 'month' }
])
const HINT: Record<Mode, string> = {
  year: 'Total de cada año.',
  change: 'Variación sobre el año anterior, con los meses que tienen los dos.',
  month: 'Cada mes, con sus pagas extra. Pulsa un mes para abrir la nómina.'
}

const picked = ref<Metric[]>(['gross', 'net', 'tax', 'espp'])
const on = (k: Metric) => picked.value.includes(k)
const toggle = (k: Metric) => {
  if (!on(k)) picked.value = [...picked.value, k]
  else if (picked.value.length > 1) picked.value = picked.value.filter(x => x !== k)
}
// In METRICS order, whatever the click order: a figure keeps its colour and its place.
const series = computed(() => METRICS.filter(m => on(m.key)))

const rows = computed(() => ({ year: perYear, change: perYearChange, month: perMonth })[mode.value](data.value))
const signed = (v: number, unit = '%') => `${v > 0 ? '+' : ''}${v.toLocaleString('es-ES', { maximumFractionDigits: 1 })} ${unit}`
const points = (v: number) => signed(v, 'p.p.')
const RATE = [{ key: 'rate', label: 'Retención IRPF', color: 'var(--chart-2)' }]
const RATE_HINT: Record<Mode, string> = {
  year: 'IRPF retenido sobre el bruto de cada año.',
  change: 'Puntos de diferencia con el año anterior, en los mismos meses.',
  month: 'IRPF retenido sobre el bruto de cada mes.'
}
const openMonth = (pt: { datum: { x: string } } | null) => {
  const id = mode.value === 'month' && pt && rows.value.find(r => r.x === pt.datum.x)?.id
  if (id) navigateTo({ path: '/nominas', query: { id } })
}
</script>

<template>
  <UCard>
    <template #header>
      <div class="flex flex-wrap items-center justify-between gap-2">
        <div>
          <h2 class="card-title">Evolución</h2>
          <p class="text-xs text-muted">{{ HINT[mode] }}</p>
        </div>
        <UTabs v-model="mode" :items="modes" :content="false" size="xs" />
      </div>
      <div class="mt-3 flex flex-wrap gap-1" role="group" aria-label="Cifras del gráfico">
        <UButton
          v-for="m in METRICS"
          :key="m.key"
          size="xs"
          color="neutral"
          :variant="on(m.key) ? 'soft' : 'ghost'"
          :class="{ 'text-dimmed': !on(m.key) }"
          :aria-pressed="on(m.key)"
          @click="toggle(m.key)"
        >
          <i class="dot" :style="{ background: on(m.key) ? m.color : 'var(--ui-border-accented)' }" />
          {{ m.label }}
        </UButton>
      </div>
    </template>
    <UChart
      :key="mode"
      :type="mode === 'month' ? 'line' : 'bar'"
      :data="rows"
      index="x"
      :categories="series"
      :legend="false"
      :format="mode === 'change' ? signed : eur0"
      :height="300"
      :aria-label="`Evolución de ${series.map(s => s.label).join(', ')}: ${modes.find(m => m.value === mode)?.label}`"
      :class="{ 'cursor-pointer': mode === 'month' }"
      @select="openMonth"
    />

    <div class="mt-6 border-t border-default pt-4">
      <h3 class="card-title">Tipo de retención</h3>
      <p class="text-xs text-muted">{{ RATE_HINT[mode] }}</p>
      <UChart
        :key="mode"
        :type="mode === 'month' ? 'line' : 'bar'"
        :data="rows"
        index="x"
        :categories="RATE"
        :format="mode === 'change' ? points : pct"
        :height="200"
        :aria-label="`Tipo de retención: ${modes.find(m => m.value === mode)?.label}`"
        :class="['mt-2', { 'cursor-pointer': mode === 'month' }]"
        @select="openMonth"
      />
    </div>
  </UCard>
</template>
