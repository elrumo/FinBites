<script setup lang="ts">
import { TXN_CATEGORIES, fmtMoney, shownName, type Txn, type TxnKind } from '../../shared/utils/money'

// Every movement of every account (but hidden ones), newest first, 100 at a time. The filters live in the URL, so a
// filtered list can be linked to (Cuentas opens it with ?account=) and survives a reload.
useHead({ title: 'Movimientos · FinBites' })
const route = useRoute()
const router = useRouter()
const toast = useToast()
const { t } = useI18n()
const { accounts, byId } = useAccounts()

const filters = computed<TxnFilters>(() => {
  const q = route.query
  const s = (k: string) => typeof q[k] === 'string' && q[k] ? q[k] as string : undefined
  return { account: s('account'), from: s('from'), to: s('to'), q: s('q'), dir: s('dir') as TxnFilters['dir'], status: s('status') as TxnFilters['status'], category: typeof q.category === 'string' ? q.category : undefined }
})
const setFilter = (patch: Partial<TxnFilters>) => router.replace({ query: Object.fromEntries(Object.entries({ ...filters.value, ...patch }).filter(([, v]) => v !== undefined && v !== null)) })
const search = ref(filters.value.q || '')
let typing: ReturnType<typeof setTimeout> | undefined
watch(search, (v) => { clearTimeout(typing); typing = setTimeout(() => setFilter({ q: v.trim() || undefined }), 300) })

const pages = ref(1)
watch(filters, () => { pages.value = 1; selected.value = new Set() })
const { data, status, refresh } = useFetch<TxnPage>('/api/transactions', { query: computed(() => ({ ...filters.value })), default: () => ({ items: [], total: 0, sums: {} }) })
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

// Grouped by day, as banks show them.
const days = computed(() => {
  const out: { day: string, list: Txn[] }[] = []
  for (const t of items.value) {
    if (out.at(-1)?.day !== t.bookingDate) out.push({ day: t.bookingDate, list: [] })
    out.at(-1)!.list.push(t)
  }
  return out
})
const dayLabel = (d: string) => new Date(`${d}T12:00:00`).toLocaleDateString('es-ES', { weekday: 'long', day: 'numeric', month: 'long', year: new Date().getFullYear() === Number(d.slice(0, 4)) ? undefined : 'numeric' })
const category = (id?: string) => TXN_CATEGORIES.find(c => c.id === id)
// Select items can't have '' as a value: '-' is "no category", '*' "any".
const categoryItems = [{ value: '-', label: 'Sin categoría', icon: 'i-lucide-circle-dashed' }, ...TXN_CATEGORIES.map(c => ({ value: c.id, label: c.label, icon: c.icon }))]
const KINDS: Record<TxnKind, string> = { payment: 'Pago o cobro', transfer: 'Transferencia propia', buy: 'Compra de valores', sell: 'Venta de valores', dividend: 'Dividendo', interest: 'Intereses', fee: 'Comisión', tax: 'Impuesto o retención' }
const kindItems = Object.entries(KINDS).map(([value, label]) => ({ value, label }))

const accountItems = computed(() => [{ value: '*', label: 'Todas las cuentas' }, ...accounts.value.map(a => ({ value: a.id, label: shownName(a) }))])
const dirItems = [{ value: '*', label: 'Todo' }, { value: 'in', label: 'Entradas' }, { value: 'out', label: 'Salidas' }]
const filtered = computed(() => Object.entries(filters.value).some(([, v]) => v !== undefined))

// Selecting several to change their category at once.
const selected = ref(new Set<string>())
const toggle = (id: string) => { const s = new Set(selected.value); if (!s.delete(id)) s.add(id); selected.value = s }
// `similar`: the category is also the rule for those payees, so their other movements change too (then the list reloads).
async function edit(ids: string[], patch: Record<string, unknown>, done?: string, similar = false) {
  try {
    const r = await $fetch<{ similar?: number }>('/api/transactions', { method: 'PUT', body: { ids, ...patch, similar } })
    for (const t of items.value) if (ids.includes(t.id)) Object.assign(t, patch, 'category' in patch && { categorySource: 'user' })
    if (r.similar) {
      toast.add({ title: t('{n} movimientos más con la misma categoría', { n: r.similar }), color: 'success', icon: 'i-lucide-wand-sparkles' })
      await refresh()
    } else if (done) toast.add({ title: done, color: 'success', icon: 'i-lucide-check' })
    return true
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
    return false
  }
}
async function categorise(id: string) {
  const ids = [...selected.value]
  const value = id === '-' ? '' : id
  if (await edit(ids, { category: value }, `${ids.length} movimientos en ${category(value)?.label || 'Sin categoría'}`)) selected.value = new Set()
}

// The open movement, in a sheet: its details and what the user may change.
const openId = ref<string | null>(null)
const current = computed(() => items.value.find(t => t.id === openId.value))
const draft = reactive({ category: '', note: '', tags: '', kind: 'payment' as TxnKind, similar: true })
watch(current, (t) => { if (t) Object.assign(draft, { category: t.category || '-', note: t.note, tags: t.tags.join(', '), kind: t.kind, similar: true }) })
async function saveCurrent() {
  const t = current.value!
  const patch: Record<string, unknown> = {}
  const cat = draft.category === '-' ? '' : draft.category
  if (cat !== (t.category || '')) patch.category = cat
  if (draft.note !== t.note) patch.note = draft.note
  const tags = draft.tags.split(',').map(s => s.trim()).filter(Boolean)
  if (tags.join(',') !== t.tags.join(',')) patch.tags = tags
  if (draft.kind !== t.kind) patch.kind = draft.kind
  if (!Object.keys(patch).length || await edit([t.id], patch, undefined, 'category' in patch && draft.similar)) openId.value = null
}

const exportUrl = (format: 'csv' | 'json') => `/api/transactions/export?${new URLSearchParams({ ...Object.fromEntries(Object.entries(filters.value).filter(([, v]) => v !== undefined)) as Record<string, string>, format })}`
</script>

<template>
  <UDashboardPanel id="transactions">
    <template #header>
      <AppNavbar title="Movimientos" description="Todo lo que entra y sale de tus cuentas." :years="false">
        <UDropdownMenu v-if="items.length" :items="[[{ label: 'CSV (Excel)', icon: 'i-lucide-sheet', href: exportUrl('csv'), external: true }, { label: 'JSON (copia completa)', icon: 'i-lucide-braces', href: exportUrl('json'), external: true }]]">
          <UButton icon="i-lucide-download" label="Exportar" color="neutral" variant="ghost" class="hit" :ui="{ label: 'max-sm:sr-only' }" />
        </UDropdownMenu>
      </AppNavbar>
    </template>

    <template #body>
      <NoData v-if="!accounts.length" />
      <template v-else>
        <div class="flex shrink-0 flex-wrap items-center gap-2">
          <UInput v-model="search" icon="i-lucide-search" placeholder="Buscar concepto, comercio, nota…" class="min-w-48 flex-1" aria-label="Buscar" />
          <USelect :model-value="filters.account || '*'" :items="accountItems" class="w-44" aria-label="Cuenta" @update:model-value="setFilter({ account: $event === '*' ? undefined : $event })" />
          <USelect :model-value="filters.dir || '*'" :items="dirItems" class="w-32" aria-label="Entradas o salidas" @update:model-value="setFilter({ dir: $event === '*' ? undefined : $event as TxnFilters['dir'] })" />
          <USelect :model-value="filters.category === undefined ? '*' : filters.category || '-'" :items="[{ value: '*', label: 'Todas las categorías' }, ...categoryItems]" class="w-48" aria-label="Categoría" @update:model-value="setFilter({ category: $event === '*' ? undefined : $event === '-' ? '' : $event })" />
          <UInput type="date" :model-value="filters.from" class="w-38" aria-label="Desde" @update:model-value="setFilter({ from: String($event) || undefined })" />
          <UInput type="date" :model-value="filters.to" class="w-38" aria-label="Hasta" @update:model-value="setFilter({ to: String($event) || undefined })" />
          <UCheckbox :model-value="filters.status === 'pending'" label="Pendientes" @update:model-value="setFilter({ status: $event ? 'pending' : undefined })" />
          <UButton v-if="filtered" label="Quitar filtros" icon="i-lucide-x" color="neutral" variant="ghost" size="sm" @click="search = ''; router.replace({ query: {} })" />
        </div>

        <dl class="grid shrink-0 grid-cols-3 gap-2 sm:gap-3">
          <div class="surface px-4 py-3">
            <dt class="text-xs text-muted">
              Entradas
            </dt>
            <dd class="num mt-0.5 text-lg font-semibold text-success">
              {{ approx(eur.in) }}
            </dd>
          </div>
          <div class="surface px-4 py-3">
            <dt class="text-xs text-muted">
              Salidas
            </dt>
            <dd class="num mt-0.5 text-lg font-semibold text-highlighted">
              {{ approx(eur.out) }}
            </dd>
          </div>
          <div class="surface px-4 py-3">
            <dt class="text-xs text-muted">
              Neto · {{ data.total }} mov.
            </dt>
            <dd class="num mt-0.5 text-lg font-semibold" :class="eur.in + eur.out < 0 ? 'text-error' : 'text-highlighted'">
              {{ approx(eur.in + eur.out, true) }}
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

        <div v-if="selected.size" class="sticky top-0 z-10 flex shrink-0 items-center gap-2 rounded-xl bg-primary/10 px-3 py-2 ring ring-primary/20 backdrop-blur">
          <span class="text-sm font-medium text-highlighted">{{ selected.size }} seleccionados</span>
          <UDropdownMenu :items="categoryItems.map(c => ({ label: c.label, icon: c.icon, onSelect: () => categorise(c.value) }))">
            <UButton label="Categoría" icon="i-lucide-tag" size="sm" />
          </UDropdownMenu>
          <UButton label="Quitar selección" color="neutral" variant="ghost" size="sm" class="ms-auto" @click="selected = new Set()" />
        </div>

        <p v-if="status === 'success' && !items.length" class="py-10 text-center text-sm text-muted">
          {{ filtered ? 'Ningún movimiento con estos filtros.' : 'Aún no hay movimientos: importa un extracto en Cuentas.' }}
        </p>
        <section v-for="d in days" :key="d.day" class="shrink-0 space-y-1.5">
          <h2 class="eyebrow px-1 first-letter:uppercase">
            {{ dayLabel(d.day) }}
          </h2>
          <ul class="surface divide-y divide-default overflow-hidden">
            <li v-for="t in d.list" :key="t.id" class="flex items-center gap-2 ps-3">
              <UCheckbox :model-value="selected.has(t.id)" :aria-label="`Seleccionar ${t.description}`" @update:model-value="toggle(t.id)" />
              <button type="button" class="pressable flex min-w-0 flex-1 items-center gap-3 py-2.5 pe-4 text-start active:bg-elevated/60" @click="openId = t.id">
                <span class="grid size-9 shrink-0 place-items-center rounded-xl bg-elevated text-toned">
                  <UIcon :name="category(t.category)?.icon || (t.amount > 0 ? 'i-lucide-arrow-down-left' : 'i-lucide-arrow-up-right')" class="size-4" />
                </span>
                <span class="min-w-0 flex-1">
                  <span class="flex items-center gap-1.5">
                    <span class="truncate font-medium text-highlighted">{{ t.counterparty || t.description }}</span>
                    <UBadge v-if="t.status === 'pending'" label="Pendiente" color="warning" variant="subtle" size="sm" />
                  </span>
                  <span class="block truncate text-xs text-muted">
                    {{ category(t.category)?.label || 'Sin categoría' }} · {{ byId.get(t.account) ? shownName(byId.get(t.account)!) : '' }}<template v-if="t.counterparty && t.description !== t.counterparty"> · {{ t.description }}</template>
                  </span>
                </span>
                <span class="num shrink-0 text-right font-semibold" :class="t.amount > 0 ? 'text-success' : 'text-highlighted'">
                  {{ fmtMoney(t.amount, t.currency, true) }}
                  <span v-if="t.currency !== 'EUR' && t.eur !== undefined" class="block text-xs font-normal text-muted">≈ {{ fmtMoney(t.eur, 'EUR', true) }}</span>
                </span>
              </button>
            </li>
          </ul>
        </section>
        <UButton v-if="items.length < data.total" :label="`Ver más (${data.total - items.length})`" color="neutral" variant="outline" :loading="loadingMore" class="self-center" @click="loadMore" />
      </template>

      <AppSheet :open="!!current" side :title="current ? current.counterparty || current.description : ''" width="sm:max-w-lg" @update:open="v => { if (!v) openId = null }">
        <template #body>
          <div v-if="current" class="space-y-5">
            <div>
              <p class="num display text-3xl" :class="current.amount > 0 ? 'text-success' : 'text-highlighted'">
                {{ fmtMoney(current.amount, current.currency, true) }}
              </p>
              <p v-if="current.original" class="num mt-1 text-sm text-muted">
                {{ fmtMoney(current.original.amount, current.original.currency, true) }} en origen
              </p>
              <p v-else-if="current.currency !== 'EUR' && current.eur !== undefined" class="num mt-1 text-sm text-muted">
                {{ t('≈ {amount} al cambio de ese día', { amount: fmtMoney(current.eur, 'EUR', true) }) }}
              </p>
            </div>
            <dl class="grid grid-cols-[7rem_1fr] gap-x-3 gap-y-2 text-sm">
              <dt class="text-muted">
                Fecha
              </dt>
              <dd>{{ dayLabel(current.bookingDate) }}<span v-if="current.valueDate && current.valueDate !== current.bookingDate" class="text-muted"> · valor {{ current.valueDate }}</span></dd>
              <dt class="text-muted">
                Cuenta
              </dt>
              <dd>{{ byId.get(current.account) ? shownName(byId.get(current.account)!) : '—' }}</dd>
              <dt class="text-muted">
                Concepto
              </dt>
              <dd class="break-words">
                {{ current.description }}
              </dd>
              <template v-if="current.isin">
                <dt class="text-muted">
                  Valor
                </dt>
                <dd class="num">
                  {{ current.isin }}<template v-if="current.quantity">
                    · {{ current.quantity }} títulos
                  </template>
                </dd>
              </template>
              <dt class="text-muted">
                Estado
              </dt>
              <dd>{{ current.status === 'pending' ? 'Pendiente' : 'Contabilizado' }}</dd>
            </dl>
            <UFormField label="Categoría">
              <USelect v-model="draft.category" :items="categoryItems" class="w-full" />
              <UCheckbox
                v-if="draft.category !== (current.category || '-')"
                v-model="draft.similar"
                :label="t('Hacer lo mismo con los demás movimientos de {payee}', { payee: current.counterparty || current.description })"
                :description="t('También con los que lleguen a partir de ahora.')"
                class="mt-3"
              />
            </UFormField>
            <UFormField label="Tipo">
              <USelect v-model="draft.kind" :items="kindItems" class="w-full" />
            </UFormField>
            <UFormField label="Nota">
              <UTextarea v-model="draft.note" :rows="2" autoresize class="w-full" />
            </UFormField>
            <UFormField label="Etiquetas" hint="Separadas por comas">
              <UInput v-model="draft.tags" placeholder="vacaciones, regalo" class="w-full" />
            </UFormField>
          </div>
        </template>
        <template #footer>
          <UButton label="Cancelar" color="neutral" variant="ghost" @click="openId = null" />
          <UButton label="Guardar" icon="i-lucide-check" @click="saveCurrent" />
        </template>
      </AppSheet>
    </template>
  </UDashboardPanel>
</template>
