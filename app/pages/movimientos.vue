<script setup lang="ts">
import { applyTxnEdit, fmtMoney, shownName, type Txn, type TxnEdit } from '../../shared/utils/money'
import { payeeKey } from '../../shared/utils/analysis'

// Every movement of every account (but hidden ones), newest first, 100 at a time. The filters live in the URL, so a
// filtered list can be linked to (Cuentas opens it with ?account=) and survives a reload. Each opens its own page
// (movimiento/[id].vue), where it's edited.
const { t, lang, shortMonth } = useI18n()
useHead({ title: `${t('Movimientos')} · FinBites` })
const route = useRoute()
const router = useRouter()
const { accounts, byId } = useAccounts()

const filters = computed<TxnFilters>(() => {
  const q = route.query
  const s = (k: string) => typeof q[k] === 'string' && q[k] ? q[k] as string : undefined
  return { account: s('account'), from: s('from'), to: s('to'), q: s('q'), dir: s('dir') as TxnFilters['dir'], status: s('status') as TxnFilters['status'], category: typeof q.category === 'string' ? q.category : undefined, import: s('import') }
})
// Opened from Documentos: what one document brought (its name from the account's imports).
const fromDoc = computed(() => filters.value.import && (accounts.value.flatMap(a => a.imports ?? []).find(i => i.id === filters.value.import)?.fileName || t('un documento')))
const setFilter = (patch: Partial<TxnFilters>) => router.replace({ query: Object.fromEntries(Object.entries({ ...filters.value, ...patch }).filter(([, v]) => v !== undefined && v !== null)) })
const search = ref(filters.value.q || '')
let typing: ReturnType<typeof setTimeout> | undefined
watch(search, (v) => { clearTimeout(typing); typing = setTimeout(() => setFilter({ q: v.trim() || undefined }), 300) })

const pages = ref(1)
watch(filters, () => { pages.value = 1; selected.value = new Set() })
const { data, status } = await useFetch<TxnPage>('/api/transactions', { query: computed(() => ({ ...filters.value })), default: () => ({ items: [], total: 0, sums: {} }), deep: true })
// More pages, appended: the first page comes from useFetch (server-rendered), the rest as asked for.
const more = ref<Txn[]>([])
const loadingMore = ref(false)
watch(data, () => { more.value = []; pages.value = 1 })
async function loadMore() {
  loadingMore.value = true
  try {
    const next = await $fetch<TxnPage>('/api/transactions', { query: { ...filters.value, page: pages.value } })
    more.value = [...more.value, ...next.items]
    pages.value++
  } finally { loadingMore.value = false }
}
const items = computed(() => [...data.value.items, ...more.value])
const eur = computed(() => data.value.eur || { in: 0, out: 0, converted: [], missing: [] })
// "≈" when some of it is pounds or dollars at their day's rate.
const approx = (cents: number, signed = false) => `${eur.value.converted.length ? '≈ ' : ''}${fmtMoney(cents, 'EUR', signed)}`
// Money moved between the user's own accounts: not in, out or net above, but said apart (what left one or reached
// another: a card alone only receives its payments).
const moved = computed(() => data.value.moved?.count ? data.value.moved : undefined)

// Grouped by day, as banks show them.
const days = computed(() => {
  const out: { day: string, list: Txn[] }[] = []
  for (const t of items.value) {
    if (out.at(-1)?.day !== t.bookingDate) out.push({ day: t.bookingDate, list: [] })
    out.at(-1)!.list.push(t)
  }
  return out
})
// "martes, 16 dic" (and the year when it isn't this one), with the app's own day and month names.
const WEEKDAYS = ['Domingo', 'Lunes', 'Martes', 'Miércoles', 'Jueves', 'Viernes', 'Sábado']
const dayLabel = (d: string) => {
  const date = new Date(`${d}T12:00:00`)
  const year = date.getFullYear() === new Date().getFullYear() ? '' : ` ${date.getFullYear()}`
  const s = `${t(WEEKDAYS[date.getDay()]!)}, ${date.getDate()} ${shortMonth(date.getMonth() + 1)}${year}`
  return lang.value === 'en' ? s : s.toLowerCase()
}
// The app's categories and the user's own; '-' is "no category", '*' "any".
const { find: category, line: categoryLine, items: categoryItems } = useCategories()
const profiles = useProfiles()
const morph = useMorph()

// Also every credit card together, or every bank account (what's paid by debit card is there), when there are several.
const groups = computed(() => [
  { label: t('Tarjetas de crédito'), ids: accounts.value.filter(a => a.type === 'card').map(a => a.id) },
  { label: t('Cuentas bancarias'), ids: accounts.value.filter(a => a.type === 'checking' || a.type === 'savings').map(a => a.id) }
].filter(g => g.ids.length > 1).map(g => ({ value: g.ids.join(','), label: g.label })))
const accountItems = computed(() => [{ value: '*', label: t('Todas las cuentas') }, ...groups.value, ...accounts.value.map(a => ({ value: a.id, label: shownName(a) }))])
const dirItems = [{ value: '*', label: t('Todo') }, { value: 'in', label: t('Entradas') }, { value: 'out', label: t('Salidas') }]
const filtered = computed(() => Object.entries(filters.value).some(([, v]) => v !== undefined))

// Selecting several to change their categories at once (TxnBulkBar); what it and its suggestions change shows here.
const selected = ref(new Set<string>())
const toggle = (id: string) => { const s = new Set(selected.value); if (!s.delete(id)) s.add(id); selected.value = s }
const chosen = computed(() => items.value.filter(m => selected.value.has(m.id)))
const allChosen = computed(() => chosen.value.length === items.value.length ? true : chosen.value.length ? 'indeterminate' as const : false)
const changed = (ids: string[], edit: TxnEdit) => { for (const m of items.value) if (ids.includes(m.id)) applyTxnEdit(m, edit) }

const exportUrl = (format: 'csv' | 'json') => `/api/transactions/export?${new URLSearchParams({ ...Object.fromEntries(Object.entries(filters.value).filter(([, v]) => v !== undefined)) as Record<string, string>, format })}`
</script>

<template>
  <UDashboardPanel id="transactions">
    <template #header>
      <AppNavbar :title="t('Movimientos')" :description="t('Todo lo que entra y sale de tus cuentas.')" :years="false">
        <UDropdownMenu v-if="items.length" :items="[[{ label: t('CSV (Excel)'), icon: 'i-lucide-sheet', href: exportUrl('csv'), external: true }, { label: t('JSON (copia completa)'), icon: 'i-lucide-braces', href: exportUrl('json'), external: true }]]">
          <UButton icon="i-lucide-download" :label="t('Exportar')" color="neutral" variant="ghost" class="hit" :ui="{ label: 'max-sm:sr-only' }" />
        </UDropdownMenu>
      </AppNavbar>
    </template>

    <template #body>
      <NoData v-if="!accounts.length" />
      <template v-else>
        <div class="flex shrink-0 flex-wrap items-center gap-2">
          <UInput v-model="search" icon="i-lucide-search" :placeholder="t('Buscar concepto, comercio, nota…')" class="min-w-48 flex-1" :aria-label="t('Buscar')" />
          <USelect :model-value="filters.account || '*'" :items="accountItems" class="w-44" :aria-label="t('Cuenta')" @update:model-value="setFilter({ account: $event === '*' ? undefined : $event })" />
          <USelect :model-value="filters.dir || '*'" :items="dirItems" class="w-32" :aria-label="t('Entradas o salidas')" @update:model-value="setFilter({ dir: $event === '*' ? undefined : $event as TxnFilters['dir'] })" />
          <USelect :model-value="filters.category === undefined ? '*' : filters.category || '-'" :items="[{ value: '*', label: t('Todas las categorías') }, ...categoryItems]" class="w-48" :aria-label="t('Categoría')" @update:model-value="setFilter({ category: $event === '*' ? undefined : $event === '-' ? '' : $event })" />
          <UInput type="date" :model-value="filters.from" class="w-38" :aria-label="t('Desde')" @update:model-value="setFilter({ from: String($event) || undefined })" />
          <UInput type="date" :model-value="filters.to" class="w-38" :aria-label="t('Hasta')" @update:model-value="setFilter({ to: String($event) || undefined })" />
          <UCheckbox :model-value="filters.status === 'pending'" :label="t('Pendientes')" @update:model-value="setFilter({ status: $event ? 'pending' : undefined })" />
          <UBadge v-if="fromDoc" color="neutral" variant="subtle" size="lg" class="max-w-full gap-1.5">
            <UIcon name="i-lucide-file-text" class="size-4 shrink-0" aria-hidden="true" />
            <span class="truncate">{{ t('De «{name}»', { name: fromDoc }) }}</span>
            <UButton icon="i-lucide-x" color="neutral" variant="link" size="xs" class="-me-1 p-0" :aria-label="t('Quitar filtro')" @click="setFilter({ import: undefined })" />
          </UBadge>
          <UButton v-if="filtered" :label="t('Quitar filtros')" icon="i-lucide-x" color="neutral" variant="ghost" size="sm" @click="search = ''; router.replace({ query: {} })" />
        </div>

        <dl class="grid shrink-0 gap-2 sm:gap-3" :class="moved ? 'grid-cols-2 sm:grid-cols-4' : 'grid-cols-3'">
          <div class="surface px-4 py-3">
            <dt class="text-xs text-muted">
              {{ t('Entradas') }}
            </dt>
            <dd class="num mt-0.5 text-lg font-semibold text-success">
              {{ approx(eur.in) }}
            </dd>
          </div>
          <div class="surface px-4 py-3">
            <dt class="text-xs text-muted">
              {{ t('Salidas') }}
            </dt>
            <dd class="num mt-0.5 text-lg font-semibold text-highlighted">
              {{ approx(eur.out) }}
            </dd>
          </div>
          <div class="surface px-4 py-3">
            <dt class="text-xs text-muted">
              {{ t('Neto · {n} mov.', { n: data.total }) }}
            </dt>
            <dd class="num mt-0.5 text-lg font-semibold" :class="eur.in + eur.out < 0 ? 'text-error' : 'text-highlighted'">
              {{ approx(eur.in + eur.out, true) }}
            </dd>
          </div>
          <div v-if="moved" class="surface px-4 py-3">
            <dt class="text-xs text-muted">
              {{ t('Entre tus cuentas · {n} mov.', { n: moved.count }) }}
            </dt>
            <dd class="num mt-0.5 text-lg font-semibold text-muted">
              {{ moved.converted.length ? '≈ ' : '' }}{{ fmtMoney(Math.max(moved.in, -moved.out)) }}
            </dd>
          </div>
        </dl>
        <p v-if="eur.converted.length || eur.missing.length" class="-mt-2 shrink-0 text-xs text-muted">
          <template v-if="eur.converted.length">
            {{ t('En euros: lo que está en {list}, al cambio del día de cada movimiento.', { list: eur.converted.join(', ') }) }}
          </template>
          <template v-if="eur.missing.length">
            {{ t('Lo que está en {list} no suma aquí: no hay cambio a euros.', { list: eur.missing.join(', ') }) }}
          </template>
        </p>

        <BackwardsImports />
        <TxnBulkBar :txns="chosen" @changed="changed" @clear="selected = new Set()" />
        <UCheckbox v-if="items.length > 1" :model-value="allChosen" :label="t('Seleccionar todo')" class="shrink-0 ps-3" @update:model-value="selected = new Set($event === true ? items.map(m => m.id) : [])" />

        <p v-if="status === 'success' && !items.length" class="py-10 text-center text-sm text-muted">
          {{ filtered ? t('Ningún movimiento con estos filtros.') : t('Aún no hay movimientos: importa un extracto en Cuentas.') }}
        </p>
        <section v-for="d in days" :key="d.day" class="shrink-0 space-y-1.5">
          <h2 class="eyebrow px-1 first-letter:uppercase">
            {{ dayLabel(d.day) }}
          </h2>
          <ul class="surface divide-y divide-default overflow-hidden">
            <li v-for="m in d.list" :key="m.id" class="flex items-center gap-2 ps-3">
              <UCheckbox :model-value="selected.has(m.id)" :aria-label="t('Seleccionar {name}', { name: m.description })" @update:model-value="toggle(m.id)" />
              <NuxtLink :to="`/movimiento/${m.id}`" class="pressable flex min-w-0 flex-1 items-center gap-3 py-2.5 pe-4 text-start hover:bg-elevated/40 active:bg-elevated/60" :class="{ 'morph-on': morph === `txn:${m.id}` }">
                <PayeeAvatar :profile="profiles.of(payeeKey(m))" :icon="category(m.category)?.icon || (m.amount > 0 ? 'i-lucide-arrow-down-left' : 'i-lucide-arrow-up-right')" class="morph-avatar" />
                <span class="min-w-0 flex-1">
                  <span class="flex items-center gap-1.5">
                    <span class="morph-title truncate font-medium text-highlighted">{{ profiles.of(payeeKey(m))?.name || m.counterparty || m.description }}</span>
                    <UBadge v-if="m.status === 'pending'" :label="t('Pendiente')" color="warning" variant="subtle" size="sm" />
                  </span>
                  <span class="block truncate text-xs text-muted">
                    {{ categoryLine(m) }} · {{ byId.get(m.account) ? shownName(byId.get(m.account)!) : '' }}<template v-if="m.counterparty && m.description !== m.counterparty"> · {{ m.description }}</template>
                  </span>
                </span>
                <span class="num shrink-0 text-right font-semibold" :class="m.amount > 0 ? 'text-success' : 'text-highlighted'">
                  <span class="morph-amount">{{ fmtMoney(m.amount, m.currency, true) }}</span>
                  <span v-if="m.currency !== 'EUR' && m.eur !== undefined" class="block text-xs font-normal text-muted">≈ {{ fmtMoney(m.eur, 'EUR', true) }}</span>
                </span>
              </NuxtLink>
            </li>
          </ul>
        </section>
        <UButton v-if="items.length < data.total" :label="t('Ver más ({n})', { n: data.total - items.length })" color="neutral" variant="outline" :loading="loadingMore" class="self-center" @click="loadMore" />
      </template>

    </template>
  </UDashboardPanel>
</template>
