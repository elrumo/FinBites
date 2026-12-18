<script setup lang="ts">
import { ACCOUNT_TYPES, fmtMoney, shownName, type Txn } from '../../shared/utils/money'
import { merchantKey, payeeOf, shiftMonth, type Every, type Recurring, type RecurringRule } from '../../shared/utils/analysis'
import { logoUrl } from '../../shared/utils/profiles'
import { reminded, type Reminders } from '../../shared/utils/reminders'

// Pagos periódicos: those found by their rhythm, those the user marked and those they added by hand (a subscription,
// PUT /api/recurring/own), what they cost, the next 90 days', month by month and year by year (GET /api/recurring); and
// a calendar where any payment of a day can be marked as recurring, a found one taken out (PUT /api/recurring), or a
// new one added; and their reminders, by notification in the app and by email (RecurringReminders).
type View = {
  items: Recurring[], monthly: number, upcoming: { date: string, key: string, payee: string, amount: number }[]
  months: { month: string, total: number, count: number }[], years: { year: string, total: number, count: number }[]
  past: { date: string, key: string, payee: string, amount: number, id?: string }[], rules: Record<string, RecurringRule>
  reminders: Reminders & { canEmail: boolean }
}
const { t, month: monthName, shortMonth, shortDate } = useI18n()
const toast = useToast()
const cats = useCategories()
const profiles = useProfiles()
const morph = useMorph()
const NuxtLink = resolveComponent('NuxtLink')
useHead({ title: () => `${t('Pagos periódicos')} · FinBites` })

const { data, status, error } = await useFetch<View>('/api/recurring')
const money = (c: number) => fmtMoney(c)
const whole = (v: number) => v.toLocaleString('es-ES', { style: 'currency', currency: 'EUR', maximumFractionDigits: 0 })
const EVERY: Record<Every, string> = { week: t('Semanal'), month: t('Mensual'), quarter: t('Trimestral'), year: t('Anual') }
const today = new Date().toISOString().slice(0, 10)
const days = (d: string) => Math.round((Date.parse(`${d}T12:00:00Z`) - Date.parse(`${today}T12:00:00Z`)) / 86_400_000)
const when = (d: string) => { const n = days(d); return n === 0 ? t('Hoy') : n === 1 ? t('Mañana') : n > 1 && n <= 7 ? t('En {n} días', { n }) : shortDate(`${d}T12:00:00`) }

const view = ref<'list' | 'calendar'>('list')
const VIEWS = [{ label: t('Lista'), value: 'list', icon: 'i-lucide-list' }, { label: t('Calendario'), value: 'calendar', icon: 'i-lucide-calendar' }]
const all = ref(false)
const by = ref<'month' | 'year'>('month')
const BY = [{ label: t('Meses'), value: 'month' }, { label: t('Años'), value: 'year' }]
const chart = computed(() => by.value === 'year'
  ? (data.value?.years ?? []).map(y => ({ x: y.year, total: y.total / 100 }))
  : (data.value?.months ?? []).map(m => ({ x: `${shortMonth(Number(m.month.slice(5, 7)))} ${m.month.slice(2, 4)}`, total: m.total / 100 })))

// The user's say on one payee: how often, not recurring (null), or as found ('auto').
const saving = ref(false)
async function mark(key: string, every: Every | null | 'auto') {
  saving.value = true
  try {
    data.value = await $fetch<View>('/api/recurring', { method: 'PUT', body: { key, every } })
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    saving.value = false
  }
}
const everyOf = computed(() => new Map((data.value?.items ?? []).map(r => [r.key, r.every])))

// What leaves each account a month (each one's `account`: its last charge's, or the one said for one added by hand),
// most first, those with none last.
const { byId } = useAccounts()
const byAccount = computed(() => {
  const sums = new Map<string, { id: string, monthly: number, count: number }>()
  for (const r of data.value?.items ?? []) {
    const id = r.account && byId.value.has(r.account) ? r.account : ''
    const s = sums.get(id) ?? sums.set(id, { id, monthly: 0, count: 0 }).get(id)!
    s.monthly += r.monthly
    s.count++
  }
  return [...sums.values()].sort((a, b) => Number(!a.id) - Number(!b.id) || b.monthly - a.monthly)
})
const topAccount = computed(() => Math.max(1, ...byAccount.value.map(s => s.monthly)))

// Reminders: their settings, and one payment on or off from its menu while they're on.
const reminding = ref(false)
const remindersOn = computed(() => !!data.value && (data.value.reminders.app || data.value.reminders.email))
async function remind(key: string, on: boolean) {
  saving.value = true
  try {
    data.value = await $fetch<View>('/api/recurring/reminders', { method: 'PUT', body: { key, on } })
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    saving.value = false
  }
}

// The ones the user added (`sub:` keys): no movements, so their editor instead of a payee's page.
const own = (key: string) => key.startsWith('sub:')
const editing = ref(false)
const edited = ref<Recurring>()
const startOn = ref<string>()
const edit = (key: string) => { edited.value = data.value?.items.find(r => r.key === key); startOn.value = undefined; editing.value = true }
const add = (start?: string) => { edited.value = undefined; startOn.value = start; editing.value = true }
const nameOf = (key: string, payee: string) => profiles.of(key)?.name || payee
// Its logo: the payee's profile, or the website the user gave one they added.
const avatar = (r: Recurring) => profiles.of(r.key) ?? (r.domain ? { key: r.key, name: r.payee, kind: 'business' as const, source: 'user' as const, domain: r.domain, logo: profiles.data.value.logoKey ? logoUrl(r.domain, profiles.data.value.logoKey) : undefined } : undefined)
const menu = (key: string) => [
  (Object.keys(EVERY) as Every[]).map(e => ({ label: EVERY[e], icon: everyOf.value.get(key) === e ? 'i-lucide-check' : undefined, onSelect: () => mark(key, e) })),
  [
    ...(everyOf.value.has(key) ? [{ label: t('No es un pago periódico'), icon: 'i-lucide-x', color: 'error' as const, onSelect: () => mark(key, null) }] : []),
    ...(data.value?.rules && key in data.value.rules ? [{ label: t('Como lo detecta la app'), icon: 'i-lucide-undo-2', onSelect: () => mark(key, 'auto') }] : [])
  ],
  remindersOn.value && everyOf.value.has(key)
    ? [{ label: t('Avisarme'), icon: 'i-lucide-bell', type: 'checkbox' as const, checked: reminded(data.value!.reminders, key), onUpdateChecked: (on: boolean) => remind(key, on) }]
    : []
].filter(g => g.length)

// The calendar: a month's days, a dot where a recurring payment went out or is due; a day lists both and what else
// went out, each of which can be marked.
const month = ref(today.slice(0, 7))
const day = ref(today)
watch(month, (m) => { if (!day.value.startsWith(m)) day.value = `${m}-01` })
const grid = computed(() => {
  const [y, m] = month.value.split('-').map(Number) as [number, number]
  const n = new Date(Date.UTC(y, m, 0)).getUTCDate()
  const lead = (new Date(Date.UTC(y, m - 1, 1)).getUTCDay() + 6) % 7 // Monday first
  return [...Array.from({ length: lead }, () => ''), ...Array.from({ length: n }, (_, i) => `${month.value}-${String(i + 1).padStart(2, '0')}`)]
})
const WEEKDAYS = ['Lunes', 'Martes', 'Miércoles', 'Jueves', 'Viernes', 'Sábado', 'Domingo']
const due = computed(() => (data.value?.upcoming ?? []).reduce((m, u) => m.set(u.date, [...(m.get(u.date) ?? []), u]), new Map<string, View['upcoming']>()))
const went = computed(() => new Set((data.value?.past ?? []).map(p => p.date)))
const ownPaid = computed(() => (data.value?.past ?? []).filter(p => p.date === day.value && own(p.key)))
const { data: dayTxns, status: dayStatus } = useFetch<{ items: Txn[] }>('/api/transactions', { query: computed(() => ({ from: day.value, to: day.value, dir: 'out' })), default: () => ({ items: [] }) })
const dayTitle = computed(() => {
  const d = new Date(`${day.value}T12:00:00`)
  return `${t(['Domingo', ...WEEKDAYS.slice(0, 6)][d.getDay()]!)}, ${d.getDate()} ${shortMonth(d.getMonth() + 1)}`
})
</script>

<template>
  <UDashboardPanel id="recurring">
    <template #header>
      <AppNavbar :title="t('Pagos periódicos')" :description="t('Suscripciones, recibos y cuotas: los que encuentra la app y los que marcas tú.')" :years="false">
        <UTabs v-model="view" :items="VIEWS" :content="false" size="sm" :aria-label="t('Vista')" :ui="{ label: 'max-sm:sr-only' }" />
        <UButton :icon="remindersOn ? 'i-lucide-bell-ring' : 'i-lucide-bell'" :label="t('Avisos de pagos')" color="neutral" variant="soft" class="hit" :ui="{ label: 'max-sm:sr-only' }" :disabled="!data" @click="reminding = true" />
        <UButton icon="i-lucide-plus" :label="t('Añadir')" class="hit" :ui="{ label: 'max-sm:sr-only' }" @click="add()" />
      </AppNavbar>
    </template>

    <template #body>
      <div v-if="status === 'pending' && !data" class="grid place-items-center py-20">
        <UIcon name="i-lucide-loader-circle" class="size-6 animate-spin text-muted" />
      </div>
      <section v-else-if="error || !data" class="surface mx-auto max-w-xl px-6 py-10 text-center">
        <UIcon name="i-lucide-circle-alert" class="size-8 text-muted" />
        <p class="mt-3 text-sm text-muted">
          {{ errorText(error) }}
        </p>
      </section>

      <div v-else-if="view === 'list'" class="mx-auto grid w-full max-w-5xl gap-4 lg:grid-cols-2">
        <div class="grid grid-cols-2 gap-3 lg:col-span-2">
          <StatCard :label="t('Al mes')" icon="i-lucide-repeat" :value="money(data.monthly)" :hint="t('{n} pagos periódicos', { n: data.items.length })" />
          <StatCard :label="t('Al año')" icon="i-lucide-calendar-range" :value="whole(data.monthly * 12 / 100)" :hint="t('Si siguen igual')" />
        </div>

        <UCard style="view-transition-name: card-upcoming; view-transition-class: card">
          <template #header>
            <h2 class="card-title">
              {{ t('Próximos pagos') }}
            </h2>
            <p class="card-hint">
              {{ t('Los próximos 90 días') }}
            </p>
          </template>
          <p v-if="!data.upcoming.length" class="py-6 text-center text-sm text-muted">
            {{ t('Nada a la vista.') }}
          </p>
          <ul>
            <li v-for="(u, i) in all ? data.upcoming : data.upcoming.slice(0, 8)" :key="`${u.key}${u.date}${i}`">
              <component :is="own(u.key) ? 'button' : NuxtLink" v-bind="own(u.key) ? { type: 'button', onClick: () => edit(u.key) } : { to: `/comercio/${encodeURIComponent(u.key)}` }" class="row-line pressable hover:bg-elevated/50 -mx-2 w-[calc(100%+1rem)] rounded-lg px-2 text-start">
                <span class="min-w-0">
                  <span class="block truncate">{{ nameOf(u.key, u.payee) }}</span>
                  <span class="block text-xs text-muted">{{ when(u.date) }}</span>
                </span>
                <span class="num shrink-0 font-medium text-highlighted">{{ money(u.amount) }}</span>
              </component>
            </li>
          </ul>
          <UButton v-if="data.upcoming.length > 8" :label="all ? t('Ver menos') : t('Ver los {n} siguientes', { n: data.upcoming.length - 8 })" variant="link" size="sm" class="mt-1 px-0" @click="all = !all" />
        </UCard>

        <UCard>
          <template #header>
            <div class="flex items-start justify-between gap-2">
              <div>
                <h2 class="card-title">
                  {{ t('Lo que te cuestan') }}
                </h2>
                <p class="card-hint">
                  {{ by === 'year' ? t('Año a año') : t('Mes a mes') }}
                </p>
              </div>
              <UTabs v-model="by" :items="BY" :content="false" size="xs" :aria-label="t('Periodo')" />
            </div>
          </template>
          <UChart :key="by" type="bar" :data="chart" index="x" :categories="[{ key: 'total', label: t('Pagos periódicos'), color: 'var(--chart-2)' }]" :legend="false" :format="whole" :height="220" :aria-label="t('Lo que te cuestan')" />
        </UCard>

        <UCard v-if="byAccount.some(s => s.id)" class="lg:col-span-2">
          <template #header>
            <h2 class="card-title">
              {{ t('Por cuenta') }}
            </h2>
            <p class="card-hint">
              {{ t('Lo que sale de cada una al mes') }}
            </p>
          </template>
          <ul>
            <li v-for="s in byAccount" :key="s.id">
              <component :is="s.id ? NuxtLink : 'div'" v-bind="s.id ? { to: `/movimientos?account=${s.id}` } : {}" class="-mx-2 flex items-center gap-3 rounded-lg px-2 py-2" :class="{ 'pressable hover:bg-elevated/50': s.id }">
                <span class="grid size-9 shrink-0 place-items-center rounded-lg bg-elevated">
                  <UIcon :name="s.id ? ACCOUNT_TYPES[byId.get(s.id)!.type].icon : 'i-lucide-circle-help'" class="size-4" :class="s.id ? 'text-primary' : 'text-muted'" />
                </span>
                <span class="min-w-0 flex-1">
                  <span class="flex items-baseline justify-between gap-2">
                    <span class="truncate">{{ s.id ? shownName(byId.get(s.id)!) : t('Sin cuenta') }}</span>
                    <span class="num shrink-0 font-medium text-highlighted">{{ money(s.monthly) }}</span>
                  </span>
                  <span class="mt-1.5 block h-1.5 overflow-hidden rounded-full bg-elevated">
                    <span class="block h-full rounded-full" :class="s.id ? 'bg-primary' : 'bg-accented'" :style="{ width: `${s.monthly / topAccount * 100}%` }" />
                  </span>
                  <span class="mt-1 block text-xs text-muted">{{ t('{n} pagos', { n: s.count }) }}</span>
                </span>
              </component>
            </li>
          </ul>
        </UCard>

        <UCard class="lg:col-span-2">
          <template #header>
            <h2 class="card-title">
              {{ t('Todos') }}
            </h2>
            <p class="card-hint">
              {{ t('Cambia cada uno con su menú; marca otros desde el calendario.') }}
            </p>
          </template>
          <p v-if="!data.items.length" class="py-6 text-center text-sm text-muted">
            {{ t('Aún no hay pagos periódicos: márcalos desde el calendario o añade uno con +.') }}
          </p>
          <ul>
            <li v-for="r in data.items" :key="r.key" class="flex items-center gap-1">
              <component :is="own(r.key) ? 'button' : NuxtLink" v-bind="own(r.key) ? { type: 'button', onClick: () => edit(r.key) } : { to: `/comercio/${encodeURIComponent(r.key)}` }" class="row-line pressable hover:bg-elevated/50 -ms-2 min-w-0 flex-1 rounded-lg px-2 text-start" :class="{ 'morph-on': morph === `payee:${r.key}` }">
                <span class="flex min-w-0 items-center gap-2.5">
                  <PayeeAvatar :profile="avatar(r)" :icon="cats.find(r.category)?.icon || 'i-lucide-repeat'" class="morph-avatar" />
                  <span class="min-w-0">
                    <span class="morph-title block truncate">{{ nameOf(r.key, r.payee) }}</span>
                    <span class="block text-xs text-muted">
                      {{ EVERY[r.every] }} · {{ t('próximo hacia el {date}', { date: shortDate(`${r.next}T12:00:00`) }) }}
                      <UBadge v-if="r.source === 'user'" :label="t('Lo marcaste tú')" variant="subtle" size="sm" class="ms-1" />
                      <UBadge v-else-if="r.source === 'manual'" :label="t('Lo añadiste tú')" variant="subtle" size="sm" class="ms-1" />
                    </span>
                  </span>
                </span>
                <span class="shrink-0 text-end">
                  <span class="num block font-medium text-highlighted">{{ money(r.amount) }}</span>
                  <span v-if="r.every !== 'month'" class="num block text-xs text-muted">{{ t('{amount} al mes', { amount: money(r.monthly) }) }}</span>
                  <UBadge v-if="r.change" :label="`${r.change.to > r.change.from ? '+' : '−'}${money(Math.abs(r.change.to - r.change.from))}`" :color="r.change.to > r.change.from ? 'warning' : 'success'" variant="subtle" size="sm" />
                </span>
              </component>
              <UButton v-if="own(r.key)" icon="i-lucide-pencil" color="neutral" variant="ghost" size="sm" :aria-label="t('Cambiar {payee}', { payee: r.payee })" @click="edit(r.key)" />
              <UDropdownMenu v-else :items="menu(r.key)">
                <UButton icon="i-lucide-ellipsis" color="neutral" variant="ghost" size="sm" :loading="saving" :aria-label="t('Cambiar {payee}', { payee: r.payee })" />
              </UDropdownMenu>
            </li>
          </ul>
        </UCard>
      </div>

      <div v-else class="mx-auto grid w-full max-w-5xl items-start gap-4 lg:grid-cols-[1.2fr_1fr]">
        <UCard>
          <div class="mb-3 flex items-center justify-between">
            <UButton icon="i-lucide-chevron-left" color="neutral" variant="ghost" :aria-label="t('Mes anterior')" @click="month = shiftMonth(month, -1)" />
            <h2 class="card-title">
              {{ monthName(Number(month.slice(5, 7))) }} {{ month.slice(0, 4) }}
            </h2>
            <UButton icon="i-lucide-chevron-right" color="neutral" variant="ghost" :aria-label="t('Mes siguiente')" @click="month = shiftMonth(month, 1)" />
          </div>
          <div class="grid grid-cols-7 gap-1 text-center">
            <span v-for="w in WEEKDAYS" :key="w" class="pb-1 text-xs font-medium text-muted">{{ t(w).slice(0, 2) }}</span>
            <template v-for="(d, i) in grid" :key="d || `x${i}`">
              <span v-if="!d" />
              <button
                v-else
                type="button"
                class="flex h-11 flex-col items-center justify-center gap-1 rounded-lg text-sm transition-colors"
                :class="d === day ? 'bg-primary text-inverted' : d === today ? 'font-bold text-primary hover:bg-elevated' : 'hover:bg-elevated'"
                :aria-label="shortDate(`${d}T12:00:00`)"
                :aria-pressed="d === day"
                @click="day = d"
              >
                {{ Number(d.slice(8)) }}
                <span class="size-1.5 rounded-full" :class="due.has(d) || went.has(d) ? (d === day ? 'bg-white' : 'bg-primary') : 'bg-transparent'" />
              </button>
            </template>
          </div>
        </UCard>

        <UCard>
          <template #header>
            <h2 class="card-title">
              {{ dayTitle }}
            </h2>
            <p class="card-hint">
              {{ t('Marca como periódico un pago que se repite.') }}
            </p>
          </template>
          <ul>
            <li v-for="(u, i) in [...(due.get(day) ?? []), ...ownPaid]" :key="`due${i}`">
              <component :is="own(u.key) ? 'button' : NuxtLink" v-bind="own(u.key) ? { type: 'button', onClick: () => edit(u.key) } : { to: `/comercio/${encodeURIComponent(u.key)}` }" class="row-line pressable hover:bg-elevated/50 -mx-2 w-[calc(100%+1rem)] rounded-lg px-2 text-start">
                <span class="min-w-0">
                  <span class="block truncate">{{ nameOf(u.key, u.payee) }}</span>
                  <span class="block text-xs text-muted">{{ i < (due.get(day)?.length ?? 0) ? t('Previsto') : t('Pagado') }} · {{ EVERY[everyOf.get(u.key) ?? 'month'] }}</span>
                </span>
                <span class="num shrink-0 font-medium text-highlighted">{{ money(u.amount) }}</span>
              </component>
            </li>
            <li v-for="x in dayTxns.items" :key="x.id" class="flex items-center gap-1">
              <NuxtLink :to="`/movimiento/${x.id}`" class="row-line pressable hover:bg-elevated/50 -ms-2 min-w-0 flex-1 rounded-lg px-2">
                <span class="min-w-0">
                  <span class="block truncate">{{ payeeOf(x) }}</span>
                  <span class="block text-xs text-muted">{{ cats.label(x.category) }}</span>
                </span>
                <span class="num shrink-0 font-medium text-highlighted">{{ fmtMoney(x.amount, x.currency) }}</span>
              </NuxtLink>
              <UDropdownMenu v-if="merchantKey(x)" :items="menu(merchantKey(x))">
                <UButton
                  :icon="everyOf.has(merchantKey(x)) ? 'i-lucide-repeat-2' : 'i-lucide-repeat'"
                  :color="everyOf.has(merchantKey(x)) ? 'primary' : 'neutral'"
                  :variant="everyOf.has(merchantKey(x)) ? 'soft' : 'ghost'"
                  size="sm"
                  :loading="saving"
                  :label="everyOf.has(merchantKey(x)) ? EVERY[everyOf.get(merchantKey(x))!] : undefined"
                  :aria-label="t('Marcar como periódico')"
                />
              </UDropdownMenu>
            </li>
          </ul>
          <p v-if="dayStatus !== 'pending' && !dayTxns.items.length && !due.get(day) && !ownPaid.length" class="py-6 text-center text-sm text-muted">
            {{ t('Ningún pago este día.') }}
          </p>
          <UButton :label="t('Añadir un pago periódico este día')" icon="i-lucide-circle-plus" variant="link" size="sm" class="mt-1 px-0" @click="add(day)" />
        </UCard>
      </div>
      <SubscriptionEditor v-model:open="editing" :item="edited" :start="startOn" @saved="data = $event" />
      <RecurringReminders v-if="data" v-model:open="reminding" :reminders="data.reminders" :items="data.items" :name-of="nameOf" @saved="data = $event" />
    </template>
  </UDashboardPanel>
</template>
