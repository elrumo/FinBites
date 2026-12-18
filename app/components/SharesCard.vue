<script setup lang="ts">
// Resumen › Tus acciones: the total up top (what's in shares, or what it's worth at today's price and exchange rate),
// ESPP and RSU apart in their chart colours, one bar a year, and the ticker at the foot.
const { ticker, quote: q, error, status, discount, lots } = useShares()
const { t, dateLocale } = useI18n()
const draft = ref(ticker.value)
const save = () => { draft.value = ticker.value = draft.value.trim().toUpperCase() }

const all = computed(() => holding(lots.value))
const years = computed(() => holdingsByYear(lots.value))
// A year's bar is as long as the amount beside it: what went in, or what it's worth today.
const size = (h: Holding) => q.value ? h.value : h.espp + h.rsu
const top = computed(() => Math.max(0, ...years.value.map(size)))
const money2 = (v: number, currency: string) => v.toLocaleString('es-ES', { style: 'currency', currency })
const signedPct = (v: number) => `${v >= 0 ? '+' : ''}${pct(v)}`
const tone = (v: number) => v >= 0 ? 'text-success' : 'text-error'
/** A bar's ESPP and RSU in their parts, in % of the track: as long as `length` is of `of`. */
function parts(h: { espp: number, rsu: number }, length: number, of: number) {
  const total = Math.max(0, h.espp) + Math.max(0, h.rsu), w = of > 0 && total > 0 && Number.isFinite(length) ? Math.min(1, Math.max(0, length) / of) * 100 : 0
  return [w * Math.max(0, h.espp) / (total || 1), w * Math.max(0, h.rsu) / (total || 1)]
}
</script>

<template>
  <UCard v-if="lots.length">
    <div class="space-y-5">
      <div>
        <h2 class="card-title">
          {{ t('Tus acciones') }}
        </h2>
        <p class="mt-3 text-sm text-muted">
          {{ q ? t('Valen hoy') : t('Invertido en acciones') }}
        </p>
        <p class="stat-value text-3xl sm:text-4xl">
          {{ eur0(q ? all.value : all.espp + all.rsu) }}
        </p>
        <div v-if="q" class="mt-2 flex flex-wrap items-center gap-2 text-sm">
          <span class="num rounded-full px-2 py-0.5 font-semibold" :class="all.gain >= 0 ? 'bg-success/10 text-success' : 'bg-error/10 text-error'">
            {{ all.gain >= 0 ? '+' : '' }}{{ eur0(all.gain) }} · {{ signedPct(all.pct) }}
          </span>
          <span class="private text-muted">{{ t('{count} acciones', { count: all.shares.toLocaleString('es-ES', { maximumFractionDigits: 2 }) }) }}</span>
        </div>
      </div>

      <div class="space-y-2.5">
        <div class="flex h-2.5 overflow-hidden rounded-full bg-elevated" aria-hidden="true">
          <div :style="{ width: `${parts(all, 1, 1)[0]}%`, background: 'var(--chart-4)' }" />
          <div :style="{ width: `${parts(all, 1, 1)[1]}%`, background: 'var(--chart-8)' }" />
        </div>
        <div class="flex flex-wrap justify-between gap-x-6 gap-y-1 text-xs">
          <span v-if="all.espp" class="flex items-center gap-1.5">
            <span class="size-2 rounded-full" style="background: var(--chart-4)" />
            <span class="text-muted">{{ t('ESPP aportado') }}</span>
            <span class="num font-semibold">{{ eur0(all.espp) }}</span>
          </span>
          <span v-if="all.rsu" class="flex items-center gap-1.5">
            <span class="size-2 rounded-full" style="background: var(--chart-8)" />
            <span class="text-muted">{{ t('RSU recibidas') }}</span>
            <span class="num font-semibold">{{ eur0(all.rsu) }}</span>
          </span>
        </div>
      </div>

      <USeparator />

      <ul class="space-y-3.5">
        <li v-for="y in years" :key="y.year">
          <div class="flex items-baseline justify-between gap-3 text-sm">
            <span class="font-semibold">{{ y.year }}</span>
            <span class="flex items-baseline gap-2">
              <span v-if="q" class="num text-xs font-semibold" :class="tone(y.gain)">{{ signedPct(y.pct) }}</span>
              <span class="num font-medium" :title="`ESPP ${eur(y.espp)} · RSU ${eur(y.rsu)}`">{{ eur0(q ? y.value : y.espp + y.rsu) }}</span>
            </span>
          </div>
          <div class="mt-1.5 flex h-1.5 overflow-hidden rounded-full bg-elevated" aria-hidden="true">
            <div :style="{ width: `${parts(y, size(y), top)[0]}%`, background: 'var(--chart-4)' }" />
            <div :style="{ width: `${parts(y, size(y), top)[1]}%`, background: 'var(--chart-8)' }" />
          </div>
          <span class="sr-only">ESPP {{ eur(y.espp) }}, RSU {{ eur(y.rsu) }}</span>
        </li>
      </ul>

      <USeparator />

      <div class="flex flex-wrap items-center justify-between gap-3">
        <p v-if="q" class="flex min-w-0 items-center gap-1.5 text-xs text-muted">
          <UIcon name="i-lucide-chart-line" class="size-3.5 shrink-0" />
          <span>
            {{ q.name }} · <span class="num">{{ money2(q.price, q.currency) }}</span>
            <template v-if="q.currency !== 'EUR'"> = <span class="num">{{ eur(q.eur) }}</span> · 1 {{ q.currency }} = <span class="num">{{ q.rate.toLocaleString('es-ES', { maximumFractionDigits: 4 }) }} €</span></template>
            · {{ new Date(q.time).toLocaleString(dateLocale, { dateStyle: 'short', timeStyle: 'short' }) }}
          </span>
        </p>
        <p v-else-if="error" class="text-xs text-error">
          {{ error.statusMessage ? serverText(error.statusMessage, t) : t('No se pudo consultar la cotización') }}
        </p>
        <p v-else class="flex items-center gap-1.5 text-xs text-muted">
          <UIcon name="i-lucide-chart-line" class="size-3.5 shrink-0" />
          {{ t('Escribe el ticker de tu empresa para ver cuánto valen hoy.') }}
        </p>
        <form class="flex gap-2 max-sm:w-full" @submit.prevent="save">
          <UInput v-model="draft" size="sm" :placeholder="t('Ticker, p. ej. IBM')" :aria-label="t('Ticker de tu empresa')" class="flex-1 sm:w-32" :loading="status === 'pending'" />
          <UButton type="submit" size="sm" :label="t('Ver')" color="neutral" variant="outline" />
        </form>
      </div>

      <p class="card-hint text-xs">
        {{ t('ESPP comprado con la nómina y RSU recibidas (en bruto), al cierre del mes de cada nómina y en euros al cambio de ese día.') }}
        <template v-if="discount">
          <I18nText k="ESPP con tu descuento del {pct} ({memory}).">
            <template #pct>
              <span class="num">{{ pct(discount) }}</span>
            </template>
            <template #memory>
              <ULink to="/#memoria" class="underline">{{ t('Memoria') }}</ULink>
            </template>
          </I18nText>
        </template>
        <template v-else>
          <I18nText k="¿Tu plan ESPP tiene descuento? Díselo al Asistente o añádelo en {memory}.">
            <template #memory>
              <ULink to="/#memoria" class="underline">{{ t('Memoria') }}</ULink>
            </template>
          </I18nText>
        </template>
      </p>
    </div>
  </UCard>
</template>
