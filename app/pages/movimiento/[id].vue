<script setup lang="ts">
import { applyTxnEdit, fmtMoney, KIND_LABELS, shownName, type FieldSource, type Txn, type TxnEdit, type TxnKind } from '../../../shared/utils/money'
import { payeeKey, payeeOf, type PayeeHistory } from '../../../shared/utils/analysis'
import { originOf } from '../../../shared/utils/documents'

// One movement: its details, what the user may change (categories, kind, note, tags: saved as they change), the other
// side when it's money moving between their accounts, and everything with its payee (PayeeDetail), from every account.
// GET /api/transactions/:id.
type Movement = { txn: Txn, pair: Txn | null, payee: PayeeHistory, txns: Txn[] }
const { t, lang, shortMonth, shortDate, dateLocale } = useI18n()
const route = useRoute()
const router = useRouter()
const toast = useToast()
const { byId } = useAccounts()
const cats = useCategories()

// Deep: an edit shows by changing the movement in place (applyTxnEdit), without reading it again.
const { data, status, error, refresh } = await useFetch<Movement>(() => `/api/transactions/${encodeURIComponent(String(route.params.id))}`, { deep: true })
const m = computed(() => data.value?.txn)
const profiles = useProfiles()
const profile = computed(() => m.value ? profiles.of(payeeKey(m.value)) : undefined)
const payee = computed(() => profile.value?.name || (m.value ? payeeOf(m.value) : ''))
const editingPayee = ref(false)
useHead({ title: () => `${payee.value || t('Movimiento')} · FinBites` })
// Back where the user came from (Movimientos, Análisis, another movement), or to Movimientos when opened on its own.
const back = () => import.meta.client && window.history.state?.back ? router.back() : navigateTo('/movimientos')

const accountName = (id?: string) => id && byId.value.get(id) ? shownName(byId.value.get(id)!) : '—'
// How it got here: a bank's sync, or a document (Documentos), with the document's file and all it brought.
const origin = computed(() => m.value && originOf(m.value, byId.value.get(m.value.account)))
const fromDoc = computed(() => {
  const o = origin.value
  if (o?.via !== 'import' || !o.import || !m.value) return undefined
  const kind = o.broker ? 'broker' : 'statement'
  return {
    ...o.import,
    file: o.import.stored?.length ? `/api/documents/${kind}/${encodeURIComponent(o.import.id!)}/file` : undefined,
    moves: { path: '/movimientos', query: { account: m.value.account, import: o.import.id } }
  }
})
// "martes, 16 dic 2026", with the app's own day and month names.
const WEEKDAYS = ['Domingo', 'Lunes', 'Martes', 'Miércoles', 'Jueves', 'Viernes', 'Sábado']
const dayLabel = (d: string) => {
  const date = new Date(`${d}T12:00:00`)
  const s = `${t(WEEKDAYS[date.getDay()]!)}, ${date.getDate()} ${shortMonth(date.getMonth() + 1)} ${date.getFullYear()}`
  return lang.value === 'en' ? s : s.toLowerCase()
}
// "13:45", in Madrid like its day: only a provider that says when (Trade Republic) gives the time.
const timeLabel = (iso: string) => new Date(iso).toLocaleTimeString(dateLocale, { hour: '2-digit', minute: '2-digit', timeZone: 'Europe/Madrid' })
const kindItems = Object.entries(KIND_LABELS).map(([value, label]) => ({ value, label: t(label) }))
// How it got its category.
const SOURCES: Record<FieldSource, string> = { user: t('Lo elegiste tú'), rule: t('Por una regla'), ai: t('Por la IA'), provider: t('Por tu banco') }
const how = computed(() => m.value?.category && m.value.categorySource ? SOURCES[m.value.categorySource] : undefined)

// The editor. «Nueva categoría…» ('+') opens its form; the picker keeps what it had until one is made. A secondary
// category is picked from the same list, or made by typing its name.
const draft = reactive({ category: '-', subcategories: [] as string[], note: '', tags: '', kind: 'payment' as TxnKind })
watch(m, (x) => { if (x) Object.assign(draft, { category: x.category || '-', subcategories: cats.secondary(x), note: x.note, tags: x.tags.join(', '), kind: x.kind }) }, { immediate: true })
const creating = ref(false)
const pick = computed({ get: () => draft.category, set: (v: string) => { if (v === '+') creating.value = true; else draft.category = v } })
const pickItems = computed(() => [cats.items.value, [{ value: '+', label: t('Nueva categoría…'), icon: 'i-lucide-plus' }]])
const secondaryItems = computed(() => cats.all.value.filter(c => c.id !== draft.category).map(c => ({ value: c.id, label: c.label, icon: c.icon })))
async function addSecondary(name: string) {
  const c = await cats.create(name).catch((e) => { toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' }) })
  if (c && !draft.subcategories.includes(c.id)) draft.subcategories = [...draft.subcategories, c.id]
}
const patch = computed(() => {
  const x = m.value
  const out: TxnEdit = {}
  if (!x) return out
  const cat = draft.category === '-' ? '' : draft.category
  if (cat !== (x.category || '')) out.category = cat
  const subs = draft.subcategories.filter(s => s !== cat)
  if (subs.join(',') !== cats.secondary(x).join(',')) out.subcategories = subs
  if (draft.note !== x.note) out.note = draft.note
  const tags = draft.tags.split(',').map(s => s.trim()).filter(Boolean)
  if (tags.join(',') !== x.tags.join(',')) out.tags = tags
  if (draft.kind !== x.kind) out.kind = draft.kind
  return out
})

// Saved on its own a moment after the last change (typing too), one save at a time, and at once when leaving. Then
// SimilarSuggest offers the payee's other movements not filed this way.
const similar = useTemplateRef('similar')
const saving = ref(false)
const saved = ref(false)
let timer: ReturnType<typeof setTimeout> | undefined
watch(patch, (p) => { clearTimeout(timer); if (Object.keys(p).length) timer = setTimeout(save, 700) })
const flush = () => { clearTimeout(timer); if (Object.keys(patch.value).length) save() }
onBeforeRouteUpdate(flush)
onBeforeUnmount(flush)
// Read again after a change elsewhere on the page (the payee's list, a suggestion), with this one's own saved first.
async function reload() {
  clearTimeout(timer)
  while (saving.value) await new Promise(r => setTimeout(r, 100))
  if (Object.keys(patch.value).length) await save()
  await refresh()
}
async function save() {
  const x = m.value
  const p = patch.value
  if (!x || !Object.keys(p).length) return
  if (saving.value) { timer = setTimeout(save, 300); return }
  const before = cats.secondary(x)
  const added = p.subcategories?.filter(s => !before.includes(s)) ?? []
  saving.value = true
  saved.value = false
  try {
    const r = await $fetch<{ suggestions?: Txn[] }>('/api/transactions', { method: 'PUT', body: { ids: [x.id], ...p, suggest: !!p.category || added.length > 0 } })
    // Shown as saved without reading it again (what was typed meanwhile stays): here and in the payee's list.
    for (const o of [x, ...data.value?.txns.filter(o => o.id === x.id) ?? []]) applyTxnEdit(o, p)
    saved.value = true
    similar.value?.offer(r.suggestions, { category: p.category, addSubcategories: p.subcategories }, [x.id])
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    saving.value = false
  }
}
</script>

<template>
  <UDashboardPanel id="transaction">
    <template #header>
      <AppNavbar :title="payee || t('Movimiento')" :years="false">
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
      <section v-else-if="error || !data || !m" class="surface mx-auto max-w-xl px-6 py-10 text-center">
        <UIcon name="i-lucide-search-x" class="size-8 text-muted" />
        <p class="mt-3 text-sm text-muted">
          {{ errorText(error, t('No se encuentra este movimiento.')) }}
        </p>
        <UButton :label="t('Movimientos')" to="/movimientos" icon="i-lucide-arrow-left-right" class="mt-5" />
      </section>
      <div v-else class="grid items-start gap-5 sm:gap-6 lg:grid-cols-[minmax(0,1fr)_minmax(0,1.35fr)]">
        <div class="space-y-5 sm:space-y-6">
          <UCard class="morph-on">
            <button type="button" class="pressable -m-1 mb-3 flex max-w-full items-center gap-3 rounded-xl p-1 text-start hover:bg-elevated/50" :aria-label="t('Cambiar el nombre, el logo o el contacto de {payee}', { payee })" @click="editingPayee = true">
              <PayeeAvatar :profile="profile" :icon="cats.find(m.category)?.icon || 'i-lucide-store'" class="morph-avatar" />
              <span class="min-w-0">
                <span class="morph-title block truncate font-semibold text-highlighted">{{ payee }}</span>
                <span v-if="payee !== payeeOf(m)" class="block truncate text-xs text-muted">{{ payeeOf(m) }}</span>
              </span>
              <UIcon name="i-lucide-pencil" class="size-3.5 shrink-0 text-dimmed" aria-hidden="true" />
            </button>
            <p class="morph-amount num display w-fit text-3xl" :class="m.amount > 0 ? 'text-success' : 'text-highlighted'">
              {{ fmtMoney(m.amount, m.currency, true) }}
            </p>
            <p v-if="m.original" class="num mt-1 text-sm text-muted">
              {{ t('{amount} en origen', { amount: fmtMoney(m.original.amount, m.original.currency, true) }) }}
            </p>
            <p class="mt-3 flex flex-wrap items-center gap-1.5 text-sm">
              <UBadge :label="cats.label(m.category)" :icon="cats.find(m.category)?.icon || 'i-lucide-circle-dashed'" color="neutral" variant="subtle" />
              <UBadge v-for="s in cats.secondary(m)" :key="s" :label="cats.label(s)" :icon="cats.find(s)?.icon" color="neutral" variant="outline" />
              <span v-if="how" class="text-xs text-muted">{{ how }}</span>
              <UBadge v-if="m.status === 'pending'" :label="t('Pendiente')" color="warning" variant="subtle" />
            </p>
            <dl class="mt-5 grid grid-cols-[7rem_1fr] gap-x-3 gap-y-2 text-sm">
              <dt class="text-muted">
                {{ t('Fecha') }}
              </dt>
              <dd>{{ dayLabel(m.bookingDate) }}<span v-if="m.bookedAt"> · {{ timeLabel(m.bookedAt) }}</span><span v-if="m.valueDate && m.valueDate !== m.bookingDate" class="text-muted"> · {{ t('valor {date}', { date: m.valueDate }) }}</span></dd>
              <dt class="text-muted">
                {{ t('Cuenta') }}
              </dt>
              <dd>{{ accountName(m.account) }}</dd>
              <dt class="text-muted">
                {{ t('Concepto|movimiento') }}
              </dt>
              <dd class="break-words">
                {{ m.description }}
              </dd>
              <template v-if="m.counterparty && m.counterparty !== m.description">
                <dt class="text-muted">
                  {{ t('Comercio o persona') }}
                </dt>
                <dd class="break-words">
                  {{ m.counterparty }}
                </dd>
              </template>
              <template v-if="m.isin">
                <dt class="text-muted">
                  {{ t('Valor|bolsa') }}
                </dt>
                <dd class="num">
                  {{ m.isin }}<template v-if="m.quantity">
                    · {{ t('{n} títulos', { n: m.quantity }) }}
                  </template>
                </dd>
              </template>
              <dt class="text-muted">
                {{ t('Estado') }}
              </dt>
              <dd>{{ m.status === 'pending' ? t('Pendiente') : t('Contabilizado') }}</dd>
              <template v-if="origin">
                <dt class="text-muted">
                  {{ t('Origen') }}
                </dt>
                <dd v-if="origin.via === 'bank'">
                  {{ origin.institution ? t('La conexión con {bank}', { bank: origin.institution }) : t('La conexión con tu banco') }}
                </dd>
                <dd v-else-if="fromDoc" class="min-w-0">
                  <span class="break-words">{{ fromDoc.broker ? t('Los PDF de tu bróker') : t('Un extracto importado') }} · {{ shortDate(fromDoc.at) }}</span>
                  <span class="mt-1 flex flex-wrap gap-x-3 gap-y-1">
                    <ULink v-if="fromDoc.file" :to="fromDoc.file" target="_blank" external class="inline-flex max-w-full items-center gap-1 text-primary">
                      <UIcon name="i-lucide-file-search" class="size-3.5 shrink-0" aria-hidden="true" /><span class="truncate">{{ fromDoc.fileName }}</span>
                    </ULink>
                    <span v-else class="truncate text-muted">{{ fromDoc.fileName }}</span>
                    <ULink :to="fromDoc.moves" class="text-primary">{{ t('Todo lo que trajo') }}</ULink>
                    <ULink to="/documentos" class="text-primary">{{ t('Documentos') }}</ULink>
                  </span>
                </dd>
                <dd v-else>
                  {{ m.importId ? t('Un documento que ya eliminaste') : t('Los PDF de tu bróker') }}
                </dd>
              </template>
            </dl>
            <NuxtLink v-if="data.pair" :to="`/movimiento/${data.pair.id}`" class="pressable mt-5 flex items-center gap-3 rounded-xl bg-elevated/60 px-4 py-3 text-sm hover:bg-elevated">
              <UIcon name="i-lucide-arrow-left-right" class="size-4 shrink-0 text-muted" aria-hidden="true" />
              <span class="min-w-0 flex-1">
                <span class="block font-medium text-highlighted">{{ data.pair.amount > 0 ? t('Llegó a {account}', { account: accountName(data.pair.account) }) : t('Salió de {account}', { account: accountName(data.pair.account) }) }}</span>
                <span class="block text-xs text-muted">{{ t('Dinero entre tus cuentas: no es gasto ni ingreso.') }} · {{ dayLabel(data.pair.bookingDate) }}</span>
              </span>
              <span class="num shrink-0 font-medium" :class="data.pair.amount > 0 ? 'text-success' : 'text-highlighted'">{{ fmtMoney(data.pair.amount, data.pair.currency, true) }}</span>
              <UIcon name="i-lucide-chevron-right" class="size-4 shrink-0 text-dimmed" aria-hidden="true" />
            </NuxtLink>
          </UCard>

          <UCard>
            <template #header>
              <div class="flex items-center justify-between gap-3">
                <h2 class="card-title">
                  {{ t('Clasificar') }}
                </h2>
                <span class="flex items-center gap-1 text-xs text-muted" role="status">
                  <template v-if="saving">
                    <UIcon name="i-lucide-loader-circle" class="size-3.5 animate-spin" aria-hidden="true" />{{ t('Guardando…') }}
                  </template>
                  <template v-else-if="saved">
                    <UIcon name="i-lucide-check" class="size-3.5" aria-hidden="true" />{{ t('Guardado') }}
                  </template>
                </span>
              </div>
            </template>
            <form class="space-y-4" @submit.prevent="save">
              <UFormField :label="t('Categoría')">
                <USelect v-model="pick" :items="pickItems" class="w-full" />
              </UFormField>
              <UFormField :label="t('Categorías secundarias')" :hint="t('Además de la principal')">
                <USelectMenu v-model="draft.subcategories" :items="secondaryItems" value-key="value" multiple create-item :placeholder="t('Ninguna')" class="w-full" @create="addSecondary" />
              </UFormField>
              <UFormField :label="t('Tipo')">
                <USelect v-model="draft.kind" :items="kindItems" class="w-full" />
              </UFormField>
              <UFormField :label="t('Nota')">
                <UTextarea v-model="draft.note" :rows="2" autoresize class="w-full" />
              </UFormField>
              <UFormField :label="t('Etiquetas')" :hint="t('Separadas por comas')">
                <UInput v-model="draft.tags" :placeholder="t('vacaciones, regalo')" class="w-full" />
              </UFormField>
            </form>
          </UCard>
        </div>

        <UCard>
          <template #header>
            <div class="flex items-start justify-between gap-3">
              <div class="min-w-0">
                <h2 class="card-title truncate">
                  {{ t('Con {payee}', { payee }) }}
                </h2>
                <p class="card-hint">
                  {{ t('Todo lo que has pagado y recibido, y lo que viene.') }}
                </p>
              </div>
              <UButton :label="t('Ver todo')" :to="`/comercio/${encodeURIComponent(data.payee.key)}`" trailing-icon="i-lucide-chevron-right" color="neutral" variant="ghost" size="sm" class="shrink-0" />
            </div>
          </template>
          <PayeeDetail :payee="data.payee" :txns="data.txns" :current="m.id" :limit="8" @changed="reload" />
          <UButton
            v-if="data.payee.count > 8"
            :label="t('Ver los {n} movimientos', { n: data.payee.count })"
            :to="`/comercio/${encodeURIComponent(data.payee.key)}`"
            color="neutral"
            variant="outline"
            size="sm"
            class="mt-3"
          />
        </UCard>
      </div>

      <NewCategory v-model:open="creating" @created="draft.category = $event" />
      <SimilarSuggest ref="similar" @applied="reload" />
      <PayeeProfileEditor v-if="m" v-model:open="editingPayee" :payee-key="payeeKey(m)" :bank="payeeOf(m)" :usual="data?.payee?.category" @saved="refresh()" />
    </template>
  </UDashboardPanel>
</template>
