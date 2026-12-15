<script setup lang="ts">
import type { TableColumn } from '@nuxt/ui'

useHead({ title: 'Renta · financeBites' })
const { data, current: a } = usePayslips()

// What the payslips say, plus whatever the user changed (cleared on reset or another year).
const edits = ref<Partial<TaxInput>>({})
const form = computed<TaxInput>(() => ({ ...a.value!.taxIn, ...edits.value }))
const reset = () => { edits.value = {} }
watch(() => a.value?.year, reset)
const r = computed(() => taxcalc(form.value))

const FIELDS: { key: keyof TaxInput, label: string, help: string }[] = [
  { key: 'income', label: 'Rendimiento del trabajo', help: 'Base IRPF acumulada de diciembre + ingresos a cuenta no repercutidos' },
  { key: 'ss', label: 'Cotizaciones a la Seguridad Social', help: 'Gasto deducible' },
  { key: 'contrib', label: 'Contribución de la empresa al plan', help: 'Se imputa como rendimiento' },
  { key: 'reduction', label: 'Reducción por plan de pensiones', help: 'Normalmente igual a la contribución' },
  { key: 'expenses', label: 'Otros gastos deducibles', help: '2.000 € generales (art. 19 LIRPF)' },
  { key: 'extraDed', label: 'Deducciones en la cuota', help: 'Alquiler, donativos, autonómicas…' },
  { key: 'withheld', label: 'Retenciones e ingresos a cuenta', help: 'Lo que ya te han retenido' }
]
const euro = { style: 'currency', currency: 'EUR' } as const

const BOUNDS = [0, ...new Set([...STATE, ...MADRID].map(x => x[0]))].sort((x, y) => x - y)
type Bracket = { from: number, to: number, state: number, madrid: number, used: number, active: boolean }
const brackets = computed<Bracket[]>(() => BOUNDS.slice(0, -1).map((from, i) => {
  const to = BOUNDS[i + 1]!
  return { from, to, state: STATE.find(x => from < x[0])![1], madrid: MADRID.find(x => from < x[0])![1], used: Math.max(0, Math.min(r.value.base, to) - from), active: r.value.base >= from && r.value.base < to }
}))
const rate = (v: number) => pct(v * 100)
const right = { class: { th: 'text-right', td: 'text-right num' } }
const columns: TableColumn<Bracket>[] = [
  { id: 'range', header: 'Base liquidable', cell: ({ row: { original: b } }) => `${eur0(b.from)} – ${Number.isFinite(b.to) ? eur0(b.to) : 'en adelante'}` },
  { id: 'state', header: 'Estatal', meta: right, cell: ({ row }) => rate(row.original.state) },
  { id: 'madrid', header: 'Madrid', meta: right, cell: ({ row }) => rate(row.original.madrid) },
  { id: 'total', header: 'Total', meta: right, cell: ({ row }) => rate(row.original.state + row.original.madrid) },
  money<Bracket>('used', 'Tu base en el tramo'),
  money<Bracket>('quota', 'Cuota del tramo', b => b.used * (b.state + b.madrid))
]
const rowClass = ({ original: b }: { original: Bracket }) => b.active ? 'bg-primary/10 font-semibold' : b.used ? '' : 'text-muted'
</script>

<template>
  <UDashboardPanel id="tax">
    <template #header>
      <AppNavbar title="Declaración de la renta" />
    </template>

    <template #body>
      <NoData v-if="!data.length" />
      <template v-else-if="a">
        <div class="grid-stats">
          <StatCard label="Base liquidable" icon="i-lucide-scale" :value="eur(r.base)" :hint="`Tramo marginal ${pct(r.marginal)}`" />
          <StatCard label="Cuota estimada" icon="i-lucide-calculator" :value="eur(r.tax)" :hint="`Estatal ${eur0(r.state)} · Madrid ${eur0(r.madrid)}`" />
          <StatCard label="Ya retenido" icon="i-lucide-receipt" :value="eur(form.withheld)" :hint="`Tipo efectivo ${pct(r.effective)}`" />
          <StatCard
            :label="r.refund >= 0 ? 'A devolver' : 'A pagar'"
            icon="i-lucide-landmark"
            :value="eur(Math.abs(r.refund))"
            :tone="r.refund >= 0 ? 'success' : 'error'"
            :hint="`Campaña ${a.year + 1}`"
          />
        </div>

        <div class="grid gap-4 lg:grid-cols-5">
          <UCard class="lg:col-span-2">
            <template #header>
              <div class="flex items-center justify-between gap-2">
                <div>
                  <h2 class="card-title">Escenario {{ a.year }}</h2>
                  <p class="text-xs text-muted">Rellenado con tus nóminas. Cambia lo que quieras.</p>
                </div>
                <UButton icon="i-lucide-rotate-ccw" label="Restablecer" color="neutral" variant="ghost" size="sm" @click="reset" />
              </div>
            </template>
            <div class="space-y-4">
              <UFormField v-for="f in FIELDS" :key="f.key" :label="f.label" :description="f.help">
                <UInputNumber :model-value="form[f.key]" @update:model-value="v => edits[f.key] = v ?? 0" :min="0" :step="100" :format-options="euro" locale="es-ES" class="w-full private" />
              </UFormField>
            </div>
          </UCard>

          <div class="lg:col-span-3 space-y-4">
            <UCard :ui="{ body: 'p-0 sm:p-0' }">
              <template #header>
                <h2 class="card-title">Tramos IRPF · Estado + Comunidad de Madrid</h2>
                <p class="text-xs text-muted">Antes de aplicar el mínimo personal (5.550 € estatal, 5.956,65 € Madrid).</p>
              </template>
              <UTable :data="brackets" :columns="columns" :meta="{ class: { tr: rowClass } }" class="text-sm" />
            </UCard>
            <UAlert
              color="neutral"
              variant="subtle"
              icon="i-lucide-info"
              title="Estimación orientativa"
              description="Solo rendimientos del trabajo, con el mínimo personal general. No incluye otros ingresos, ventas de acciones, dividendos ni deducciones que no introduzcas. No sustituye al borrador de la Agencia Tributaria."
            />
          </div>
        </div>
      </template>
    </template>
  </UDashboardPanel>
</template>
