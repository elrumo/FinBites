<script setup lang="ts">
import { applyTxnEdit, type Txn, type TxnEdit } from '../../shared/utils/money'

// Changing the selected movements at once (Movimientos, a payee's list): their main category, a secondary one added to
// all or taken from all (ticked when all have it), or a new one made on the spot. Then it offers their payees' other
// movements (SimilarSuggest). `changed`: what changed, for the page to show the rest of it. «Más»: file them as money
// between the user's own accounts, or turn their sign round (a card's statement read backwards); «Eliminar», after a
// confirm. Those two change sums and pairs, so the page reads everything again.
const props = defineProps<{ txns: Txn[] }>()
defineOptions({ inheritAttrs: false })
const emit = defineEmits<{ changed: [ids: string[], edit: TxnEdit], clear: [] }>()
const { t } = useI18n()
const toast = useToast()
const cats = useCategories()
const similar = useTemplateRef('similar')
const creating = ref(false)
const creatingSecondary = ref(false)
const route = useRoute()
const confirming = ref(false)
const busy = ref(false)

const newItem = (secondary: boolean) => ({ label: t('Nueva categoría…'), icon: 'i-lucide-plus', onSelect: () => { creatingSecondary.value = secondary; creating.value = true } })
const mainItems = computed(() => [cats.items.value.map(c => ({ label: c.label, icon: c.icon, onSelect: () => run({ category: c.value === '-' ? '' : c.value }) })), [newItem(false)]])
const secondaryItems = computed(() => [cats.all.value.map((c) => {
  const on = props.txns.every(x => x.subcategories?.includes(c.id))
  return { label: c.label, icon: c.icon, type: 'checkbox' as const, checked: on, onUpdateChecked: () => run(on ? { removeSubcategories: [c.id] } : { addSubcategories: [c.id] }) }
}), [newItem(true)]])

async function run(edit: TxnEdit) {
  const ids = props.txns.map(x => x.id)
  const name = cats.label(edit.category ?? edit.addSubcategories?.[0] ?? edit.removeSubcategories?.[0])
  try {
    const r = await $fetch<{ suggestions?: Txn[] }>('/api/transactions', { method: 'PUT', body: { ids, ...edit, suggest: !edit.removeSubcategories } })
    for (const x of props.txns) applyTxnEdit(x, edit)
    toast.add({
      title: edit.removeSubcategories ? t('{n} movimientos ya no están en {category}', { n: ids.length, category: name }) : edit.addSubcategories ? t('{n} movimientos también en {category}', { n: ids.length, category: name }) : t('{n} movimientos en {category}', { n: ids.length, category: name }),
      color: 'success',
      icon: 'i-lucide-check'
    })
    emit('changed', ids, edit)
    similar.value?.offer(r.suggestions, edit, ids)
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  }
}

/** transactions/flip or transactions/delete on the selection, 500 at a time (the most the server takes at once). */
async function each(action: 'flip' | 'delete') {
  const ids = props.txns.map(x => x.id)
  busy.value = true
  try {
    for (let i = 0; i < ids.length; i += 500) await $fetch(`/api/transactions/${action}`, { method: 'POST', body: { ids: ids.slice(i, i + 500) } })
    toast.add({ title: action === 'flip' ? t('{n} movimientos con el signo cambiado', { n: ids.length }) : t('{n} movimientos eliminados', { n: ids.length }), color: 'success', icon: 'i-lucide-check' })
    confirming.value = false
    emit('clear')
    // The movement whose page this is went with them.
    if (action === 'delete' && route.path.startsWith('/movimiento/') && ids.includes(String(route.params.id))) await navigateTo('/movimientos')
    else await refreshNuxtData()
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    busy.value = false
  }
}
const moreItems = computed(() => [[
  { label: t('Entre mis cuentas'), description: t('No cuenta como gasto ni como ingreso'), icon: 'i-lucide-arrow-left-right', onSelect: () => run({ category: 'transferencias' }) },
  { label: t('Cambiar el signo'), description: t('Lo que sale pasa a entrar, y al revés'), icon: 'i-lucide-arrow-up-down', onSelect: () => each('flip') }
]])
</script>

<template>
  <div v-if="txns.length" v-bind="$attrs" class="sticky top-0 z-10 flex shrink-0 flex-wrap items-center gap-2 rounded-xl bg-primary/10 px-3 py-2 ring ring-primary/20 backdrop-blur">
    <span class="text-sm font-medium text-highlighted">{{ t('{n} seleccionados', { n: txns.length }) }}</span>
    <UDropdownMenu :items="mainItems">
      <UButton :label="t('Categoría')" icon="i-lucide-tag" size="sm" />
    </UDropdownMenu>
    <UDropdownMenu :items="secondaryItems">
      <UButton :label="t('Secundarias')" icon="i-lucide-tags" color="neutral" variant="outline" size="sm" />
    </UDropdownMenu>
    <UDropdownMenu :items="moreItems">
      <UButton :label="t('Más')" icon="i-lucide-ellipsis" color="neutral" variant="outline" size="sm" :loading="busy && !confirming" />
    </UDropdownMenu>
    <UPopover v-model:open="confirming">
      <UButton :label="t('Eliminar')" icon="i-lucide-trash-2" color="error" variant="ghost" size="sm" />
      <template #content>
        <div class="max-w-72 space-y-3 p-3">
          <p class="text-sm text-highlighted">
            {{ t('¿Eliminar {n} movimientos? Ni el banco ni otra importación los volverán a traer.', { n: txns.length }) }}
          </p>
          <div class="flex justify-end gap-2">
            <UButton :label="t('Cancelar')" size="sm" color="neutral" variant="ghost" @click="confirming = false" />
            <UButton :label="t('Eliminar')" size="sm" color="error" :loading="busy" @click="each('delete')" />
          </div>
        </div>
      </template>
    </UPopover>
    <UButton :label="t('Quitar selección')" color="neutral" variant="ghost" size="sm" class="ms-auto" @click="emit('clear')" />
  </div>
  <!-- Mounted with nothing selected too: a suggestion outlives the selection. -->
  <NewCategory v-model:open="creating" @created="run(creatingSecondary ? { addSubcategories: [$event] } : { category: $event })" />
  <SimilarSuggest ref="similar" @applied="(ids, edit) => emit('changed', ids, edit)" />
</template>
