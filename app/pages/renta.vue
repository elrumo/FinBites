<script setup lang="ts">
import type { TableColumn } from '@nuxt/ui'

useHead({ title: 'Renta · financeBites' })
const { data, current: a } = usePayslips()

// What the payslips say, plus what the renta wizard or the assistant added (RentaWizard), plus whatever the user
// changed here (cleared on reset or another year).
const { profiles } = useRenta()
const edits = ref<Partial<TaxInput>>({})
const form = computed<TaxInput>(() => ({ ...withProfile(a.value!.taxIn, profiles.value.find(p => p.year === a.value!.year)), ...edits.value }))
const reset = () => { edits.value = {} }
watch(() => a.value?.year, reset)
const law = computed(() => lawFor(a.value!.year))
const r = computed(() => taxcalc(form.value, law.value))

const FIELDS: { key: keyof TaxInput, label: string, help: string }[] = [
  { key: 'income', label: 'Rendimiento del trabajo', help: 'Base IRPF acumulada de diciembre + ingresos a cuenta no repercutidos' },
  { key: 'general', label: 'Otros ingresos de la base general', help: 'Otro pagador, paro, alquileres, imputación de inmuebles' },
  { key: 'ss', label: 'Cotizaciones a la Seguridad Social', help: 'Gasto deducible' },
  { key: 'contrib', label: 'Contribución de la empresa al plan', help: 'Se imputa como rendimiento' },
  { key: 'reduction', label: 'Reducciones de la base', help: 'Planes de pensiones (normalmente igual a la contribución), tributación conjunta' },
  { key: 'expenses', label: 'Otros gastos deducibles', help: '2.000 € generales (art. 19 LIRPF), cuotas sindicales, colegio profesional' },
  { key: 'family', label: 'Mínimo familiar y por discapacidad', help: 'Hijos, ascendientes, edad, discapacidad; además del mínimo personal' },
  { key: 'savings', label: 'Base del ahorro', help: 'Ganancias (o pérdidas) por ventas, dividendos, intereses. Tributa al 19–30 %' },
  { key: 'extraDed', label: 'Deducciones en la cuota', help: 'Alquiler, donativos, autonómicas…' },
  { key: 'withheld', label: 'Retenciones e ingresos a cuenta', help: 'Lo que ya te han retenido, y deducciones reembolsables (maternidad)' }
]
const euro = { style: 'currency', currency: 'EUR' } as const

type Bracket = { from: number, to: number, state: number, madrid: number, used: number, active: boolean }
const brackets = computed<Bracket[]>(() => {
  const { state, madrid } = law.value
  const bounds = [0, ...new Set([...state, ...madrid].map(x => x[0]))].sort((x, y) => x - y)
  return bounds.slice(0, -1).map((from, i) => {
    const to = bounds[i + 1]!
    return { from, to, state: state.find(x => from < x[0])![1], madrid: madrid.find(x => from < x[0])![1], used: Math.max(0, Math.min(r.value.base, to) - from), active: r.value.base >= from && r.value.base < to }
  })
})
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
          <StatCard label="Base liquidable" icon="i-lucide-scale" :value="eur(r.base)" :hint="`Tramo marginal ${pct(r.marginal)}${r.savings ? ` · Ahorro ${eur0(r.savings)}` : ''}`" />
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

        <RentaWizard :year="a.year" />

        <div class="grid gap-4 lg:grid-cols-5">
          <UCard class="lg:col-span-2">
            <template #header>
              <div class="flex items-center justify-between gap-2">
                <div>
                  <h2 class="card-title">Escenario {{ a.year }}</h2>
                  <p class="text-xs text-muted">Rellenado con tus nóminas y el asistente de la renta. Cambia lo que quieras.</p>
                </div>
                <UButton icon="i-lucide-rotate-ccw" label="Restablecer" color="neutral" variant="ghost" size="sm" @click="reset" />
              </div>
            </template>
            <div class="space-y-4">
              <UFormField v-for="f in FIELDS" :key="f.key" :label="f.label" :description="f.help">
                <UInputNumber :model-value="form[f.key]" @update:model-value="v => edits[f.key] = v ?? 0" :min="f.key === 'savings' || f.key === 'general' ? undefined : 0" :step="100" :format-options="euro" locale="es-ES" class="w-full private" />
              </UFormField>
            </div>
          </UCard>

          <div class="lg:col-span-3 space-y-4">
            <UCard :ui="{ body: 'p-0 sm:p-0' }">
              <template #header>
                <h2 class="card-title">Tramos IRPF {{ law.year }} · Estado + Comunidad de Madrid</h2>
                <p class="text-xs text-muted">Antes de aplicar el mínimo personal ({{ eur(law.minimum.state) }} estatal, {{ eur(law.minimum.madrid) }} Madrid).</p>
              </template>
              <UTable :data="brackets" :columns="columns" :meta="{ class: { tr: rowClass } }" class="text-sm" />
            </UCard>
            <UAlert
              color="neutral"
              variant="subtle"
              icon="i-lucide-info"
              title="Estimación orientativa"
              description="Tus nóminas más lo que le cuentes al asistente de la renta, con la escala estatal, la de la Comunidad de Madrid y la del ahorro. Si vives en otra comunidad, la cuota autonómica cambia. No sustituye al borrador de la Agencia Tributaria."
            />
            <RentaSources :year="a.year" />
          </div>
        </div>
      </template>
    </template>
  </UDashboardPanel>
</template>
