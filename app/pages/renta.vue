<script setup lang="ts">
import type { TableColumn } from '@nuxt/ui'

const { t } = useI18n()
useHead({ title: `${t('Renta')} · FinBites` })
const { data, current: a } = usePayslips()
const { lite } = useRuntimeConfig().public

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
  { key: 'income', label: t('Rendimiento del trabajo'), help: t('Base IRPF acumulada de diciembre + ingresos a cuenta no repercutidos') },
  { key: 'general', label: t('Otros ingresos de la base general'), help: t('Otro pagador, paro, alquileres, imputación de inmuebles') },
  { key: 'ss', label: t('Cotizaciones a la Seguridad Social'), help: t('Gasto deducible') },
  { key: 'contrib', label: t('Contribución de la empresa al plan'), help: t('Se imputa como rendimiento') },
  { key: 'reduction', label: t('Reducciones de la base'), help: t('Planes de pensiones (normalmente igual a la contribución), tributación conjunta') },
  { key: 'expenses', label: t('Otros gastos deducibles'), help: t('2.000 € generales (art. 19 LIRPF), cuotas sindicales, colegio profesional') },
  { key: 'family', label: t('Mínimo familiar y por discapacidad'), help: t('Hijos, ascendientes, edad, discapacidad; además del mínimo personal') },
  { key: 'savings', label: t('Base del ahorro'), help: t('Ganancias (o pérdidas) por ventas, dividendos, intereses. Tributa al 19–30 %') },
  { key: 'extraDed', label: t('Deducciones en la cuota'), help: t('Alquiler, donativos, autonómicas…') },
  { key: 'withheld', label: t('Retenciones e ingresos a cuenta'), help: t('Lo que ya te han retenido, y deducciones reembolsables (maternidad)') }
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
  { id: 'range', header: t('Base liquidable'), cell: ({ row: { original: b } }) => `${eur0(b.from)} – ${Number.isFinite(b.to) ? eur0(b.to) : t('en adelante')}` },
  { id: 'state', header: t('Estatal'), meta: right, cell: ({ row }) => rate(row.original.state) },
  { id: 'madrid', header: 'Madrid', meta: right, cell: ({ row }) => rate(row.original.madrid) },
  { id: 'total', header: t('Total'), meta: right, cell: ({ row }) => rate(row.original.state + row.original.madrid) },
  money<Bracket>('used', t('Tu base en el tramo')),
  money<Bracket>('quota', t('Cuota del tramo'), b => b.used * (b.state + b.madrid))
]
const rowClass = ({ original: b }: { original: Bracket }) => b.active ? 'bg-primary/10 font-semibold' : b.used ? '' : 'text-muted'
// The outcome reads as a sum: what was withheld, minus what is due, is what comes back (or is still owed).
const good = computed(() => r.value.refund >= 0)
</script>

<template>
  <UDashboardPanel id="tax">
    <template #header>
      <AppNavbar :title="t('Renta')" :description="a ? t('Tu declaración de {year} (campaña {campaign}), estimada con tus nóminas', { year: a.year, campaign: a.year + 1 }) : undefined" />
    </template>

    <template #body>
      <NoData v-if="!data.length" />
      <template v-else-if="a">
        <!-- The answer first, then the three lines it comes from. -->
        <section class="surface rise relative shrink-0 overflow-hidden p-5 sm:p-7" style="view-transition-name: card-renta; view-transition-class: card" aria-labelledby="renta-title">
          <div aria-hidden="true" class="pointer-events-none absolute -top-32 -left-20 size-80 rounded-full blur-3xl" :class="good ? 'bg-success/10' : 'bg-error/10'" />
          <div class="relative grid gap-7 lg:grid-cols-[minmax(0,1fr)_minmax(0,25rem)] lg:gap-12">
            <div class="min-w-0">
              <p class="eyebrow">
                {{ t('Renta {year} · campaña {campaign} · estimación', { year: a.year, campaign: a.year + 1 }) }}
              </p>
              <h2 id="renta-title" class="mt-3 text-sm font-medium text-muted">
                {{ good ? t('Hacienda te devolverá unos') : t('Te tocará pagar unos') }}
              </h2>
              <p class="num display mt-1 text-[2.6rem] leading-none sm:text-[3.5rem]" :class="good ? 'text-success' : 'text-error'">
                {{ eur(Math.abs(r.refund)) }}
              </p>
              <p class="mt-3 max-w-prose text-sm text-muted">
                {{ good ? t('En tus nóminas te retuvieron más IRPF del que te corresponde: la diferencia vuelve a ti.') : t('En tus nóminas te retuvieron menos IRPF del que te corresponde: te falta pagar la diferencia.') }}
                <I18nText k="Pagas un {effective} de media; tu último euro, un {marginal}.">
                  <template #effective><span class="num font-medium text-default">{{ pct(r.effective) }}</span></template>
                  <template #marginal><span class="num font-medium text-default">{{ pct(r.marginal) }}</span></template>
                </I18nText>
              </p>
            </div>

            <dl class="self-center rounded-xl bg-elevated/50 px-4 py-2 text-sm ring ring-default">
              <div class="flex items-start justify-between gap-3 py-2.5">
                <dt>
                  <span class="font-medium text-highlighted">{{ t('Ya te retuvieron') }}</span>
                  <span class="block text-xs text-muted">{{ t('IRPF de tus nóminas de {year}', { year: a.year }) }}</span>
                </dt>
                <dd class="num font-medium text-highlighted">
                  {{ eur(form.withheld) }}
                </dd>
              </div>
              <div class="flex items-start justify-between gap-3 py-2.5">
                <dt>
                  <span class="font-medium text-highlighted">{{ t('Te corresponde pagar') }}</span>
                  <span class="block text-xs text-muted"><I18nText k="Estatal {state} + Madrid {madrid}, sobre una base de {base}">
                    <template #state><span class="num">{{ eur0(r.state) }}</span></template>
                    <template #madrid><span class="num">{{ eur0(r.madrid) }}</span></template>
                    <template #base><span class="num">{{ eur0(r.base) }}</span></template>
                  </I18nText>{{ r.savings ? ` ${t('(ahorro {amount})', { amount: eur0(r.savings) })}` : '' }}</span>
                </dt>
                <dd class="num font-medium text-highlighted">
                  −{{ eur(r.tax) }}
                </dd>
              </div>
              <div class="flex items-center justify-between gap-3 border-t border-accented py-3">
                <dt class="font-semibold text-highlighted">
                  {{ good ? t('A devolver') : t('A pagar') }}
                </dt>
                <dd class="num font-semibold" :class="good ? 'text-success' : 'text-error'">
                  {{ eur(Math.abs(r.refund)) }}
                </dd>
              </div>
            </dl>
          </div>
        </section>

        <RentaWizard :year="a.year" />
        <RentaMoves v-if="!lite" :year="a.year" />

        <div class="grid gap-5 sm:gap-6 lg:grid-cols-5">
          <UCard class="lg:col-span-2">
            <template #header>
              <div class="flex items-start justify-between gap-2">
                <div>
                  <h2 class="card-title">
                    {{ t('Tus datos de {year}', { year: a.year }) }}
                  </h2>
                  <p class="card-hint">
                    {{ t('Rellenados con tus nóminas y el asistente de la renta. Cambia cualquiera y verás el resultado arriba.') }}
                  </p>
                </div>
                <UButton icon="i-lucide-rotate-ccw" :label="t('Restablecer')" color="neutral" variant="ghost" size="sm" :disabled="!Object.keys(edits).length" @click="reset" />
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
                  {{ t('Tramos del IRPF {year}', { year: law.year }) }}
                </h2>
                <p class="card-hint">
                  {{ t('Estado + Comunidad de Madrid, antes del mínimo personal ({state} estatal, {madrid} Madrid). Resaltado, el tramo de tu último euro.', { state: eur(law.minimum.state), madrid: eur(law.minimum.madrid) }) }}
                </p>
              </template>
              <!-- Phones: each bracket with its combined rate and what it costs you. -->
              <ul class="divide-y divide-default sm:hidden">
                <li v-for="b in brackets" :key="b.from" class="flex items-center justify-between gap-3 px-5 py-3 text-sm" :class="b.active ? 'bg-primary/8' : b.used ? '' : 'text-muted'">
                  <div class="min-w-0">
                    <p class="num" :class="b.active ? 'font-semibold text-highlighted' : 'text-default'">
                      {{ eur0(b.from) }} – {{ Number.isFinite(b.to) ? eur0(b.to) : t('más') }}
                    </p>
                    <p class="text-xs text-muted">
                      {{ rate(b.state + b.madrid) }} · {{ b.used ? t('tu base: {amount}', { amount: eur0(b.used) }) : t('no llegas') }}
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
              :title="t('Estimación orientativa')"
              :description="t('Tus nóminas más lo que le cuentes al asistente de la renta, con la escala estatal, la de la Comunidad de Madrid y la del ahorro. Si vives en otra comunidad, la cuota autonómica cambia. No sustituye al borrador de la Agencia Tributaria.')"
            />
            <RentaSources :year="a.year" />
          </div>
        </div>
      </template>
    </template>
  </UDashboardPanel>
</template>
