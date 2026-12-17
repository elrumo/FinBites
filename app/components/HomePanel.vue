<script setup lang="ts">
import { ACCOUNT_TYPES, TXN_CATEGORIES, accountInEuros, fmtMoney, shownName, type Account } from '../../shared/utils/money'
import { payeeKey, type Analysis } from '../../shared/utils/analysis'
import type { Connection } from '~/composables/useAccounts'

// Inicio (apple/docs/DESIGN.md, "Inicio"): how your money is today, and where to go to act. Each block summarises a
// section and links to it; a block with nothing to say isn't shown. Amounts: accounts and movements in cents
// (fmtMoney), payslips in euros (eur).
const { t, month, period, shortDate } = useI18n()
const profiles = useProfiles()
useHead({ title: `${t('Inicio')} · FinBites` })
const { data: acc } = useAccounts()
const { data: payslips, all } = usePayslips()
// Awaited, so the page arrives whole: a row the user comes back to morphs back into place (useMorph).
const [{ data: an }, { data: txns }] = await Promise.all([
  useFetch<Analysis & { accounts: number, ai: boolean }>('/api/analysis', { key: 'home-analysis' }),
  useFetch<TxnPage>('/api/transactions', { key: 'home-txns', default: () => ({ items: [], total: 0, sums: {} }) })
])
const { items: addItems, uploading, add } = useAdd()
const morph = useMorph()

const accounts = computed(() => acc.value.accounts.filter(a => !a.archived))
const hasAccounts = computed(() => accounts.value.length > 0)
const hasPay = computed(() => payslips.value.length > 0)
const nw = computed(() => acc.value.netWorth)
const today = new Date().toISOString().slice(0, 10)
const DAY = 86_400_000
const days = (iso: string) => Math.round((Date.parse(`${iso}T12:00:00`) - Date.parse(`${today}T12:00:00`)) / DAY)
const when = (iso: string) => { const d = days(iso); return d === 0 ? t('Hoy') : d === 1 ? t('Mañana') : d > 1 && d <= 7 ? t('En {n} días', { n: d }) : shortDate(`${iso}T12:00:00`) }
const catOf = (id?: string) => TXN_CATEGORIES.find(c => c.id === id)

// --- Este mes ---
const s = computed(() => an.value?.summary)
const usual = computed(() => an.value?.base?.spending)
const left = computed(() => s.value ? s.value.income - s.value.spending : 0)
// How far into the month we are, to read the spending against: a tick on the bar.
const now = new Date()
const monthDone = now.getDate() / new Date(now.getFullYear(), now.getMonth() + 1, 0).getDate()
const spentShare = computed(() => s.value && usual.value ? Math.min(s.value.spending / usual.value, 1) : 0)
const ahead = computed(() => !!usual.value && !!s.value && s.value.spending > usual.value * monthDone * 1.1)

// --- Para revisar ---
type Review = { icon: string, tone: 'error' | 'warning' | 'info', text: string, action: string, to?: string | Record<string, unknown>, run?: () => void }
const daysLeft = (c: Connection) => c.validUntil ? Math.floor((Date.parse(c.validUntil) - Date.now()) / DAY) : Infinity
const recent = (y: number, m: number) => `${y}-${String(m).padStart(2, '0')}` >= shiftMonth(today.slice(0, 7), -3)
const review = computed<Review[]>(() => {
  const out: Review[] = []
  for (const c of acc.value.connections) {
    const bank = c.institution.name
    if (c.status === 'expired') out.push({ icon: 'i-lucide-key-round', tone: 'error', text: t('El permiso para leer {bank} ha caducado.', { bank }), action: t('Renovar'), to: '/cuentas' })
    else if (c.status === 'error') out.push({ icon: 'i-lucide-triangle-alert', tone: 'warning', text: t('No se pudo leer {bank}.', { bank }), action: t('Ver'), to: '/cuentas' })
    else if (daysLeft(c) <= 7) out.push({ icon: 'i-lucide-key-round', tone: 'warning', text: t('El permiso para leer {bank} caduca en {n} días.', { bank, n: Math.max(daysLeft(c), 0) }), action: t('Renovar'), to: '/cuentas' })
  }
  const toCheck = payslips.value.filter(p => p.status !== 'ok').length
  if (toCheck) out.push({ icon: 'i-lucide-receipt-text', tone: 'warning', text: t('{n} nóminas no cuadran: revisa sus conceptos.', { n: toCheck }), action: t('Ver'), to: '/nominas' })
  const a = an.value
  if (a?.uncategorised) out.push({ icon: 'i-lucide-tag', tone: 'info', text: t('{n} gastos sin categoría', { n: a.uncategorised }), action: t('Clasificar'), to: { path: '/movimientos', query: { category: '' } } })
  for (const m of a?.pay.matches ?? []) {
    if (!recent(m.year, m.month)) continue
    const p = period({ month: m.month, year: m.year })
    if (m.status === 'missing') out.push({ icon: 'i-lucide-search-x', tone: 'warning', text: t('No encuentro el ingreso de la nómina de {period}.', { period: p }), action: t('Ver'), to: '/analisis#pay' })
    if (m.status === 'diff') out.push({ icon: 'i-lucide-scale', tone: 'warning', text: t('La nómina de {period} no cuadra con lo que te ingresaron.', { period: p }), action: t('Ver'), to: '/analisis#pay' })
  }
  if (a?.pay.salaryLike.length) out.push({ icon: 'i-lucide-file-up', tone: 'info', text: t('Hay cobros que parecen nóminas sin su PDF: súbelas para cuadrarlas.'), action: t('Subir nóminas'), run: () => { uploading.value = true } })
  for (const r of a?.recurring ?? []) {
    if (r.change && r.change.to > r.change.from && days(r.last) >= -45) out.push({ icon: 'i-lucide-badge-alert', tone: 'warning', text: t('{payee} ha subido de {from} a {to}.', { payee: r.payee, from: fmtMoney(r.change.from), to: fmtMoney(r.change.to) }), action: t('Ver'), to: { path: '/movimientos', query: { q: r.payee } } })
  }
  return out
})
const TONE = { error: 'bg-error/10 text-error', warning: 'bg-warning/10 text-warning', info: 'bg-info/10 text-info' }

// --- Próximos pagos ---
const upcoming = computed(() => (an.value?.recurring ?? []).filter(r => days(r.next) >= 0 && days(r.next) <= 30).sort((x, y) => x.next.localeCompare(y.next)).slice(0, 5))
const monthly = computed(() => (an.value?.recurring ?? []).reduce((n, r) => n + r.monthly, 0))

// --- Movimientos y cuentas ---
const latest = computed(() => txns.value.items.slice(0, 6))
const nameOf = (id: string) => { const a = acc.value.accounts.find(x => x.id === id); return a ? shownName(a) : '' }
const inEur = (a: Account) => accountInEuros(a, acc.value.rates).eur
const topAccounts = computed(() => [...accounts.value].filter(a => a.inNetWorth).sort((x, y) => Math.abs(inEur(y)) - Math.abs(inEur(x))).slice(0, 6))
const balanceOf = (a: Account) => a.balance !== null && a.currency !== 'EUR' && !a.balances?.length
  ? fmtMoney(a.balance, a.currency)
  : `${a.currency === 'EUR' && !a.balances?.length ? '' : '≈ '}${fmtMoney(inEur(a))}`

// --- Sueldo y renta: the newest payslip and the newest year ---
const last = computed(() => [...payslips.value].sort(byPeriod).at(-1))
const year = computed(() => all.value.at(-1))
const kept = computed(() => year.value?.gross ? year.value.net / year.value.gross * 100 : 0)
const refund = computed(() => year.value?.estimate.refund ?? 0)

// --- Pregunta ---
const question = ref('')
const askIt = () => navigateTo({ path: '/asistente', query: question.value.trim() ? { q: question.value.trim() } : {} })
</script>

<template>
  <UDashboardPanel id="home">
    <template #header>
      <AppNavbar :title="t('Inicio')" :description="t('Cómo va tu dinero hoy')" :years="false" />
    </template>

    <template #body>
      <!-- Nothing yet: the three ways in. -->
      <section v-if="!hasAccounts && !hasPay" class="surface relative mx-auto w-full max-w-3xl overflow-hidden px-6 py-10 sm:px-10 sm:py-12">
        <div aria-hidden="true" class="pointer-events-none absolute -top-24 -right-24 size-72 rounded-full bg-primary/10 blur-3xl" />
        <div class="relative">
          <p class="eyebrow text-primary">
            {{ t('Bienvenido a FinBites') }}
          </p>
          <h2 class="display mt-2 text-[2rem] leading-[1.1] text-highlighted sm:text-[2.4rem]">
            {{ t('Todo tu dinero, en un sitio') }}
          </h2>
          <p class="mt-3 max-w-lg text-muted">
            {{ t('Tus cuentas, tus gastos, tus inversiones y tu sueldo, claros. Empieza por lo que tengas a mano:') }}
          </p>
          <ul class="mt-6 grid gap-3 sm:grid-cols-2">
            <li v-for="a in addItems" :key="a.label">
              <button type="button" class="pressable flex size-full items-start gap-3 rounded-xl bg-elevated/50 p-4 text-start ring ring-default hover:bg-elevated" @click="a.onSelect()">
                <span class="grid size-10 shrink-0 place-items-center rounded-xl bg-primary/10 text-primary">
                  <UIcon :name="a.icon" class="size-5" aria-hidden="true" />
                </span>
                <span class="min-w-0">
                  <span class="block font-medium text-highlighted">{{ a.label }}</span>
                  <span class="block text-sm text-muted">{{ a.description }}</span>
                </span>
              </button>
            </li>
          </ul>
          <p class="mt-5 flex items-center gap-1.5 text-xs text-muted">
            <UIcon name="i-lucide-shield-check" class="size-4 shrink-0 text-primary" />
            {{ t('FinBites solo lee: nunca mueve tu dinero.') }}
          </p>
        </div>
      </section>

      <div v-else class="grid shrink-0 gap-5 sm:gap-6 lg:grid-cols-3">
        <!-- Patrimonio -->
        <section v-if="hasAccounts" class="surface rise relative overflow-hidden p-5 sm:p-6" style="view-transition-name: card-networth; view-transition-class: card" aria-labelledby="nw-title">
          <div aria-hidden="true" class="pointer-events-none absolute -top-28 -left-16 size-64 rounded-full bg-primary/8 blur-3xl" />
          <div class="relative flex h-full flex-col">
            <h2 id="nw-title" class="text-sm font-medium text-muted">
              {{ t('Patrimonio') }}
            </h2>
            <p class="num display mt-1 text-[2.25rem] leading-none text-highlighted sm:text-[2.6rem]" :class="{ 'text-error': nw.total < 0 }">
              {{ fmtMoney(nw.total) }}
            </p>
            <dl class="mt-4 flex gap-6 text-sm">
              <div>
                <dt class="text-muted">
                  {{ t('Tienes') }}
                </dt>
                <dd class="num font-semibold text-success">
                  {{ fmtMoney(nw.assets) }}
                </dd>
              </div>
              <div>
                <dt class="text-muted">
                  {{ t('Debes') }}
                </dt>
                <dd class="num font-semibold" :class="nw.debts ? 'text-error' : 'text-highlighted'">
                  {{ fmtMoney(nw.debts) }}
                </dd>
              </div>
            </dl>
            <p v-if="nw.missing.length" class="mt-2 text-xs text-muted">
              {{ t('Sin cambio a euros para {list}: no suman.', { list: nw.missing.join(', ') }) }}
            </p>
            <UButton :to="'/cuentas'" :label="t('{n} cuentas', { n: accounts.length })" trailing-icon="i-lucide-chevron-right" color="neutral" variant="link" class="-ms-2.5 mt-auto self-start pt-4" />
          </div>
        </section>

        <!-- Este mes -->
        <section v-if="hasAccounts && s" class="surface rise p-5 sm:p-6 lg:col-span-2" style="--i: 1" aria-labelledby="month-title">
          <div class="flex items-start justify-between gap-3">
            <div>
              <h2 id="month-title" class="card-title">
                {{ t('Este mes') }}
              </h2>
              <p class="card-hint">
                {{ period({ month: now.getMonth() + 1, year: now.getFullYear() }) }}
              </p>
            </div>
            <UButton to="/analisis" :label="t('Ver análisis')" trailing-icon="i-lucide-chevron-right" color="neutral" variant="ghost" size="sm" class="-me-2 -mt-1" />
          </div>
          <dl class="mt-4 grid grid-cols-3 gap-3">
            <div>
              <dt class="flex items-center gap-1.5 text-xs text-muted sm:text-sm">
                <UIcon name="i-lucide-arrow-down-left" class="size-3.5 text-success" aria-hidden="true" />{{ t('Entradas') }}
              </dt>
              <dd class="num display mt-0.5 text-lg text-highlighted sm:text-2xl">
                {{ eur0(s.income / 100) }}
              </dd>
            </div>
            <div>
              <dt class="flex items-center gap-1.5 text-xs text-muted sm:text-sm">
                <UIcon name="i-lucide-arrow-up-right" class="size-3.5 text-toned" aria-hidden="true" />{{ t('Gastos') }}
              </dt>
              <dd class="num display mt-0.5 text-lg text-highlighted sm:text-2xl">
                {{ eur0(s.spending / 100) }}
              </dd>
            </div>
            <div>
              <dt class="flex items-center gap-1.5 text-xs text-muted sm:text-sm">
                <UIcon name="i-lucide-scale" class="size-3.5 text-toned" aria-hidden="true" />{{ t('Te queda') }}
              </dt>
              <dd class="num display mt-0.5 text-lg sm:text-2xl" :class="left < 0 ? 'text-error' : 'text-success'">
                {{ eur0(left / 100) }}
              </dd>
            </div>
          </dl>
          <!-- Spending against the usual month, with a tick where the month is. -->
          <div v-if="usual" class="mt-5">
            <div class="relative h-2.5 rounded-full bg-elevated" role="img" :aria-label="t('Llevas {spent} de unos {usual} al mes', { spent: eur0(s.spending / 100), usual: eur0(usual / 100) })">
              <div class="h-full rounded-full transition-[width] duration-500" :class="ahead ? 'bg-warning' : 'bg-primary'" :style="{ width: `${spentShare * 100}%` }" />
              <span class="absolute -top-1 h-4.5 w-0.5 rounded-full bg-highlighted/60" :style="{ left: `${monthDone * 100}%` }" aria-hidden="true" />
            </div>
            <p class="private mt-2 text-sm text-muted">
              <I18nText k="Llevas {spent} de unos {usual} al mes">
                <template #spent>
                  <span class="num font-medium text-highlighted">{{ eur0(s.spending / 100) }}</span>
                </template>
                <template #usual>
                  <span class="num">{{ eur0(usual / 100) }}</span>
                </template>
              </I18nText>
              <span v-if="ahead" class="text-warning"> · {{ t('vas más rápido que otros meses') }}</span>
            </p>
          </div>
          <p v-if="an?.pay.next" class="mt-3 flex items-center gap-1.5 text-sm text-muted">
            <UIcon name="i-lucide-calendar-clock" class="size-4 shrink-0" aria-hidden="true" />
            {{ t('Tu nómina debería llegar hacia el {date}', { date: shortDate(`${an.pay.next}T12:00:00`) }) }}
          </p>
        </section>

        <!-- Payslips but no accounts yet: where to add them. -->
        <section v-if="!hasAccounts" class="surface rise flex flex-col gap-4 p-5 sm:flex-row sm:items-center sm:p-6 lg:col-span-3">
          <span class="grid size-12 shrink-0 place-items-center rounded-2xl bg-primary/10 text-primary">
            <UIcon name="i-lucide-wallet" class="size-6" aria-hidden="true" />
          </span>
          <div class="min-w-0 flex-1">
            <h2 class="card-title">
              {{ t('Añade tus cuentas') }}
            </h2>
            <p class="card-hint text-sm">
              {{ t('Con tus movimientos, FinBites te enseña en qué se va cada mes, tus pagos periódicos y si tu nómina llega entera.') }}
            </p>
          </div>
          <div class="flex flex-wrap gap-2">
            <UButton v-if="acc.banking" :label="t('Conectar un banco')" icon="i-lucide-landmark" @click="add = 'bank'" />
            <UButton :label="t('Importar extracto')" icon="i-lucide-file-down" :color="acc.banking ? 'neutral' : 'primary'" :variant="acc.banking ? 'outline' : 'solid'" @click="add = 'import'" />
          </div>
        </section>

        <!-- Para revisar -->
        <section v-if="review.length" class="surface rise p-5 sm:p-6 lg:col-span-3" style="--i: 2" aria-labelledby="review-title">
          <h2 id="review-title" class="card-title flex items-center gap-2">
            {{ t('Para revisar') }}
            <UBadge :label="String(review.length)" color="warning" variant="subtle" size="sm" />
          </h2>
          <ul class="mt-3 divide-y divide-default">
            <li v-for="(r, i) in review" :key="i" class="flex items-center gap-3 py-2.5">
              <span class="grid size-8 shrink-0 place-items-center rounded-lg" :class="TONE[r.tone]">
                <UIcon :name="r.icon" class="size-4" aria-hidden="true" />
              </span>
              <span class="private min-w-0 flex-1 text-sm text-default">{{ r.text }}</span>
              <UButton :label="r.action" :to="r.to" size="sm" color="neutral" variant="outline" class="shrink-0" @click="r.run?.()" />
            </li>
          </ul>
        </section>

        <!-- Últimos movimientos -->
        <HomeCard v-if="hasAccounts && latest.length" :title="t('Últimos movimientos')" to="/movimientos" :more="t('Ver todos')" :class="upcoming.length ? 'lg:col-span-2' : 'lg:col-span-3'">
          <ul class="-mx-2">
            <li v-for="m in latest" :key="m.id">
              <NuxtLink :to="`/movimiento/${m.id}`" class="pressable flex items-center gap-3 rounded-lg px-2 py-2 hover:bg-elevated/50" :class="{ 'morph-on': morph === `txn:${m.id}` }">
                <PayeeAvatar :profile="profiles.of(payeeKey(m))" :icon="catOf(m.category)?.icon || (m.amount > 0 ? 'i-lucide-arrow-down-left' : 'i-lucide-arrow-up-right')" class="morph-avatar" />
                <span class="min-w-0 flex-1">
                  <span class="morph-title block truncate text-sm font-medium text-highlighted">{{ profiles.of(payeeKey(m))?.name || m.counterparty || m.description }}</span>
                  <span class="block truncate text-xs text-muted">{{ shortDate(`${m.bookingDate}T12:00:00`) }} · {{ t(catOf(m.category)?.label || 'Sin categoría') }} · {{ nameOf(m.account) }}</span>
                </span>
                <span class="morph-amount num shrink-0 text-sm font-semibold" :class="m.amount > 0 ? 'text-success' : 'text-highlighted'">{{ fmtMoney(m.amount, m.currency, true) }}</span>
              </NuxtLink>
            </li>
          </ul>
        </HomeCard>

        <!-- Próximos pagos: each to its payee's page; one the user added (no movements of its own) to Pagos periódicos. -->
        <HomeCard v-if="upcoming.length" :title="t('Próximos pagos')" :hint="t('{amount} al mes en pagos periódicos', { amount: fmtMoney(monthly) })" to="/periodicos" :more="t('Ver todos')" style="view-transition-name: card-upcoming; view-transition-class: card" :class="{ 'lg:col-span-3': !hasAccounts || !latest.length }">
          <ul class="-mx-2">
            <li v-for="r in upcoming" :key="r.key">
              <NuxtLink :to="r.key.startsWith('sub:') ? '/periodicos' : `/comercio/${encodeURIComponent(r.key)}`" class="pressable flex items-center gap-3 rounded-lg px-2 py-2 hover:bg-elevated/50" :class="{ 'morph-on': morph === `payee:${r.key}` }">
                <PayeeAvatar :profile="profiles.of(r.key)" :icon="catOf(r.category)?.icon || 'i-lucide-repeat'" class="morph-avatar" />
                <span class="min-w-0 flex-1">
                  <span class="morph-title block truncate text-sm font-medium text-highlighted">{{ profiles.of(r.key)?.name || r.payee }}</span>
                  <span class="block truncate text-xs" :class="days(r.next) <= 2 ? 'font-medium text-warning' : 'text-muted'">{{ when(r.next) }}</span>
                </span>
                <span class="num shrink-0 text-sm font-semibold text-highlighted">{{ fmtMoney(r.amount) }}</span>
              </NuxtLink>
            </li>
          </ul>
        </HomeCard>

        <!-- Cuentas -->
        <HomeCard v-if="hasAccounts" :title="t('Cuentas')" to="/cuentas" :more="t('Ver todas')" :class="{ 'lg:col-span-2': !year }">
          <ul class="-mx-2">
            <li v-for="a in topAccounts" :key="a.id">
              <NuxtLink :to="{ path: '/movimientos', query: { account: a.id } }" class="pressable flex items-center gap-3 rounded-lg px-2 py-2 hover:bg-elevated/50">
                <img v-if="a.institution?.logo" :src="a.institution.logo" alt="" class="size-9 shrink-0 rounded-xl bg-white object-contain p-1 ring ring-default">
                <span v-else class="grid size-9 shrink-0 place-items-center rounded-xl bg-elevated text-toned">
                  <UIcon :name="ACCOUNT_TYPES[a.type].icon" class="size-4" aria-hidden="true" />
                </span>
                <span class="min-w-0 flex-1">
                  <span class="block truncate text-sm font-medium text-highlighted">{{ shownName(a) }}</span>
                  <span class="block truncate text-xs text-muted">{{ a.institution?.name || t(ACCOUNT_TYPES[a.type].label) }}</span>
                </span>
                <span class="num shrink-0 text-sm font-semibold" :class="inEur(a) < 0 ? 'text-error' : 'text-highlighted'">{{ balanceOf(a) }}</span>
              </NuxtLink>
            </li>
          </ul>
        </HomeCard>

        <!-- Tu sueldo -->
        <HomeCard :title="t('Tu sueldo')" :to="last ? '/sueldo' : undefined" :more="t('Ver sueldo')" style="view-transition-name: card-pay; view-transition-class: card" :class="{ 'lg:col-span-2': !hasAccounts }">
          <template v-if="last && year">
            <p class="eyebrow">
              {{ t('Última nómina') }} · {{ period(last) }}
            </p>
            <p class="num display mt-1 text-3xl text-highlighted">
              {{ eur(last.net) }}
            </p>
            <p class="private mt-1 text-sm text-muted">
              <I18nText k="de {gross} brutos">
                <template #gross>
                  <span class="num">{{ eur(last.gross) }}</span>
                </template>
              </I18nText>
            </p>
            <div class="mt-4 border-t border-default pt-3 text-sm">
              <p class="private text-muted">
                <I18nText k="En {year}: {net} netos, te quedas el {pct}.">
                  <template #year>
                    {{ year.year }}
                  </template>
                  <template #net>
                    <span class="num font-medium text-highlighted">{{ eur0(year.net) }}</span>
                  </template>
                  <template #pct>
                    <span class="num font-medium text-success">{{ pct(kept) }}</span>
                  </template>
                </I18nText>
              </p>
            </div>
          </template>
          <div v-else class="flex flex-1 flex-col items-start gap-3">
            <p class="text-sm text-muted">
              {{ t('Sube tus nóminas y FinBites te enseña tu sueldo, tus impuestos y tu renta.') }}
            </p>
            <UButton :label="t('Subir nóminas')" icon="i-lucide-upload" @click="uploading = true" />
          </div>
        </HomeCard>

        <!-- Tu renta -->
        <HomeCard v-if="year" :title="t('Tu renta {year}', { year: year.year })" :hint="t('Estimada con tus nóminas')" to="/renta" :more="t('Ver renta')" style="view-transition-name: card-renta; view-transition-class: card">
          <p class="text-sm font-medium" :class="refund >= 0 ? 'text-success' : 'text-error'">
            {{ refund >= 0 ? t('A devolver') : t('A pagar') }}
          </p>
          <p class="num display mt-1 text-3xl" :class="refund >= 0 ? 'text-success' : 'text-error'">
            {{ eur(Math.abs(refund)) }}
          </p>
          <p class="mt-auto pt-3 text-xs text-muted">
            {{ t('Añade lo que no sale en tus nóminas para afinarla.') }}
          </p>
        </HomeCard>

        <!-- Pregunta a FinBites -->
        <form class="surface flex items-center gap-3 p-2 ps-4 lg:col-span-3" style="view-transition-name: ask; view-transition-class: card" @submit.prevent="askIt">
          <UIcon name="i-lucide-sparkles" class="size-5 shrink-0 text-primary" aria-hidden="true" />
          <label for="home-ask" class="sr-only">{{ t('Pregunta a FinBites') }}</label>
          <input id="home-ask" v-model="question" type="text" class="min-w-0 flex-1 bg-transparent py-2 text-sm text-highlighted outline-none placeholder:text-dimmed" :placeholder="t('¿Cuánto me devolverá la renta?')">
          <UButton type="submit" icon="i-lucide-arrow-up" :aria-label="t('Preguntar')" class="rounded-full" />
        </form>
      </div>
    </template>
  </UDashboardPanel>
</template>
