<script setup lang="ts">
import { TXN_CATEGORIES, fmtMoney } from '../../shared/utils/money'
import type { Analysis, Insight, Recurring } from '../../shared/utils/analysis'

// Análisis: where a month's (or a year's) money went against the usual, what stands out, months in and out,
// categories month by month, the biggest payees and charges, recurring charges, and each payslip against its deposit.
// The server works it out (server/utils/analysis.ts); the period lives in the URL (?period=YYYY-MM, YYYY or 12m).
const { t, period: periodName, shortMonth, shortDate } = useI18n()
useHead({ title: `${t('Análisis')} · FinBites` })
const route = useRoute()
const router = useRouter()
const toast = useToast()

const asked = computed(() => typeof route.query.period === 'string' ? route.query.period : '')
const { data: a, status, refresh } = useFetch<Analysis & { accounts: number, ai: boolean }>('/api/analysis', { query: computed(() => asked.value ? { period: asked.value } : {}) })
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
    ...[...new Set(months.map(m => m.slice(0, 4)))].map(y => ({ value: y, label: y }))
  ]
})
const p = computed(() => a.value?.period)
const isMonth = computed(() => p.value?.months === 1)
const step = (by: number) => p.value && setPeriod(shiftMonth(p.value.id, by))

// Categories: their names in the language and one colour each, the same in every chart.
const COLORS: Record<string, string> = {
  vivienda: 'var(--chart-1)', supermercado: 'var(--chart-2)', transporte: 'var(--chart-3)', compras: 'var(--chart-4)', restaurantes: 'var(--chart-6)',
  ocio: 'var(--chart-7)', salud: 'var(--chart-8)', viajes: 'var(--chart-9)', suscripciones: 'var(--chart-10)', impuestos: 'var(--chart-5)'
}
const colorOf = (id: string) => COLORS[id] || 'var(--ui-border-accented)'
const catOf = (id?: string) => TXN_CATEGORIES.find(c => c.id === id)
const catLabel = (id?: string) => t(catOf(id)?.label || 'Sin categoría')
const money = (c: number) => fmtMoney(c)
const whole = (c: number) => eur0(c / 100)
// Against the usual: «+12 %», and as StatCard shows a change, «+12 % vs lo habitual».
const change = (now: number, usual: number) => `${now >= usual ? '+' : '−'}${Math.round(Math.abs(now - usual) / usual * 100)} %`
const vs = (now: number, usual?: number) => usual && usual > 0 ? `${change(now, usual)} ${t('vs lo habitual')}` : undefined
const NuxtLink = resolveComponent('NuxtLink')

// Movimientos, narrowed to the period (and a category or a payee).
const movs = (q: Record<string, string>) => ({ path: '/movimientos', query: { from: p.value!.from, to: p.value!.to, ...q } })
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
const kept = computed(() => s.value ? s.value.income - s.value.spending : 0)
// The month in progress isn't set against whole months (the projection insight does that), nor is it short yet.
const running = computed(() => p.value?.id === thisMonth)
const usual = computed(() => running.value ? undefined : a.value?.base)

// Months in and out (the last 12 up to the period); a bar opens its month.
const last12 = computed(() => a.value?.months.slice(-12) ?? [])
const flows = computed(() => last12.value.map(m => ({ x: short(m.month), income: m.income / 100, spending: m.spending / 100 })))
const FLOWS = [{ key: 'income', label: t('Entradas'), color: 'var(--chart-1)' }, { key: 'spending', label: t('Gastos'), color: 'var(--chart-2)' }]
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
const byCategory = computed(() => last12.value.map(m => ({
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
const aiBusy = ref(false)
async function fileWithAi() {
  aiBusy.value = true
  try {
    const r = await $fetch<{ ai: number }>('/api/transactions/categorise', { method: 'POST', body: { ai: true } })
    toast.add({ title: t('{n} movimientos clasificados', { n: r.ai }), color: 'success', icon: 'i-lucide-sparkles' })
    await refresh()
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    aiBusy.value = false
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
        <div class="grid-stats shrink-0">
          <StatCard :label="t('Entradas')" icon="i-lucide-arrow-down-left" :value="whole(s.income)" :hint="vs(s.income, usual?.income) || (running ? t('En lo que va de mes') : t('Nóminas y otros cobros'))" class="rise" />
          <StatCard :label="t('Gastos')" icon="i-lucide-arrow-up-right" :value="whole(s.spending)" :hint="vs(s.spending, usual?.spending) || t('Fijos: {amount}', { amount: whole(s.fixed) })" class="rise" style="--i: 1" />
          <StatCard
            :label="t('Te queda')"
            icon="i-lucide-scale"
            :value="whole(kept)"
            :tone="kept < 0 && !running ? 'error' : undefined"
            :hint="running && a.pay.next ? t('Tu nómina debería llegar hacia el {date}', { date: shortDate(`${a.pay.next}T12:00:00`) }) : s.income > 0 && kept >= 0 ? t('El {pct} de lo que entró', { pct: `${Math.round(kept / s.income * 100)} %` }) : undefined"
            class="rise"
            style="--i: 2"
          />
          <StatCard :label="t('Ahorro e inversión')" icon="i-lucide-piggy-bank" :value="whole(s.saving)" :hint="t('Lo que has apartado a otras cuentas')" class="rise" style="--i: 3" />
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
          <UButton v-if="a.ai" :label="t('Clasificar con IA')" icon="i-lucide-sparkles" size="sm" variant="soft" class="ms-auto" :loading="aiBusy" @click="fileWithAi" />
        </div>

        <div class="grid gap-5 sm:gap-6 lg:grid-cols-3">
          <UCard>
            <template #header>
              <h2 class="card-title">
                {{ t('A dónde va') }}
              </h2>
              <p class="card-hint">
                {{ t('Tus gastos de {period}, por categoría.', { period: periods.find(x => x.value === p!.id)?.label ?? p.id }) }}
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
                  <NuxtLink :to="movs({ category: c.id === '-' ? '' : c.id })" class="row-line pressable hover:bg-elevated/50 -mx-2 rounded-lg px-2">
                    <span class="flex min-w-0 items-center gap-2.5"><i class="dot" :style="{ background: colorOf(c.id) }" /><span class="truncate">{{ catLabel(c.id) }}</span></span>
                    <span class="num shrink-0">
                      <span v-if="usual?.categories[c.id]" class="mr-2 text-xs" :class="c.amount > usual.categories[c.id]! * 1.1 ? 'text-warning' : 'text-muted'">{{ change(c.amount, usual.categories[c.id]!) }}</span>
                      <span class="font-medium text-highlighted">{{ whole(c.amount) }}</span>
                    </span>
                  </NuxtLink>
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
                <NuxtLink :to="movs({ q: m.payee })" class="row-line pressable hover:bg-elevated/50 -mx-2 rounded-lg px-2">
                  <span class="flex min-w-0 items-center gap-2.5">
                    <UIcon :name="catOf(m.category)?.icon || 'i-lucide-circle-dashed'" class="size-4 shrink-0 text-muted" />
                    <span class="truncate">{{ m.payee }}</span>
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
                <li v-for="b in s.biggest" :key="b.id" class="row-line">
                  <span class="min-w-0 truncate">{{ b.payee }} <span class="text-xs text-muted">· {{ shortDate(`${b.date}T12:00:00`) }}</span></span>
                  <span class="num shrink-0 font-medium text-highlighted">{{ money(b.amount) }}</span>
                </li>
              </ul>
            </template>
          </UCard>

          <UCard id="recurring">
            <template #header>
              <h2 class="card-title">
                {{ t('Pagos recurrentes y suscripciones') }}
              </h2>
              <p class="card-hint">
                {{ a.recurring.length ? t('{monthly} al mes, {yearly} al año.', { monthly: money(recurringMonthly), yearly: whole(recurringMonthly * 12) }) : t('Los que vuelven cada semana, mes, trimestre o año por un importe parecido.') }}
              </p>
            </template>
            <p v-if="!a.recurring.length" class="py-6 text-center text-sm text-muted">
              {{ t('Aún no hay ninguno: hacen falta al menos tres meses de movimientos.') }}
            </p>
            <ul>
              <li v-for="r in a.recurring" :key="r.key">
                <NuxtLink :to="{ path: '/movimientos', query: { q: r.payee } }" class="row-line pressable hover:bg-elevated/50 -mx-2 rounded-lg px-2">
                  <span class="flex min-w-0 items-center gap-2.5">
                    <UIcon :name="catOf(r.category)?.icon || 'i-lucide-repeat'" class="size-4 shrink-0 text-muted" />
                    <span class="min-w-0">
                      <span class="block truncate">{{ r.payee }}</span>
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
    </template>
  </UDashboardPanel>
</template>
