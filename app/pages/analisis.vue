<script setup lang="ts">
import { fmtMoney, shownName, type Txn } from '../../shared/utils/money'
import type { Analysis, Insight, Recurring } from '../../shared/utils/analysis'
import type { ShownProfile } from '../composables/useProfiles'

// Análisis: where a month's (or a year's) money went against the usual, what stands out, months in and out,
// categories month by month, the biggest payees and charges, recurring charges, and each payslip against its deposit.
// The server works it out (server/utils/analysis.ts); the period lives in the URL (?period=YYYY-MM, YYYY, 12m or all).
// Each figure, category and «Entre tus cuentas» payee opens what it's made of (/api/analysis/items) in a sheet.
const { t, period: periodName, shortMonth, shortDate } = useI18n()
useHead({ title: `${t('Análisis')} · FinBites` })
const route = useRoute()
const router = useRouter()
const toast = useToast()

const asked = computed(() => typeof route.query.period === 'string' ? route.query.period : '')
const { data: a, status, refresh } = await useFetch<Analysis & { accounts: number, ai: boolean }>('/api/analysis', { query: computed(() => asked.value ? { period: asked.value } : {}) })
const setPeriod = (period: string) => router.replace({ query: { ...route.query, period } })

const monthLabel = (m: string) => periodName({ month: Number(m.slice(5, 7)), year: Number(m.slice(0, 4)) })
const short = (m: string) => `${shortMonth(Number(m.slice(5, 7)))} ${m.slice(2, 4)}`
const thisMonth = new Date().toISOString().slice(0, 7)
const periods = computed(() => {
  if (!a.value) return []
  const months: string[] = []
  for (let m = thisMonth; m >= a.value.first && months.length < 36; m = shiftMonth(m, -1)) months.push(m)
  return [
    ...months.map(m => ({ value: m, label: monthLabel(m) })),
    { value: '12m', label: t('Últimos 12 meses') },
    ...[...new Set(months.map(m => m.slice(0, 4)))].map(y => ({ value: y, label: y })),
    { value: 'all', label: t('Todos los datos') }
  ]
})
const p = computed(() => a.value?.period)
const isMonth = computed(() => p.value?.months === 1)
const all = computed(() => p.value?.id === 'all')
const periodLabel = computed(() => periods.value.find(x => x.value === p.value?.id)?.label ?? p.value?.id ?? '')
const step = (by: number) => p.value && setPeriod(shiftMonth(p.value.id, by))

// Categories: their names in the language and one colour each, the same in every chart.
const COLORS: Record<string, string> = {
  vivienda: 'var(--chart-1)', supermercado: 'var(--chart-2)', transporte: 'var(--chart-3)', compras: 'var(--chart-4)', restaurantes: 'var(--chart-6)',
  ocio: 'var(--chart-7)', salud: 'var(--chart-8)', viajes: 'var(--chart-9)', suscripciones: 'var(--chart-10)', impuestos: 'var(--chart-5)'
}
// The user's own categories take the colours the app's don't use, in the order they were made.
const { own, find: catOf, label: catLabel } = useCategories()
const OWN_COLORS = ['var(--ui-color-primary-300)', 'var(--ui-color-info-400)', 'var(--ui-color-warning-600)', 'var(--ui-color-error-300)', 'var(--ui-color-secondary-300)']
const colorOf = (id: string) => COLORS[id] || (own.value.some(c => c.id === id) ? OWN_COLORS[own.value.findIndex(c => c.id === id) % OWN_COLORS.length]! : 'var(--ui-border-accented)')
const money = (c: number) => fmtMoney(c)
const whole = (c: number) => eur0(c / 100)
// Against the usual: «+12 %», and as StatCard shows a change, «+12 % vs lo habitual».
const change = (now: number, usual: number) => `${now >= usual ? '+' : '−'}${Math.round(Math.abs(now - usual) / usual * 100)} %`
const vs = (now: number, usual?: number) => usual && usual > 0 ? `${change(now, usual)} ${t('vs lo habitual')}` : undefined
const NuxtLink = resolveComponent('NuxtLink')

// Movimientos, narrowed to the period (and a category or a payee).
const movs = (q: Record<string, string>) => ({ path: '/movimientos', query: { ...(!all.value && { from: p.value!.from, to: p.value!.to }), ...q } })
const linkOf = (to?: string) => !to ? undefined : to.startsWith('cat:') ? movs({ category: to.slice(4) === '-' ? '' : to.slice(4) }) : to.startsWith('q:') ? movs({ q: to.slice(2) }) : to.startsWith('#') ? { query: route.query, hash: to } : to
const say = (i: Insight) => {
  const x: Record<string, string | number> = { ...i.params }
  if (typeof x.period === 'string') x.period = monthLabel(x.period)
  if (typeof x.date === 'string') x.date = shortDate(`${x.date}T12:00:00`)
  if (typeof x.category === 'string') x.category = catLabel(x.category)
  return t(i.text, x)
}
const TONE = { success: 'bg-success/10 text-success', warning: 'bg-warning/10 text-warning', error: 'bg-error/10 text-error', info: 'bg-info/10 text-info', neutral: 'bg-elevated text-toned' }

const s = computed(() => a.value?.summary)
// Morph (useMorph): the payee or movement opened from here, marked on one row only (a name twice cancels it): a payee
// in both lists from «En qué se va», a movement from the open sheet rather than the list behind it.
const morph = useMorph()
const inTop = (key: string) => !!s.value?.merchants.slice(0, 10).some(m => m.key === key)
const kept = computed(() => s.value ? s.value.income - s.value.spending : 0)
// The month in progress isn't set against whole months (the projection insight does that), nor is it short yet.
const running = computed(() => p.value?.id === thisMonth)
const usual = computed(() => running.value ? undefined : a.value?.base)

// The figures at the top; each but «Te queda» opens its movements.
type Bucket = 'income' | 'spending' | 'fixed' | 'saving' | 'moved'
const cards = computed(() => {
  const x = s.value!
  return [
    { bucket: 'income', label: t('Entradas'), icon: 'i-lucide-arrow-down-left', value: whole(x.income), hint: vs(x.income, usual.value?.income) || (running.value ? t('En lo que va de mes') : t('Nóminas y otros cobros')) },
    { bucket: 'spending', label: t('Gastos'), icon: 'i-lucide-arrow-up-right', value: whole(x.spending), hint: vs(x.spending, usual.value?.spending) },
    { bucket: 'fixed', label: t('Gastos fijos'), icon: 'i-lucide-repeat', value: whole(x.fixed), hint: t('Recibos y suscripciones que se repiten') },
    {
      label: t('Te queda'), icon: 'i-lucide-scale', value: whole(kept.value), tone: kept.value < 0 && !running.value ? 'error' as const : undefined,
      hint: running.value && a.value!.pay.next ? t('Tu nómina debería llegar hacia el {date}', { date: shortDate(`${a.value!.pay.next}T12:00:00`) }) : x.income > 0 && kept.value >= 0 ? t('El {pct} de lo que entró', { pct: `${Math.round(kept.value / x.income * 100)} %` }) : undefined
    },
    { bucket: 'saving', label: t('Ahorro e inversión'), icon: 'i-lucide-piggy-bank', value: whole(x.saving), hint: t('Lo que has apartado a otras cuentas') },
    { bucket: 'moved', label: t('Entre tus cuentas'), icon: 'i-lucide-arrow-left-right', value: whole(x.moved), hint: t('Ni gasto ni ingreso: tu dinero de una cuenta a otra') }
  ] as { bucket?: Bucket, label: string, icon: string, value: string, hint?: string, tone?: 'error' }[]
})

// What a figure is made of, in a sheet: its movements in the period (and in one category, or with one payee).
type Item = Txn & { bucket: string, eur: number }
// shallowRef: the latest request is told apart by identity (a deep ref would hand back a proxy).
const sheet = shallowRef<{ title: string, query: Record<string, string>, data?: { total: number, count: number, items: Item[] } } | null>(null)
const shown = ref(100)
async function openItems(title: string, query: { bucket: Bucket, category?: string, key?: string }) {
  const mine = { title, query: { period: p.value!.id, ...query } }
  sheet.value = mine
  shown.value = 100
  try {
    const data = await $fetch<{ total: number, count: number, items: Item[] }>('/api/analysis/items', { query: mine.query })
    if (sheet.value === mine) sheet.value = { ...mine, data }
  } catch (e) {
    if (sheet.value === mine) sheet.value = null
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  }
}
const { byId } = useAccounts()
const accountName = (id: string) => byId.value.get(id) ? shownName(byId.value.get(id)!) : ''

// Months in and out (the last 12 up to the period, or every one); a bar opens its month. With many months, the chart
// thins its labels itself (TanStack Charts) so they don't overlap.
const last12 = computed(() => (all.value ? a.value?.months : a.value?.months.slice(-12)) ?? [])
const flows = computed(() => last12.value.map(m => ({ x: short(m.month), income: m.income / 100, spending: m.spending / 100 })))
const FLOWS = [{ key: 'income' as const, label: t('Entradas'), color: 'var(--chart-1)' }, { key: 'spending' as const, label: t('Gastos'), color: 'var(--chart-2)' }]
const openMonth = (pt: { datum: { x: string } } | null) => {
  const m = pt && last12.value.find(r => short(r.month) === pt.datum.x)
  if (m) setPeriod(m.month)
}

// Categories month by month: the six biggest of those months, and the rest together.
const top = computed(() => {
  const total = new Map<string, number>()
  for (const m of last12.value) for (const [c, v] of Object.entries(m.categories)) total.set(c, (total.get(c) || 0) + v)
  return [...total].filter(([, v]) => v > 0).sort((x, y) => y[1] - x[1]).slice(0, 6).map(([c]) => c)
})
const keyOf = (c: string) => c === '-' ? 'none' : c
const byCategory = computed(() => last12.value.map((m): Record<string, string | number> => ({
  x: short(m.month),
  ...Object.fromEntries(top.value.map(c => [keyOf(c), Math.max(0, (m.categories[c] || 0) / 100)])),
  rest: Math.max(0, (m.spending - top.value.reduce((n, c) => n + (m.categories[c] || 0), 0)) / 100)
})))
const catSeries = computed(() => [...top.value.map(c => ({ key: keyOf(c), label: catLabel(c), color: colorOf(c) })), { key: 'rest', label: t('El resto'), color: 'var(--ui-text-dimmed)' }])
// The same as a table: the last six months, and their average.
const tableMonths = computed(() => last12.value.slice(-6))
const tableRows = computed(() => {
  const ids = [...new Set(tableMonths.value.flatMap(m => Object.keys(m.categories)))]
  return ids.map(id => ({ id, values: tableMonths.value.map(m => m.categories[id] || 0) }))
    .map(r => ({ ...r, avg: r.values.reduce((x, y) => x + y, 0) / r.values.length })).filter(r => r.avg > 0).sort((x, y) => y.avg - x.avg)
})

const donut = computed(() => (s.value?.categories ?? []).map(c => ({ name: catLabel(c.id), value: c.amount / 100 })))
const donutColors = computed(() => (s.value?.categories ?? []).map(c => colorOf(c.id)))

const EVERY: Record<Recurring['every'], string> = { week: t('Semanal'), month: t('Mensual'), quarter: t('Trimestral'), year: t('Anual') }
const recurringMonthly = computed(() => (a.value?.recurring ?? []).reduce((n, r) => n + r.monthly, 0))

const PAY = { ok: { label: t('Cuadra'), color: 'success' }, diff: { label: t('Diferencia'), color: 'warning' }, missing: { label: t('Sin ingreso'), color: 'error' }, waiting: { label: t('Por llegar'), color: 'neutral' } } as const

// What the server worked out but hasn't written yet goes to the movements, once a visit.
let filed = false
watch(() => a.value?.unsaved, (n) => {
  if (!import.meta.client || !n || filed) return
  filed = true
  $fetch('/api/transactions/categorise', { method: 'POST' }).catch(() => {})
}, { immediate: true })
// The AI files what it knows, then looks the rest up on the web (when the server has a search model): what it found shows in a sheet.
type WebFound = { key: string, about: string, category: string | null, count: number, profile: ShownProfile }
const aiBusy = ref(false)
const aiWeb = ref(false)
const webFound = ref<WebFound[]>([])
async function fileWithAi() {
  aiBusy.value = true
  try {
    const r = await $fetch<{ ai: number }>('/api/transactions/categorise', { method: 'POST', body: { ai: true } })
    toast.add({ title: t('{n} movimientos clasificados', { n: r.ai }), color: 'success', icon: 'i-lucide-sparkles' })
    aiWeb.value = true
    const w = await $fetch<{ web: boolean, found: WebFound[] }>('/api/transactions/lookup', { method: 'POST' })
    if (w.found.length) webFound.value = w.found
    else if (w.web) toast.add({ title: t('La web no aclaró ningún comercio más'), color: 'neutral', icon: 'i-lucide-globe' })
    await refresh()
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    aiBusy.value = false
    aiWeb.value = false
  }
}
</script>

<template>
  <UDashboardPanel id="analysis">
    <template #header>
      <AppNavbar :title="t('Análisis')" :description="t('A dónde va tu dinero, mes a mes.')" :years="false">
        <div v-if="p && periods.length" class="flex items-center gap-1">
          <UButton v-if="isMonth" icon="i-lucide-chevron-left" color="neutral" variant="ghost" size="sm" class="max-sm:hidden" :aria-label="t('Mes anterior')" :disabled="p.id <= a!.first" @click="step(-1)" />
          <USelect :model-value="p.id" :items="periods" class="w-36 sm:w-44" :aria-label="t('Periodo')" @update:model-value="setPeriod(String($event))" />
          <UButton v-if="isMonth" icon="i-lucide-chevron-right" color="neutral" variant="ghost" size="sm" class="max-sm:hidden" :aria-label="t('Mes siguiente')" :disabled="p.id >= thisMonth" @click="step(1)" />
        </div>
      </AppNavbar>
    </template>

    <template #body>
      <div v-if="status === 'pending' && !a" class="grid place-items-center py-20">
        <UIcon name="i-lucide-loader-circle" class="size-6 animate-spin text-muted" />
      </div>
      <section v-else-if="a && !a.accounts" class="surface mx-auto max-w-xl px-6 py-10 text-center">
        <UIcon name="i-lucide-chart-column" class="size-8 text-primary" />
        <h2 class="mt-3 text-lg font-semibold text-highlighted">
          {{ t('Conecta tus cuentas para verlo') }}
        </h2>
        <p class="mt-1 text-sm text-muted">
          {{ t('Con tus movimientos, FinBites los clasifica, te enseña en qué se va cada mes y cuadra tus nóminas con lo que te ingresan.') }}
        </p>
        <UButton :label="t('Ir a Cuentas')" to="/cuentas" icon="i-lucide-wallet" class="mt-5" />
      </section>
      <template v-else-if="a && s && p">
        <div class="grid shrink-0 grid-cols-2 gap-3 sm:grid-cols-3 2xl:grid-cols-6">
          <component
            :is="c.bucket ? 'button' : 'div'"
            v-for="(c, n) in cards"
            :key="c.label"
            :type="c.bucket ? 'button' : undefined"
            class="rise min-w-0 rounded-xl text-start"
            :class="{ 'pressable focus-visible:outline-2 focus-visible:outline-primary': c.bucket }"
            :style="{ '--i': n }"
            @click="c.bucket && openItems(c.label, { bucket: c.bucket })"
          >
            <StatCard :label="c.label" :icon="c.icon" :value="c.value" :hint="c.hint" :tone="c.tone" class="h-full" :class="{ 'transition-colors hover:bg-elevated/40': c.bucket }" />
          </component>
        </div>

        <p v-if="a.missing.length" class="-mt-2 shrink-0 text-xs text-muted">
          {{ t('En euros. Los movimientos en {list} no cuentan: no hay cambio para ellos.', { list: a.missing.join(', ') }) }}
        </p>

        <div v-if="a.insights.length" class="grid shrink-0 gap-2 sm:grid-cols-2">
          <component :is="i.to ? NuxtLink : 'div'" v-for="(i, n) in a.insights" :key="n" :to="linkOf(i.to)" class="surface pressable flex items-start gap-3 px-4 py-3 text-sm" :class="{ 'hover:bg-elevated/50': i.to }">
            <span class="grid size-8 shrink-0 place-items-center rounded-lg" :class="TONE[i.tone]">
              <UIcon :name="i.icon" class="size-4" aria-hidden="true" />
            </span>
            <span class="private min-w-0 self-center text-default">{{ say(i) }}</span>
          </component>
        </div>

        <div v-if="a.uncategorised" class="flex shrink-0 flex-wrap items-center gap-2 rounded-xl bg-elevated/60 px-4 py-2.5 text-sm">
          <UIcon name="i-lucide-circle-dashed" class="size-4 text-muted" />
          <span class="text-toned">{{ t('{n} gastos sin categoría', { n: a.uncategorised }) }}</span>
          <UButton :label="t('Verlos')" :to="movs({ category: '' })" color="neutral" variant="link" size="sm" />
          <UButton v-if="a.ai" :label="aiWeb ? t('Buscando en la web…') : t('Clasificar con IA')" icon="i-lucide-sparkles" size="sm" variant="soft" class="ms-auto" :loading="aiBusy" @click="fileWithAi" />
        </div>

        <div class="grid gap-5 sm:gap-6 lg:grid-cols-3">
          <UCard>
            <template #header>
              <h2 class="card-title">
                {{ t('A dónde va') }}
              </h2>
              <p class="card-hint">
                {{ all ? t('Todos tus gastos, por categoría.') : t('Tus gastos de {period}, por categoría.', { period: periodLabel }) }}
              </p>
            </template>
            <p v-if="!donut.length" class="py-10 text-center text-sm text-muted">
              {{ t('Sin gastos en este periodo.') }}
            </p>
            <template v-else>
              <UChart type="donut" :data="donut" index="name" :categories="['value']" :legend="false" :thickness="26" :colors="donutColors" :format="eur0" :height="220" :aria-label="t('Gastos por categoría')">
                <template #center>
                  <div class="text-center">
                    <p class="eyebrow">
                      {{ t('Gastos') }}
                    </p>
                    <p class="num font-semibold text-highlighted">
                      {{ whole(s.spending) }}
                    </p>
                  </div>
                </template>
              </UChart>
              <ul class="mt-4">
                <li v-for="c in s.categories" :key="c.id">
                  <button type="button" class="row-line pressable hover:bg-elevated/50 -mx-2 w-[calc(100%+1rem)] rounded-lg px-2 text-start" @click="openItems(catLabel(c.id), { bucket: 'spending', category: c.id })">
                    <span class="flex min-w-0 items-center gap-2.5"><i class="dot" :style="{ background: colorOf(c.id) }" /><span class="truncate">{{ catLabel(c.id) }}</span></span>
                    <span class="num shrink-0">
                      <span v-if="usual?.categories[c.id]" class="mr-2 text-xs" :class="c.amount > usual.categories[c.id]! * 1.1 ? 'text-warning' : 'text-muted'">{{ change(c.amount, usual.categories[c.id]!) }}</span>
                      <span class="font-medium text-highlighted">{{ whole(c.amount) }}</span>
                    </span>
                  </button>
                </li>
              </ul>
            </template>
          </UCard>

          <UCard class="lg:col-span-2">
            <template #header>
              <h2 class="card-title">
                {{ t('Entradas y gastos') }}
              </h2>
              <p class="card-hint">
                {{ t('Cada mes, sin contar lo que mueves entre tus cuentas. Pulsa un mes para verlo.') }}
              </p>
            </template>
            <UChart type="bar" :data="flows" index="x" :categories="FLOWS" :format="eur0" :height="240" :aria-label="t('Entradas y gastos por mes')" class="cursor-pointer" @select="openMonth" />
            <div class="mt-6 border-t border-default pt-4">
              <h3 class="card-title">
                {{ t('Gastos por categoría, mes a mes') }}
              </h3>
              <UChart type="bar" stacked :data="byCategory" index="x" :categories="catSeries" :format="eur0" :height="240" :aria-label="t('Gastos por categoría, mes a mes')" class="mt-2 cursor-pointer" @select="openMonth" />
            </div>
          </UCard>
        </div>

        <UCard v-if="tableRows.length" :ui="{ body: 'p-0 sm:p-0' }">
          <template #header>
            <h2 class="card-title">
              {{ t('Categorías en los últimos meses') }}
            </h2>
            <p class="card-hint">
              {{ t('Lo gastado en cada una, y su media.') }}
            </p>
          </template>
          <div class="overflow-x-auto">
            <table class="w-full text-sm">
              <thead class="text-xs text-muted">
                <tr>
                  <th class="px-4 py-2 text-start font-medium sm:px-6">
                    {{ t('Categoría') }}
                  </th>
                  <th v-for="m in tableMonths" :key="m.month" class="px-3 py-2 text-end font-medium" :class="{ 'text-highlighted': m.month === p.id }">
                    {{ short(m.month) }}
                  </th>
                  <th class="px-4 py-2 text-end font-medium sm:px-6">
                    {{ t('Media') }}
                  </th>
                </tr>
              </thead>
              <tbody class="divide-y divide-default">
                <tr v-for="r in tableRows" :key="r.id">
                  <td class="px-4 py-2 sm:px-6">
                    <span class="flex items-center gap-2 whitespace-nowrap"><i class="dot" :style="{ background: colorOf(r.id) }" />{{ catLabel(r.id) }}</span>
                  </td>
                  <td v-for="(v, n) in r.values" :key="n" class="num px-3 py-2 text-end" :class="v > r.avg * 1.25 && r.avg > 2000 ? 'text-warning' : 'text-toned'">
                    {{ v > 0 ? whole(v) : '—' }}
                  </td>
                  <td class="num px-4 py-2 text-end font-medium text-highlighted sm:px-6">
                    {{ whole(r.avg) }}
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </UCard>

        <div class="grid gap-5 sm:gap-6 lg:grid-cols-2">
          <UCard>
            <template #header>
              <h2 class="card-title">
                {{ t('Dónde más gastas') }}
              </h2>
              <p class="card-hint">
                {{ t('Comercios y personas, por lo que suman en el periodo.') }}
              </p>
            </template>
            <p v-if="!s.merchants.length" class="py-6 text-center text-sm text-muted">
              {{ t('Sin gastos en este periodo.') }}
            </p>
            <ul>
              <li v-for="m in s.merchants.slice(0, 10)" :key="m.key">
                <NuxtLink :to="`/comercio/${encodeURIComponent(m.key)}`" class="row-line pressable hover:bg-elevated/50 -mx-2 rounded-lg px-2" :class="{ 'morph-on': morph === `payee:${m.key}` }">
                  <span class="flex min-w-0 items-center gap-2.5">
                    <UIcon :name="catOf(m.category)?.icon || 'i-lucide-circle-dashed'" class="morph-avatar size-4 shrink-0 text-muted" />
                    <span class="morph-title truncate">{{ m.payee }}</span>
                    <span v-if="m.count > 1" class="shrink-0 text-xs text-muted">×{{ m.count }}</span>
                  </span>
                  <span class="num shrink-0 font-medium text-highlighted">{{ money(m.amount) }}</span>
                </NuxtLink>
              </li>
            </ul>
            <template v-if="s.biggest.length">
              <h3 class="eyebrow mt-5">
                {{ t('Los mayores gastos') }}
              </h3>
              <ul class="mt-1">
                <li v-for="b in s.biggest" :key="b.id">
                  <NuxtLink :to="`/movimiento/${b.id}`" class="row-line pressable hover:bg-elevated/50 -mx-2 rounded-lg px-2" :class="{ 'morph-on': !sheet && morph === `txn:${b.id}` }">
                    <span class="flex min-w-0 items-baseline gap-1">
                      <span class="morph-title truncate">{{ b.payee }}</span>
                      <span class="shrink-0 text-xs text-muted">· {{ shortDate(`${b.date}T12:00:00`) }}</span>
                    </span>
                    <span class="morph-amount num shrink-0 font-medium text-highlighted">{{ money(b.amount) }}</span>
                  </NuxtLink>
                </li>
              </ul>
            </template>
          </UCard>

          <UCard id="recurring">
            <template #header>
              <div class="flex items-start justify-between gap-2">
                <h2 class="card-title">
                  {{ t('Pagos recurrentes y suscripciones') }}
                </h2>
                <UButton :label="t('Ver todos')" to="/periodicos" trailing-icon="i-lucide-chevron-right" variant="link" size="sm" class="-my-1 shrink-0 px-0" />
              </div>
              <p class="card-hint">
                {{ a.recurring.length ? t('{monthly} al mes, {yearly} al año.', { monthly: money(recurringMonthly), yearly: whole(recurringMonthly * 12) }) : t('Los que vuelven cada semana, mes, trimestre o año por un importe parecido.') }}
              </p>
            </template>
            <p v-if="!a.recurring.length" class="py-6 text-center text-sm text-muted">
              {{ t('Aún no hay ninguno: hacen falta al menos tres meses de movimientos.') }}
            </p>
            <ul>
              <li v-for="r in a.recurring" :key="r.key">
                <NuxtLink :to="`/comercio/${encodeURIComponent(r.key)}`" class="row-line pressable hover:bg-elevated/50 -mx-2 rounded-lg px-2" :class="{ 'morph-on': morph === `payee:${r.key}` && !inTop(r.key) }">
                  <span class="flex min-w-0 items-center gap-2.5">
                    <UIcon :name="catOf(r.category)?.icon || 'i-lucide-repeat'" class="morph-avatar size-4 shrink-0 text-muted" />
                    <span class="min-w-0">
                      <span class="morph-title block truncate">{{ r.payee }}</span>
                      <span class="block text-xs text-muted">{{ EVERY[r.every] }} · {{ t('próximo hacia el {date}', { date: shortDate(`${r.next}T12:00:00`) }) }}</span>
                    </span>
                  </span>
                  <span class="shrink-0 text-end">
                    <span class="num block font-medium text-highlighted">{{ money(r.amount) }}</span>
                    <UBadge v-if="r.change" :label="`${r.change.to > r.change.from ? '+' : '−'}${money(Math.abs(r.change.to - r.change.from))}`" :color="r.change.to > r.change.from ? 'warning' : 'success'" variant="subtle" size="sm" />
                  </span>
                </NuxtLink>
              </li>
            </ul>
          </UCard>
        </div>

        <UCard v-if="s.moves.length" id="moved">
          <template #header>
            <h2 class="card-title">
              {{ t('Entre tus cuentas') }}
            </h2>
            <p class="card-hint">
              {{ t('Lo que pasa de una cuenta tuya a otra, a ti mismo o a pagar tus tarjetas: no cuenta como gasto ni como ingreso.') }}
            </p>
          </template>
          <ul>
            <li v-for="m in s.moves" :key="m.key">
              <button type="button" class="row-line pressable hover:bg-elevated/50 -mx-2 w-[calc(100%+1rem)] rounded-lg px-2 text-start" @click="openItems(m.payee, { bucket: 'moved', key: m.key })">
                <span class="flex min-w-0 items-center gap-2.5">
                  <UIcon name="i-lucide-arrow-left-right" class="size-4 shrink-0 text-muted" />
                  <span class="truncate">{{ m.payee }}</span>
                  <span v-if="m.count > 1" class="shrink-0 text-xs text-muted">×{{ m.count }}</span>
                </span>
                <span class="num shrink-0 font-medium text-highlighted">{{ money(m.amount) }}</span>
              </button>
            </li>
          </ul>
        </UCard>

        <UCard v-if="a.pay.matches.length || a.pay.salaryLike.length" id="pay" :ui="{ body: 'p-0 sm:p-0' }">
          <template #header>
            <h2 class="card-title">
              {{ t('Tus nóminas y lo que te ingresan') }}
            </h2>
            <p class="card-hint">
              {{ a.pay.next ? t('Cada nómina con su ingreso en el banco. La próxima debería llegar hacia el {date}.', { date: shortDate(`${a.pay.next}T12:00:00`) }) : t('Cada nómina con su ingreso en el banco.') }}
            </p>
          </template>
          <ul class="divide-y divide-default">
            <li v-for="m in a.pay.matches" :key="m.payslips.join()" class="flex flex-wrap items-center gap-x-4 gap-y-1 px-4 py-3 sm:px-6">
              <NuxtLink :to="{ path: '/nominas', query: { id: m.payslips[0] } }" class="min-w-36 font-medium text-highlighted hover:underline">
                {{ monthLabel(`${m.year}-${String(m.month).padStart(2, '0')}`) }}<span v-if="m.payslips.length > 1" class="text-xs font-normal text-muted"> · {{ t('con paga extra') }}</span>
              </NuxtLink>
              <span class="num text-sm text-muted">{{ t('Líquido {amount}', { amount: money(m.net) }) }}</span>
              <span v-if="m.txn" class="min-w-0 flex-1 truncate text-sm text-toned">
                {{ t('Ingresado el {date}', { date: shortDate(`${m.txn.date}T12:00:00`) }) }} · {{ m.txn.payee }}
              </span>
              <span v-else class="flex-1" />
              <span v-if="m.txn" class="num text-sm font-medium" :class="m.status === 'ok' ? 'text-highlighted' : 'text-warning'">
                {{ money(m.txn.amount) }}<span v-if="m.diff" class="ms-1 text-xs">({{ fmtMoney(m.diff, 'EUR', true) }})</span>
              </span>
              <UBadge :label="PAY[m.status].label" :color="PAY[m.status].color" variant="subtle" size="sm" />
            </li>
            <li v-for="x in a.pay.salaryLike" :key="x.id" class="flex flex-wrap items-center gap-x-4 gap-y-1 px-4 py-3 sm:px-6">
              <span class="min-w-36 text-muted">{{ shortDate(`${x.date}T12:00:00`) }}</span>
              <span class="min-w-0 flex-1 truncate text-sm text-toned">{{ x.payee }}</span>
              <span class="num text-sm font-medium text-highlighted">{{ money(x.amount) }}</span>
              <UBadge :label="t('Sin nómina')" color="info" variant="subtle" size="sm" />
            </li>
          </ul>
        </UCard>
      </template>

      <AppSheet :open="!!sheet" side :title="sheet?.title" :description="periodLabel" width="sm:max-w-lg" @update:open="v => { if (!v) sheet = null }">
        <template #body>
          <div v-if="!sheet?.data" class="grid place-items-center py-16">
            <UIcon name="i-lucide-loader-circle" class="size-6 animate-spin text-muted" />
          </div>
          <template v-else>
            <p class="num display text-3xl text-highlighted">
              {{ money(sheet.data.total) }}
            </p>
            <p class="mt-1 text-sm text-muted">
              {{ t('{n} movimientos', { n: sheet.data.count }) }}
            </p>
            <p v-if="!sheet.data.items.length" class="py-10 text-center text-sm text-muted">
              {{ t('Sin movimientos en este periodo.') }}
            </p>
            <ul class="mt-4 divide-y divide-default">
              <li v-for="i in sheet.data.items.slice(0, shown)" :key="i.id">
                <NuxtLink :to="`/movimiento/${i.id}`" class="pressable -mx-2 flex items-center gap-3 rounded-lg px-2 py-2.5 text-sm hover:bg-elevated/50" :class="{ 'morph-on': morph === `txn:${i.id}` }">
                  <span class="morph-avatar grid size-8 shrink-0 place-items-center rounded-lg bg-elevated text-toned">
                    <UIcon :name="catOf(i.category)?.icon || (i.amount > 0 ? 'i-lucide-arrow-down-left' : 'i-lucide-arrow-up-right')" class="size-4" />
                  </span>
                  <span class="min-w-0 flex-1">
                    <span class="morph-title block truncate font-medium text-highlighted">{{ i.counterparty || i.description }}</span>
                    <span class="block truncate text-xs text-muted">{{ shortDate(`${i.bookingDate}T12:00:00`) }} · {{ catLabel(i.category) }} · {{ accountName(i.account) }}</span>
                  </span>
                  <span class="num shrink-0 text-end font-medium" :class="i.amount > 0 ? 'text-success' : 'text-highlighted'">
                    <span class="morph-amount">{{ fmtMoney(i.amount, i.currency, true) }}</span>
                    <span v-if="i.currency !== 'EUR'" class="block text-xs font-normal text-muted">≈ {{ fmtMoney(i.eur, 'EUR', true) }}</span>
                  </span>
                </NuxtLink>
              </li>
            </ul>
            <UButton v-if="sheet.data.items.length > shown" :label="t('Ver más ({n})', { n: sheet.data.items.length - shown })" color="neutral" variant="outline" size="sm" class="mt-3" @click="shown += 100" />
            <p v-if="sheet.data.count > sheet.data.items.length" class="mt-3 text-xs text-muted">
              {{ t('Los {n} más recientes.', { n: sheet.data.items.length }) }}
            </p>
          </template>
        </template>
      </AppSheet>

      <AppSheet :open="webFound.length > 0" :title="t('Encontrado en la web')" :description="t('Los comercios que la IA no conocía, y dónde los ha clasificado.')" @update:open="v => { if (!v) webFound = [] }">
        <template #body>
          <ul class="divide-y divide-default">
            <li v-for="f in webFound" :key="f.key">
              <NuxtLink :to="`/comercio/${encodeURIComponent(f.key)}`" class="pressable -mx-2 flex items-center gap-3 rounded-lg px-2 py-2.5 text-sm hover:bg-elevated/50">
                <PayeeAvatar :profile="f.profile" icon="i-lucide-store" />
                <span class="min-w-0 flex-1">
                  <span class="block truncate font-medium text-highlighted">{{ f.profile.name }}</span>
                  <span v-if="f.about" class="block truncate text-xs text-muted">{{ f.about }}</span>
                </span>
                <span class="shrink-0 text-end">
                  <span class="block" :class="f.category ? 'text-highlighted' : 'text-muted'">{{ f.category ? catLabel(f.category) : t('Sin categoría') }}</span>
                  <span v-if="f.count" class="block text-xs text-muted">{{ t('{n} movimientos', { n: f.count }) }}</span>
                </span>
              </NuxtLink>
            </li>
          </ul>
        </template>
      </AppSheet>
    </template>
  </UDashboardPanel>
</template>
