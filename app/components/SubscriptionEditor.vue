<script setup lang="ts">
import { cleanDomain, logoUrl } from '../../shared/utils/profiles'
import { ACCOUNT_TYPES, shownName } from '../../shared/utils/money'
import type { Every, Recurring } from '../../shared/utils/analysis'

// A recurring payment the user adds or changes by hand, like a subscription app: name, what it costs (euros), how
// often, its first charge, its category, the account it comes out of and its website (its logo).
// PUT /api/recurring/own → the page's new data.
const props = defineProps<{ item?: Recurring, start?: string }>()
const open = defineModel<boolean>('open', { default: false })
const emit = defineEmits<{ saved: [view: any] }>()
const { t } = useI18n()
const toast = useToast()
const cats = useCategories()
const { data: profiles } = useProfiles()
const { accounts } = useAccounts()

const EVERY: { value: Every, label: string }[] = [{ value: 'week', label: t('Semanal') }, { value: 'month', label: t('Mensual') }, { value: 'quarter', label: t('Trimestral') }, { value: 'year', label: t('Anual') }]
const form = reactive({ name: '', amount: undefined as number | undefined, every: 'month' as Every, start: '', category: '-', domain: '', account: '-' })
// Where money goes out of (not investments or loans), and the one it has.
const ACCOUNTS = computed(() => [{ label: t('Ninguna'), value: '-', icon: 'i-lucide-circle-dashed' }, ...accounts.value
  .filter(a => (!a.hidden && !a.archived && a.type !== 'brokerage' && a.type !== 'loan') || a.id === form.account)
  .map(a => ({ label: shownName(a), value: a.id, icon: ACCOUNT_TYPES[a.type].icon }))])
watch(open, (v) => {
  if (!v) return
  const i = props.item
  Object.assign(form, i
    ? { name: i.payee, amount: i.amount / 100, every: i.every, start: i.first, category: i.category || '-', domain: i.domain || '', account: i.account || '-' }
    : { name: '', amount: undefined, every: 'month', start: props.start || new Date().toISOString().slice(0, 10), category: '-', domain: '', account: '-' })
}, { immediate: true })
const logo = computed(() => {
  const d = cleanDomain(form.domain)
  return d && profiles.value.logoKey ? logoUrl(d, profiles.value.logoKey) : ''
})
const broken = ref(false)
watch(logo, () => { broken.value = false })
const cents = computed(() => Math.round((form.amount ?? 0) * 100))

const busy = ref(false)
async function send(body: object) {
  busy.value = true
  try {
    emit('saved', await $fetch('/api/recurring/own', { method: 'PUT', body }))
    open.value = false
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    busy.value = false
  }
}
const save = () => send({
  id: props.item?.id, name: form.name.trim(), amount: cents.value, every: form.every, start: form.start,
  category: form.category === '-' ? '' : form.category, domain: cleanDomain(form.domain) ?? '', account: form.account === '-' ? '' : form.account
})
</script>

<template>
  <AppSheet v-model:open="open" :title="item ? t('Pago periódico') : t('Nuevo pago periódico')" :description="t('Para uno que aún no está en tus movimientos: de una cuenta que no está en la app, o que todavía no ha empezado. Si ya está, márcalo como periódico desde el calendario.')" width="sm:max-w-md">
    <template #body>
      <form class="space-y-4" @submit.prevent="save">
        <UFormField :label="t('Nombre')" required>
          <UInput v-model="form.name" maxlength="80" :placeholder="t('p. ej. Spotify')" class="w-full" />
        </UFormField>
        <div class="grid grid-cols-2 gap-3">
          <UFormField :label="t('Importe')" required>
            <!-- Money as the app writes it everywhere: «10,99 €». -->
            <UInputNumber v-model="form.amount" locale="es-ES" :min="0" :step="0.01" :format-options="{ style: 'currency', currency: 'EUR' }" class="w-full" />
          </UFormField>
          <UFormField :label="t('Cada cuánto')">
            <USelect v-model="form.every" :items="EVERY" class="w-full" />
          </UFormField>
          <UFormField :label="t('Primer cargo')" required>
            <UInput v-model="form.start" type="date" class="w-full" />
          </UFormField>
          <UFormField :label="t('Categoría')">
            <USelect v-model="form.category" :items="cats.items.value" class="w-full" />
          </UFormField>
        </div>
        <UFormField :label="t('Cuenta')" :help="t('De la que sale: Pagos periódicos suma lo de cada una.')">
          <USelect v-model="form.account" :items="ACCOUNTS" class="w-full" />
        </UFormField>
        <UFormField :label="t('Su web')" :help="profiles.logoKey ? undefined : t('Los logos necesitan una clave de logo.dev en tu servidor.')">
          <div class="flex items-center gap-3">
            <span class="grid size-9 shrink-0 place-items-center overflow-hidden rounded-lg bg-white ring ring-default">
              <img v-if="logo && !broken" :src="logo" alt="" class="size-full object-contain p-1" @error="broken = true">
              <UIcon v-else name="i-lucide-repeat" class="size-4 text-muted" />
            </span>
            <UInput v-model="form.domain" :placeholder="t('p. ej. spotify.com')" autocapitalize="off" spellcheck="false" class="flex-1" />
          </div>
        </UFormField>
      </form>
    </template>
    <template #footer>
      <UButton v-if="item" :label="t('Borrar')" color="error" variant="ghost" :disabled="busy" class="me-auto" @click="send({ id: item.id, remove: true })" />
      <UButton :label="t('Cancelar')" color="neutral" variant="ghost" @click="open = false" />
      <UButton :label="t('Guardar')" :loading="busy" :disabled="!form.name.trim() || cents <= 0 || !form.start" @click="save" />
    </template>
  </AppSheet>
</template>
