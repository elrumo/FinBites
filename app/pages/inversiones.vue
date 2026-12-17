<script setup lang="ts">
import type { TableColumn } from '@nuxt/ui'
import { fmtMoney } from '../../shared/utils/money'
import type { InvestmentSummary } from '../../shared/utils/investments'

// Inversiones: what the portfolios are worth, what they cost and have paid, what's held across them, their value over
// time (a snapshot a day) and, where every buy and sell is known, the money-weighted return. Trade Republic through its
// (unofficial) login, N26 and stock plans (EquatePlus, Morgan Stanley) through their PDFs, any broker typed by hand
// (HoldingForm: a stock plan's RSUs, vested or not). The server works it out (server/utils/investments.ts).
const { t, shortDate } = useI18n()
useHead({ title: `${t('Inversiones')} · FinBites` })
const route = useRoute()
const router = useRouter()
const toast = useToast()
const UButton = resolveComponent('UButton')

type Connection = { id: string, status: 'active' | 'error' | 'expired', lastSyncAt?: string, lastError?: string }
type Data = InvestmentSummary & {
  connections: Connection[]
  cashAccounts: { id: string, name: string, institution?: string }[]
  can: { traderepublic: boolean, pdf: boolean }
}
const { data: inv, status, refresh } = useFetch<Data>('/api/investments')
type Portfolio = Data['portfolios'][number]
type Row = Portfolio['holdings'][number]

// Whole euros, but cents for small amounts (a first dividend of 0,42 € isn't 0 €).
const whole = (c: number) => c && Math.abs(c) < 10_000 ? fmtMoney(c) : eur0(c / 100)
const signedPct = (v: number) => `${v >= 0 ? '+' : '−'}${pct(Math.abs(v) * 100)}`
const units = (q: number) => q.toLocaleString('es-ES', { maximumFractionDigits: 6 })
const unitPrice = (p: number, currency: string) => (p / 100).toLocaleString('es-ES', { style: 'currency', currency, minimumFractionDigits: 2, maximumFractionDigits: 4 })
const day = (d: string) => shortDate(`${d.slice(0, 10)}T12:00:00`)

const totals = computed(() => inv.value?.totals)
const tr = computed(() => inv.value?.connections[0])
const trSheet = ref(false)
// The broker's PDFs: the sheet lives in the layout, so files dropped anywhere can open it too.
const { add } = useAdd()
const holdingSheet = ref(false)
const editing = ref<Row | null>(null)
const handHolding = (r: Row | null = null) => {
  editing.value = r
  holdingSheet.value = true
}
// From Cuentas › Renovar on a Trade Republic login: its sheet, straight away.
watch(() => route.query.login, (l) => {
  if (l !== 'traderepublic') return
  trSheet.value = true
  router.replace({ query: { ...route.query, login: undefined } })
}, { immediate: true })

// The return: a year or more, as a yearly rate; less, what it has made so far.
const mwr = computed(() => {
  const m = totals.value?.mwr
  if (!m) return undefined
  return m.days >= 365
    ? { value: `${signedPct(m.annual)} ${t('al año')}`, hint: t('Ponderada por el dinero, desde el {date}. Solo con todos tus movimientos.', { date: day(m.since) }) }
    : { value: signedPct(m.period), hint: t('Desde el {date}, ponderada por el dinero. Solo con todos tus movimientos.', { date: day(m.since) }) }
})

const history = computed(() => (inv.value?.history ?? []).map(h => ({ x: day(h.date), value: h.value / 100 })))
const HISTORY = [{ key: 'value', label: t('Valor'), color: 'var(--chart-1)' }]
const COLORS = ['var(--chart-1)', 'var(--chart-2)', 'var(--chart-3)', 'var(--chart-4)', 'var(--chart-6)', 'var(--chart-7)', 'var(--chart-8)']
const slices = computed(() => {
  const all = inv.value?.allocation ?? []
  const top = all.slice(0, 7)
  const rest = all.slice(7).reduce((n, s) => n + s.eur, 0)
  return [...top.map((s, i) => ({ name: s.name, eur: s.eur, weight: s.weight, color: COLORS[i]! })), ...(rest > 0 ? [{ name: t('El resto'), eur: rest, weight: rest / (totals.value?.value || 1), color: 'var(--ui-text-dimmed)' }] : [])]
})

const right = { class: { th: 'text-right', td: 'text-right num' } }
const columns: TableColumn<Row>[] = [
  {
    id: 'name', header: t('Nombre'),
    cell: ({ row: { original: r } }) => h('span', { class: 'block min-w-40' }, [
      h('span', { class: 'block truncate font-medium text-highlighted' }, r.name),
      h('span', { class: 'block text-xs text-muted' }, r.unvested ? `${r.isin} · ${t('Consolidan el {date}', { date: day(r.vests!) })}` : r.isin)
    ])
  },
  { id: 'quantity', header: t('Títulos'), meta: right, cell: ({ row }) => units(row.original.quantity) },
  {
    id: 'price', header: t('Precio'), meta: right,
    cell: ({ row }) => h('span', { title: row.original.priceSource === 'yahoo' ? t('Precio de Yahoo Finance, {date}', { date: day(row.original.pricedAt) }) : row.original.priceSource === 'statement' ? t('Precio del extracto, {date}', { date: day(row.original.pricedAt) }) : undefined }, [
      unitPrice(row.original.price, row.original.currency),
      row.original.priceSource !== 'provider' ? h('span', { class: 'ms-1 text-xs text-muted' }, '*') : null
    ])
  },
  { id: 'eur', header: t('Valor en euros'), meta: right, cell: ({ row }) => h('span', { class: row.original.unvested ? 'text-muted' : undefined }, fmtMoney(row.original.eur)) },
  {
    id: 'gain', header: t('Ganancia'), meta: right,
    cell: ({ row }) => {
      const r = row.original
      if (r.costEur == null) return h('span', { class: 'text-muted' }, '—')
      const g = r.eur - r.costEur
      return h('span', { class: g >= 0 ? 'text-success' : 'text-error' }, `${fmtMoney(g, 'EUR', true)}${r.costEur ? ` · ${signedPct(g / r.costEur)}` : ''}`)
    }
  },
  {
    id: 'edit', meta: { class: { td: 'w-10' } },
    cell: ({ row }) => row.original.source === 'manual'
      ? h(UButton, { 'icon': 'i-lucide-pencil', 'color': 'neutral', 'variant': 'ghost', 'size': 'xs', 'aria-label': t('Editar'), 'onClick': () => handHolding(row.original) })
      : null
  }
]

// Reka's select takes no empty value: 'none' is no cash account.
const cashItems = computed(() => [{ value: 'none', label: t('Sin enlazar') }, ...(inv.value?.cashAccounts ?? []).map(a => ({ value: a.id, label: a.institution && !a.name.includes(a.institution) ? `${a.name} · ${a.institution}` : a.name }))])
async function link(p: Portfolio, picked: string) {
  const cashAccount = picked === 'none' ? null : picked
  try {
    await $fetch(`/api/accounts/${p.id}`, { method: 'PUT', body: { cashAccount } })
    await refresh()
    toast.add({ title: cashAccount ? t('Cuenta de efectivo enlazada') : t('Cuenta de efectivo desenlazada'), color: 'success', icon: 'i-lucide-check' })
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  }
}

const busy = ref('')
async function prices() {
  busy.value = 'prices'
  try {
    const fresh = await $fetch<InvestmentSummary>('/api/investments/prices', { method: 'POST' })
    inv.value = { ...inv.value!, ...fresh }
    toast.add({ title: t('Precios al día'), color: 'success', icon: 'i-lucide-check' })
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  }
  busy.value = ''
}
async function syncTr() {
  busy.value = 'tr'
  try {
    const run = await $fetch<{ ok: boolean, inserted: number, error?: string }>(`/api/banking/connections/${tr.value!.id}/refresh`, { method: 'POST', timeout: 600_000 })
    await refresh()
    toast.add(run.ok
      ? { title: run.inserted ? t('{n} operaciones nuevas', { n: run.inserted }) : t('Al día'), color: 'success', icon: 'i-lucide-check' }
      : { title: t('No se pudo leer todo'), description: run.error, color: 'warning', icon: 'i-lucide-triangle-alert' })
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  }
  busy.value = ''
}
const actions = computed(() => [
  ...(inv.value?.can.traderepublic ? [tr.value?.status === 'expired' || !tr.value
    ? { label: tr.value ? t('Volver a entrar en Trade Republic') : t('Conectar Trade Republic'), icon: 'i-lucide-plug', onSelect: () => { trSheet.value = true } }
    : { label: t('Leer Trade Republic ahora'), icon: 'i-lucide-refresh-cw', onSelect: syncTr }] : []),
  ...(inv.value?.can.pdf ? [{ label: t('Importar PDF del bróker'), icon: 'i-lucide-file-text', onSelect: () => { add.value = 'broker' } }] : []),
  { label: t('Añadir una posición a mano'), icon: 'i-lucide-pencil-line', onSelect: () => handHolding() }
])
const empty = computed(() => inv.value && !inv.value.portfolios.length)
</script>

<template>
  <UDashboardPanel id="investments">
    <template #header>
      <AppNavbar :title="t('Inversiones')" :description="t('Tus carteras, lo que valen y lo que han dado')" :years="false">
        <UButton v-if="inv?.portfolios.length" icon="i-lucide-refresh-cw" :label="t('Actualizar precios')" color="neutral" variant="ghost" size="sm" class="max-sm:hidden" :loading="busy === 'prices'" @click="prices" />
        <UDropdownMenu :items="actions" :content="{ align: 'end' }">
          <UButton icon="i-lucide-plus" :label="t('Añadir')" size="sm" :loading="busy === 'tr'" />
        </UDropdownMenu>
      </AppNavbar>
    </template>

    <template #body>
      <div v-if="status === 'pending' && !inv" class="grid place-items-center py-20">
        <UIcon name="i-lucide-loader-circle" class="size-6 animate-spin text-muted" />
      </div>

      <section v-else-if="empty" class="surface mx-auto max-w-xl px-6 py-10 text-center">
        <UIcon name="i-lucide-chart-candlestick" class="size-8 text-primary" />
        <h2 class="mt-3 text-lg font-semibold text-highlighted">
          {{ t('Añade tus inversiones') }}
        </h2>
        <p class="mt-1 text-sm text-muted">
          {{ t('Lo que tienes en Trade Republic, N26, EquatePlus o un plan de acciones, con lo que vale hoy, lo que te ha costado y lo que te ha pagado.') }}
        </p>
        <div class="mt-5 flex flex-wrap justify-center gap-2">
          <UButton v-if="inv!.can.traderepublic" :label="t('Conectar Trade Republic')" icon="i-lucide-plug" @click="trSheet = true" />
          <UButton v-if="inv!.can.pdf" :label="t('Importar PDF del bróker')" icon="i-lucide-file-text" color="neutral" variant="soft" @click="add = 'broker'" />
          <UButton :label="t('Añadir a mano')" icon="i-lucide-pencil-line" color="neutral" variant="soft" @click="handHolding()" />
        </div>
      </section>

      <template v-else-if="inv && totals">
        <UAlert
          v-if="tr && tr.status !== 'active'"
          :color="tr.status === 'expired' ? 'warning' : 'error'"
          variant="subtle"
          icon="i-lucide-triangle-alert"
          :title="tr.status === 'expired' ? t('La sesión de Trade Republic ha caducado') : t('No se pudo leer Trade Republic')"
          :description="tr.status === 'expired' ? t('Dura un día: vuelve a entrar para actualizar tu cartera.') : tr.lastError"
          :actions="tr.status === 'expired' ? [{ label: t('Volver a entrar'), onClick: () => { trSheet = true } }] : []"
          class="shrink-0"
        />

        <div class="grid-stats shrink-0">
          <StatCard :label="t('Valor')" icon="i-lucide-briefcase" :value="whole(totals.value)" :hint="`${t('{n} carteras', { n: inv.portfolios.length })}${totals.unvested ? ` · ${t('{amount} sin consolidar', { amount: whole(totals.unvested) })}` : ''}`" class="rise" />
          <StatCard
            :label="t('Ganancia')"
            icon="i-lucide-trending-up"
            :value="totals.cost ? `${whole(totals.gain)}` : '—'"
            :tone="totals.cost ? (totals.gain >= 0 ? 'success' : 'error') : undefined"
            :hint="!totals.cost ? t('Sin el precio medio de compra') : `${signedPct(totals.gain / totals.cost)} ${t('sobre lo invertido')}${totals.costKnown ? '' : ` · ${t('no en todas')}`}`"
            class="rise"
            style="--i: 1"
          />
          <StatCard :label="t('Efectivo')" icon="i-lucide-wallet" :value="whole(totals.cash)" :hint="t('En las cuentas enlazadas a tus carteras')" class="rise" style="--i: 2" />
          <StatCard :label="t('Dividendos e intereses')" icon="i-lucide-hand-coins" :value="whole(totals.income12m)" :hint="t('Últimos 12 meses · {amount} en total', { amount: whole(totals.dividends + totals.interest) })" class="rise" style="--i: 3" />
        </div>

        <div class="grid gap-5 sm:gap-6 lg:grid-cols-3">
          <UCard class="lg:col-span-2">
            <template #header>
              <div class="flex flex-wrap items-start justify-between gap-3">
                <div>
                  <h2 class="card-title">
                    {{ t('Valor de tus carteras') }}
                  </h2>
                  <p class="card-hint">
                    {{ t('Una foto al día, desde que las añadiste.') }}
                  </p>
                </div>
                <div class="text-end">
                  <p class="eyebrow">
                    {{ t('Rentabilidad') }}
                  </p>
                  <p v-if="mwr" class="num text-lg font-semibold" :class="totals.mwr!.annual >= 0 ? 'text-success' : 'text-error'">
                    {{ mwr.value }}
                  </p>
                  <p class="max-w-64 text-xs text-muted">
                    {{ mwr ? mwr.hint : t('Falta alguna compra, venta o traspaso: sin todos los movimientos no se calcula.') }}
                  </p>
                </div>
              </div>
            </template>
            <p v-if="history.length < 2" class="py-10 text-center text-sm text-muted">
              {{ t('Mañana empezará a verse cómo cambia.') }}
            </p>
            <UChart v-else type="line" :data="history" index="x" :categories="HISTORY" :legend="false" :format="eur0" :height="240" :aria-label="t('Valor de tus carteras')" />
          </UCard>

          <UCard>
            <template #header>
              <h2 class="card-title">
                {{ t('En qué está') }}
              </h2>
              <p class="card-hint">
                {{ t('Lo que pesa cada valor en el total.') }}
              </p>
            </template>
            <p v-if="!slices.length" class="py-10 text-center text-sm text-muted">
              {{ t('Sin posiciones.') }}
            </p>
            <template v-else>
              <UChart type="donut" :data="slices.map(s => ({ name: s.name, value: s.eur / 100 }))" index="name" :categories="['value']" :legend="false" :thickness="26" :colors="slices.map(s => s.color)" :format="eur0" :height="200" :aria-label="t('En qué está')" />
              <ul class="mt-4">
                <li v-for="s in slices" :key="s.name" class="row-line">
                  <span class="flex min-w-0 items-center gap-2.5"><i class="dot" :style="{ background: s.color }" /><span class="truncate">{{ s.name }}</span></span>
                  <span class="num shrink-0 text-muted">{{ pct(s.weight * 100) }}</span>
                </li>
              </ul>
            </template>
          </UCard>
        </div>

        <p v-if="inv.missing.length" class="-mt-2 shrink-0 text-xs text-muted">
          {{ t('En euros. Lo que está en {list} no cuenta: no hay cambio para ello.', { list: inv.missing.join(', ') }) }}
        </p>

        <UCard v-for="p in inv.portfolios" :key="p.id" :ui="{ body: 'p-0 sm:p-0' }">
          <template #header>
            <div class="flex flex-wrap items-start justify-between gap-3">
              <div class="min-w-0">
                <h2 class="card-title flex items-center gap-2">
                  <span class="truncate">{{ p.name }}</span>
                  <UBadge v-if="p.provider === 'traderepublic'" :label="t('No oficial')" color="warning" variant="subtle" size="sm" />
                </h2>
                <p class="card-hint">
                  <span class="num">{{ fmtMoney(p.value) }}</span>
                  <template v-if="p.costKnown && p.cost">
                    · <span class="num" :class="p.gain >= 0 ? 'text-success' : 'text-error'">{{ fmtMoney(p.gain, 'EUR', true) }}</span>
                  </template>
                  <template v-if="p.unvested">
                    · {{ t('{amount} sin consolidar', { amount: whole(p.unvested) }) }}
                  </template>
                  <template v-if="p.dividends">
                    · {{ t('{amount} en dividendos', { amount: whole(p.dividends) }) }}
                  </template>
                  <template v-if="p.fees">
                    · {{ t('{amount} en comisiones', { amount: whole(p.fees) }) }}
                  </template>
                  <template v-if="p.mwr && p.mwr.days >= 365">
                    · {{ signedPct(p.mwr.annual) }} {{ t('al año') }}
                  </template>
                </p>
              </div>
              <UFormField :label="t('Cuenta de efectivo')" :hint="p.cashAccount?.balance != null ? whole(p.cashAccount.balance) : undefined" class="w-64 max-sm:w-full">
                <USelect :model-value="p.cashAccount?.id ?? 'none'" :items="cashItems" class="w-full" @update:model-value="link(p, String($event))" />
              </UFormField>
            </div>
          </template>
          <p v-if="!p.holdings.length" class="px-4 py-6 text-center text-sm text-muted sm:px-6">
            {{ t('Sin posiciones.') }}
          </p>
          <UTable v-else :data="p.holdings" :columns="columns" class="text-sm" :ui="{ tr: 'cursor-pointer' }" @select="(_e: Event, row: any) => navigateTo(`/inversion/${row.original.id}`)" />
          <p v-if="p.holdings.some(h => h.priceSource !== 'provider')" class="px-4 pb-3 text-xs text-muted sm:px-6">
            {{ t('* Precio de Yahoo Finance o del extracto: pasa el ratón por encima para ver de cuándo es.') }}
          </p>
        </UCard>
      </template>

      <TradeRepublicConnect v-model:open="trSheet" @done="refresh" />
      <HoldingForm v-model:open="holdingSheet" :holding="editing" :portfolios="(inv?.portfolios ?? []).map(p => ({ id: p.id, name: p.name, provider: p.provider }))" @done="refresh" />
    </template>
  </UDashboardPanel>
</template>
