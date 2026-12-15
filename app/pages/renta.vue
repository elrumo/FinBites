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
// The outcome reads as a sum: what was withheld, minus what is due, is what comes back (or is still owed).
const good = computed(() => r.value.refund >= 0)
</script>

<template>
  <UDashboardPanel id="tax">
    <template #header>
      <AppNavbar title="Renta" :description="a ? `Tu declaración de ${a.year} (campaña ${a.year + 1}), estimada con tus nóminas` : undefined" />
    </template>

    <template #body>
      <NoData v-if="!data.length" />
      <template v-else-if="a">
        <!-- The answer first, then the three lines it comes from. -->
        <section class="surface rise relative shrink-0 overflow-hidden p-5 sm:p-7" aria-labelledby="renta-title">
          <div aria-hidden="true" class="pointer-events-none absolute -top-32 -left-20 size-80 rounded-full blur-3xl" :class="good ? 'bg-success/10' : 'bg-error/10'" />
          <div class="relative grid gap-7 lg:grid-cols-[minmax(0,1fr)_minmax(0,25rem)] lg:gap-12">
            <div class="min-w-0">
              <p class="eyebrow">
                Renta {{ a.year }} · campaña {{ a.year + 1 }} · estimación
              </p>
              <h2 id="renta-title" class="mt-3 text-sm font-medium text-muted">
                {{ good ? 'Hacienda te devolverá unos' : 'Te tocará pagar unos' }}
              </h2>
              <p class="num display mt-1 text-[2.6rem] leading-none sm:text-[3.5rem]" :class="good ? 'text-success' : 'text-error'">
                {{ eur(Math.abs(r.refund)) }}
              </p>
              <p class="mt-3 max-w-prose text-sm text-muted">
                {{ good ? 'En tus nóminas te retuvieron más IRPF del que te corresponde: la diferencia vuelve a ti.' : 'En tus nóminas te retuvieron menos IRPF del que te corresponde: te falta pagar la diferencia.' }}
                Pagas un <span class="num font-medium text-default">{{ pct(r.effective) }}</span> de media; tu último euro, un <span class="num font-medium text-default">{{ pct(r.marginal) }}</span>.
              </p>
            </div>

            <dl class="self-center rounded-xl bg-elevated/50 px-4 py-2 text-sm ring ring-default">
              <div class="flex items-start justify-between gap-3 py-2.5">
                <dt>
                  <span class="font-medium text-highlighted">Ya te retuvieron</span>
                  <span class="block text-xs text-muted">IRPF de tus nóminas de {{ a.year }}</span>
                </dt>
                <dd class="num font-medium text-highlighted">
                  {{ eur(form.withheld) }}
                </dd>
              </div>
              <div class="flex items-start justify-between gap-3 py-2.5">
                <dt>
                  <span class="font-medium text-highlighted">Te corresponde pagar</span>
                  <span class="block text-xs text-muted">Estatal <span class="num">{{ eur0(r.state) }}</span> + Madrid <span class="num">{{ eur0(r.madrid) }}</span>, sobre una base de <span class="num">{{ eur0(r.base) }}</span>{{ r.savings ? ` (ahorro ${eur0(r.savings)})` : '' }}</span>
                </dt>
                <dd class="num font-medium text-highlighted">
                  −{{ eur(r.tax) }}
                </dd>
              </div>
              <div class="flex items-center justify-between gap-3 border-t border-accented py-3">
                <dt class="font-semibold text-highlighted">
                  {{ good ? 'A devolver' : 'A pagar' }}
                </dt>
                <dd class="num font-semibold" :class="good ? 'text-success' : 'text-error'">
                  {{ eur(Math.abs(r.refund)) }}
                </dd>
              </div>
            </dl>
          </div>
        </section>

        <RentaWizard :year="a.year" />

        <div class="grid gap-5 sm:gap-6 lg:grid-cols-5">
          <UCard class="lg:col-span-2">
            <template #header>
              <div class="flex items-start justify-between gap-2">
                <div>
                  <h2 class="card-title">
                    Tus datos de {{ a.year }}
                  </h2>
                  <p class="card-hint">
                    Rellenados con tus nóminas y el asistente de la renta. Cambia cualquiera y verás el resultado arriba.
                  </p>
                </div>
                <UButton icon="i-lucide-rotate-ccw" label="Restablecer" color="neutral" variant="ghost" size="sm" :disabled="!Object.keys(edits).length" @click="reset" />
              </div>
            </template>
            <div class="space-y-5">
              <UFormField v-for="f in FIELDS" :key="f.key" :label="f.label" :description="f.help">
                <UInputNumber :model-value="form[f.key]" :min="f.key === 'savings' || f.key === 'general' ? undefined : 0" :step="100" :format-options="euro" locale="es-ES" class="private w-full" @update:model-value="v => edits[f.key] = v ?? 0" />
              </UFormField>
            </div>
          </UCard>

          <div class="space-y-5 sm:space-y-6 lg:col-span-3">
            <UCard :ui="{ body: 'p-0 sm:p-0' }">
              <template #header>
                <h2 class="card-title">
                  Tramos del IRPF {{ law.year }}
                </h2>
                <p class="card-hint">
                  Estado + Comunidad de Madrid, antes del mínimo personal ({{ eur(law.minimum.state) }} estatal, {{ eur(law.minimum.madrid) }} Madrid). Resaltado, el tramo de tu último euro.
                </p>
              </template>
              <!-- Phones: each bracket with its combined rate and what it costs you. -->
              <ul class="divide-y divide-default sm:hidden">
                <li v-for="b in brackets" :key="b.from" class="flex items-center justify-between gap-3 px-5 py-3 text-sm" :class="b.active ? 'bg-primary/8' : b.used ? '' : 'text-muted'">
                  <div class="min-w-0">
                    <p class="num" :class="b.active ? 'font-semibold text-highlighted' : 'text-default'">
                      {{ eur0(b.from) }} – {{ Number.isFinite(b.to) ? eur0(b.to) : 'más' }}
                    </p>
                    <p class="text-xs text-muted">
                      {{ rate(b.state + b.madrid) }} · {{ b.used ? `tu base: ${eur0(b.used)}` : 'no llegas' }}
                    </p>
                  </div>
                  <p class="num font-medium" :class="b.used ? 'text-highlighted' : 'text-dimmed'">
                    {{ eur(b.used * (b.state + b.madrid)) }}
                  </p>
                </li>
              </ul>
              <UTable :data="brackets" :columns="columns" :meta="{ class: { tr: rowClass } }" class="text-sm max-sm:hidden" />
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
