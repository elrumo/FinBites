<script setup lang="ts">
import { fmtMoney, shownName, type Txn, type TxnEdit } from '../../shared/utils/money'
import { payeeKey, payeeOf } from '../../shared/utils/analysis'

// After the user files some movements: the others with the same payees, in any account, not filed that way yet (the
// save's `suggestions`: PUT /api/transactions with `suggest`). A toast offers them: «Ver» lists them to pick from,
// «Aplicar a todos» files them all. Filing all of them also makes it the rule for those payees' movements to come.
const emit = defineEmits<{ applied: [ids: string[], edit: TxnEdit] }>()
const { t, shortDate } = useI18n()
const toast = useToast()
const cats = useCategories()
const profiles = useProfiles()
const { byId } = useAccounts()

const open = ref(false)
const list = ref<Txn[]>([])
const edit = ref<TxnEdit>({})
const from = ref<string[]>([])
const picked = ref(new Set<string>())
const future = ref(true)
const busy = ref(false)
let shown: string | number | undefined

const nameOf = (x: Txn) => profiles.of(payeeKey(x))?.name || payeeOf(x)
const what = computed(() => [...edit.value.category ? [cats.label(edit.value.category)] : [], ...(edit.value.addSubcategories ?? []).map(cats.label)].join(', '))
const all = computed(() => picked.value.size === list.value.length)

/** Offers `items` an edit like the one `ids` just got: a main category and/or secondaries to add. */
function offer(items: Txn[] | undefined, e: TxnEdit, ids: string[]) {
  if (shown !== undefined) toast.remove(shown)
  shown = undefined
  // What to offer: a main category (not none) and secondaries added; not what was taken away.
  const offered: TxnEdit = { ...e.category && { category: e.category }, ...e.addSubcategories?.length && { addSubcategories: e.addSubcategories } }
  if (!items?.length || !Object.keys(offered).length) return
  list.value = items
  edit.value = offered
  from.value = ids
  picked.value = new Set(items.map(x => x.id))
  future.value = true
  shown = toast.add({
    title: t('{n} movimientos parecidos', { n: items.length }),
    description: t('De {payee}: ¿también en {what}?', { payee: nameOf(items[0]!), what: what.value }),
    icon: 'i-lucide-sparkles',
    duration: 15000,
    actions: [
      { label: t('Ver'), color: 'neutral', variant: 'outline', onClick: () => { open.value = true } },
      { label: t('Aplicar a todos'), onClick: () => { apply() } }
    ]
  }).id
}
defineExpose({ offer })

const toggle = (id: string) => { const s = new Set(picked.value); if (!s.delete(id)) s.add(id); picked.value = s }

// All of them, and the rule: the payees' movements to come get it too (`similar`, with the ones first filed for theirs).
async function apply() {
  const ids = list.value.filter(x => picked.value.has(x.id)).map(x => x.id)
  if (!ids.length || busy.value) return
  const rule = all.value && future.value && !!edit.value.category
  busy.value = true
  try {
    await $fetch('/api/transactions', { method: 'PUT', body: { ids: rule ? [...ids, ...from.value] : ids, ...edit.value, similar: rule } })
    toast.add({ title: t('{n} movimientos en {category}', { n: ids.length, category: what.value }), color: 'success', icon: 'i-lucide-check' })
    if (shown !== undefined) toast.remove(shown)
    open.value = false
    emit('applied', ids, edit.value)
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    busy.value = false
  }
}
</script>

<template>
  <AppSheet v-model:open="open" :title="t('Movimientos parecidos')" :description="t('Del mismo comercio o persona, en cualquier cuenta. Marca los que quieras pasar a {what}.', { what })" width="sm:max-w-xl">
    <template #body>
      <ul class="-my-1 divide-y divide-default">
        <li v-for="x in list" :key="x.id">
          <label class="flex cursor-pointer items-center gap-3 py-2.5 text-sm">
            <UCheckbox :model-value="picked.has(x.id)" @update:model-value="toggle(x.id)" />
            <span class="min-w-0 flex-1">
              <span class="block truncate font-medium text-highlighted">{{ nameOf(x) }}</span>
              <span class="block truncate text-xs text-muted">{{ shortDate(`${x.bookingDate}T12:00:00`) }} · {{ byId.get(x.account) ? shownName(byId.get(x.account)!) : '' }} · {{ cats.line(x) }}</span>
            </span>
            <span class="num shrink-0 font-medium" :class="x.amount > 0 ? 'text-success' : 'text-highlighted'">{{ fmtMoney(x.amount, x.currency, true) }}</span>
          </label>
        </li>
      </ul>
      <UCheckbox v-if="all && edit.category" v-model="future" :label="t('También con los que lleguen a partir de ahora.')" class="mt-4" />
    </template>
    <template #footer>
      <UButton :label="t('Cancelar')" color="neutral" variant="ghost" @click="open = false" />
      <UButton :label="t('Aplicar a {n}', { n: picked.size })" icon="i-lucide-check" :loading="busy" :disabled="!picked.size" @click="apply" />
    </template>
  </AppSheet>
</template>
