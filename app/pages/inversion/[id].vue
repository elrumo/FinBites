<script setup lang="ts">
import { fmtMoney, fromMinor, KIND_LABELS, type Txn } from '../../../shared/utils/money'
import { worth, type PortfolioHolding, type PositionStats } from '../../../shared/utils/investments'
import type { Quote } from '../../../shared/utils/shares'

// A security in a portfolio (Inversiones › a row): what it's worth and has made, its price over time (Yahoo Finance,
// with the average price paid) and every movement of it there. GET /api/investments/holdings/:id.
type Page = {
  holding: PortfolioHolding & { unvested: boolean, eur: number | null }
  portfolio: { id: string, name: string, provider?: string }
  txns: Txn[]
  stats: PositionStats
}
const { t, shortDate } = useI18n()
const route = useRoute()
const router = useRouter()
const { data, status, error } = await useFetch<Page>(() => `/api/investments/holdings/${route.params.id}`)
const h = computed(() => data.value?.holding)
const s = computed(() => data.value?.stats)
useHead({ title: () => `${h.value?.name || t('Inversiones')} · FinBites` })
const back = () => import.meta.client && window.history.state?.back ? router.back() : navigateTo('/inversiones')

const money = (minor: number) => fmtMoney(minor, h.value!.currency)
const signedPct = (v: number) => `${v >= 0 ? '+' : '−'}${pct(Math.abs(v) * 100)}`
const units = (q: number) => q.toLocaleString('es-ES', { maximumFractionDigits: 6 })
const unitPrice = (p: number, currency: string) => (p / 100).toLocaleString('es-ES', { style: 'currency', currency, minimumFractionDigits: 2, maximumFractionDigits: 4 })
const day = (d: string) => shortDate(`${d.slice(0, 10)}T12:00:00`)

const cost = computed(() => h.value?.avgCost == null ? null : worth(h.value.quantity, h.value.avgCost))
const gain = computed(() => cost.value == null ? null : h.value!.value - cost.value)
const mwr = computed(() => {
  const m = s.value?.mwr
  if (!m) return undefined
  return m.days >= 365
    ? { value: `${signedPct(m.annual)} ${t('al año')}`, hint: t('Ponderada por el dinero, desde el {date}. Solo con todos tus movimientos.', { date: day(m.since) }), up: m.annual >= 0 }
    : { value: signedPct(m.period), hint: t('Desde el {date}, ponderada por el dinero. Solo con todos tus movimientos.', { date: day(m.since) }), up: m.period >= 0 }
})

// The price over the range picked, from Yahoo; with the average price paid as a flat line.
const RANGES = [
  { value: '1m', label: t('1 mes'), interval: '1d', months: 1 },
  { value: '6m', label: t('6 meses'), interval: '1d', months: 6 },
  { value: '1y', label: t('1 año'), interval: '1d', months: 12 },
  { value: '5y', label: t('5 años'), interval: '1wk', months: 60 },
  { value: 'max', label: t('Todo'), interval: '1mo', months: 0 }
]
const range = ref('1y')
const span = computed(() => RANGES.find(r => r.value === range.value)!)
const since = (months: number) => {
  const d = new Date()
  d.setMonth(d.getMonth() - months)
  return d.toISOString().slice(0, 10)
}
const { data: q, status: qStatus } = useFetch<Quote | null>('/api/market/quote', {
  query: computed(() => ({ symbol: h.value?.symbol, interval: span.value.interval, from: span.value.months ? since(span.value.months) : undefined })),
  server: false, lazy: true, immediate: !!h.value?.symbol
})
// In the holding's currency when Yahoo quotes it in it, else in euros.
const own = computed(() => q.value?.currency === h.value?.currency)
const chartCurrency = computed(() => own.value ? h.value!.currency : 'EUR')
const avg = computed(() => own.value && h.value?.avgCost != null ? fromMinor(h.value.avgCost, h.value.currency) : undefined)
const points = computed(() => (q.value?.points ?? []).map(p => ({ x: day(p.date), price: own.value ? p.close : p.eur, ...(avg.value !== undefined && { avg: avg.value }) })))
const series = computed(() => [
  { key: 'price', label: t('Precio'), color: 'var(--chart-1)' },
  ...(avg.value !== undefined ? [{ key: 'avg', label: t('Precio medio'), color: 'var(--ui-text-dimmed)' }] : [])
])
const fmtPrice = (v: number) => v.toLocaleString('es-ES', { style: 'currency', currency: chartCurrency.value, maximumFractionDigits: 2 })
const change = computed(() => points.value.length > 1 ? points.value.at(-1)!.price / points.value[0]!.price - 1 : undefined)
</script>

<template>
  <UDashboardPanel id="holding">
    <template #header>
      <AppNavbar :title="h?.name || t('Inversiones')" :description="h ? `${h.isin} · ${data!.portfolio.name}` : undefined" :years="false">
        <template #leading>
          <UTooltip :text="t('Volver')">
            <UButton icon="i-lucide-arrow-left" :aria-label="t('Volver')" color="neutral" variant="ghost" class="hit" @click="back" />
          </UTooltip>
        </template>
      </AppNavbar>
    </template>

    <template #body>
      <div v-if="status === 'pending' && !data" class="grid place-items-center py-20">
        <UIcon name="i-lucide-loader-circle" class="size-6 animate-spin text-muted" />
      </div>
      <section v-else-if="error || !data || !h || !s" class="surface mx-auto max-w-xl px-6 py-10 text-center">
        <UIcon name="i-lucide-search-x" class="size-8 text-muted" />
        <p class="mt-3 text-sm text-muted">
          {{ errorText(error, t('Posición no encontrada')) }}
        </p>
        <UButton :label="t('Inversiones')" to="/inversiones" icon="i-lucide-chart-candlestick" class="mt-5" />
      </section>

      <template v-else>
        <UAlert v-if="h.unvested" color="neutral" variant="subtle" icon="i-lucide-lock" :title="t('Consolidan el {date}', { date: day(h.vests!) })" class="shrink-0" />

        <div class="grid-stats shrink-0">
          <StatCard
            :label="t('Valor')"
            icon="i-lucide-briefcase"
            :value="money(h.value)"
            :hint="`${units(h.quantity)} × ${unitPrice(h.price, h.currency)}${h.currency !== 'EUR' && h.eur != null ? ` · ≈ ${fmtMoney(h.eur)}` : ''}`"
            class="rise"
          />
          <StatCard
            :label="t('Ganancia')"
            icon="i-lucide-trending-up"
            :value="gain == null ? '—' : fmtMoney(gain, h.currency, true)"
            :tone="gain == null ? undefined : gain >= 0 ? 'success' : 'error'"
            :hint="gain == null ? t('Sin el precio medio de compra') : cost ? `${signedPct(gain / cost)} ${t('sobre lo invertido')}` : undefined"
            class="rise"
            style="--i: 1"
          />
          <StatCard
            :label="t('Rentabilidad')"
            icon="i-lucide-percent"
            :value="mwr?.value || '—'"
            :tone="mwr ? (mwr.up ? 'success' : 'error') : undefined"
            :hint="mwr?.hint || t('Falta alguna compra, venta o traspaso: sin todos los movimientos no se calcula.')"
            class="rise"
            style="--i: 2"
          />
          <StatCard :label="t('Dividendos e intereses')" icon="i-lucide-hand-coins" :value="money(s.income)" class="rise" style="--i: 3" />
        </div>

        <div class="grid gap-5 sm:gap-6 lg:grid-cols-3">
          <UCard class="lg:col-span-2">
            <template #header>
              <div class="flex flex-wrap items-start justify-between gap-3">
                <div>
                  <h2 class="card-title flex items-center gap-2">
                    {{ t('Precio') }}
                    <span v-if="change !== undefined" class="num text-sm font-medium" :class="change >= 0 ? 'text-success' : 'text-error'">{{ signedPct(change) }}</span>
                  </h2>
                  <p class="card-hint">
                    Yahoo Finance<template v-if="q">
                      · {{ q.symbol }}<template v-if="q.exchange">
                        · {{ q.exchange }}
                      </template>
                    </template>
                  </p>
                </div>
                <UTabs v-if="h.symbol" v-model="range" :items="RANGES" :content="false" size="xs" :aria-label="t('Periodo')" />
              </div>
            </template>
            <div v-if="h.symbol && qStatus === 'pending' && !points.length" class="grid h-60 place-items-center">
              <UIcon name="i-lucide-loader-circle" class="size-6 animate-spin text-muted" />
            </div>
            <p v-else-if="points.length < 2" class="py-10 text-center text-sm text-muted">
              {{ t('Yahoo Finance no tiene su histórico.') }}
            </p>
            <UChart v-else :key="range" type="line" :data="points" index="x" :categories="series" :legend="series.length > 1" :format="fmtPrice" :height="240" :aria-label="`${h.name}: ${t('Precio')}`" />
          </UCard>

          <UCard>
            <dl class="text-sm">
              <div class="row-line">
                <dt class="text-muted">
                  {{ t('Títulos') }}
                </dt>
                <dd class="num">
                  {{ units(h.quantity) }}
                </dd>
              </div>
              <div class="row-line">
                <dt class="text-muted">
                  {{ t('Precio') }}
                </dt>
                <dd class="num" :title="h.priceSource === 'yahoo' ? t('Precio de Yahoo Finance, {date}', { date: day(h.pricedAt) }) : h.priceSource === 'statement' ? t('Precio del extracto, {date}', { date: day(h.pricedAt) }) : undefined">
                  {{ unitPrice(h.price, h.currency) }}
                </dd>
              </div>
              <div v-if="h.avgCost != null" class="row-line">
                <dt class="text-muted">
                  {{ t('Precio medio') }}
                </dt>
                <dd class="num">
                  {{ unitPrice(h.avgCost, h.currency) }}
                </dd>
              </div>
              <div v-if="s.bought" class="row-line">
                <dt class="text-muted">
                  {{ t('Comprado') }}
                </dt>
                <dd class="num">
                  {{ money(s.bought) }}
                </dd>
              </div>
              <div v-if="s.sold" class="row-line">
                <dt class="text-muted">
                  {{ t('Vendido') }}
                </dt>
                <dd class="num">
                  {{ money(s.sold) }}
                </dd>
              </div>
              <div v-if="s.fees" class="row-line">
                <dt class="text-muted">
                  {{ t('Comisiones') }}
                </dt>
                <dd class="num">
                  {{ money(s.fees) }}
                </dd>
              </div>
              <div v-if="s.taxes" class="row-line">
                <dt class="text-muted">
                  {{ t('Impuestos') }}
                </dt>
                <dd class="num">
                  {{ money(s.taxes) }}
                </dd>
              </div>
              <div v-if="s.first" class="row-line">
                <dt class="text-muted">
                  {{ t('Desde') }}
                </dt>
                <dd>{{ day(s.first) }}</dd>
              </div>
            </dl>
          </UCard>
        </div>

        <UCard>
          <template #header>
            <h2 class="card-title">
              {{ t('Movimientos') }}
            </h2>
          </template>
          <p v-if="!data.txns.length" class="py-6 text-center text-sm text-muted">
            {{ t('Sin movimientos de este valor.') }}
          </p>
          <ul v-else class="divide-y divide-default">
            <li v-for="m in data.txns" :key="m.id">
              <NuxtLink :to="`/movimiento/${m.id}`" class="pressable -mx-2 flex items-center gap-3 rounded-lg px-2 py-2.5 text-sm hover:bg-elevated/50">
                <span class="w-24 shrink-0 whitespace-nowrap text-muted">{{ day(m.bookingDate) }}</span>
                <span class="min-w-0 flex-1">
                  <span class="block truncate text-toned">{{ t(KIND_LABELS[m.kind]) }}</span>
                  <span v-if="m.quantity" class="num block truncate text-xs text-muted">{{ units(m.quantity) }}<template v-if="m.price != null"> × {{ unitPrice(m.price, m.currency) }}</template></span>
                </span>
                <span class="num shrink-0 font-medium" :class="m.amount > 0 ? 'text-success' : 'text-highlighted'">{{ fmtMoney(m.amount, m.currency, true) }}</span>
              </NuxtLink>
            </li>
          </ul>
        </UCard>
      </template>
    </template>
  </UDashboardPanel>
</template>
