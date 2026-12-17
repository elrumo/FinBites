<script setup lang="ts">
import { ACCOUNT_TYPES, fromMinor, typedAmount, type Account, type AccountType } from '../../shared/utils/money'

// A new account kept by hand, or the user's changes to one (name and type; for a hand-kept one also currency, balance).
const props = defineProps<{ account?: Account }>()
const open = defineModel<boolean>('open', { default: false })
const emit = defineEmits<{ saved: [Account] }>()
const toast = useToast()

const manual = computed(() => !props.account || props.account.provider === 'manual')
const form = reactive({ name: '', type: 'checking' as AccountType, currency: 'EUR', balance: '' })
watch(open, (o) => {
  if (!o) return
  const a = props.account
  Object.assign(form, {
    name: a ? a.customName || a.name : '', type: a?.type || 'checking', currency: a?.currency || 'EUR',
    balance: a?.balance != null ? String(fromMinor(a.balance, a.currency)).replace('.', ',') : ''
  })
}, { immediate: true })

const types = Object.entries(ACCOUNT_TYPES).map(([value, t]) => ({ value, label: t.label, icon: t.icon }))
const saving = ref(false)
async function save() {
  const balance = form.balance.trim() ? typedAmount(form.balance, form.currency) : null
  if (Number.isNaN(balance)) return toast.add({ title: 'El saldo no es un importe', color: 'error', icon: 'i-lucide-circle-alert' })
  saving.value = true
  try {
    const body = props.account
      ? manual.value ? { name: form.name, type: form.type, currency: form.currency, balance } : { customName: form.name, type: form.type }
      : { name: form.name, type: form.type, currency: form.currency, balance }
    const saved = props.account
      ? await $fetch<Account>(`/api/accounts/${props.account.id}`, { method: 'PUT', body })
      : await $fetch<Account>('/api/accounts', { method: 'POST', body })
    emit('saved', saved)
    open.value = false
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    saving.value = false
  }
}
</script>

<template>
  <AppSheet v-model:open="open" :title="account ? 'Editar cuenta' : 'Nueva cuenta'" :description="account ? undefined : 'Para lo que no tiene conexión: efectivo, una tarjeta, un préstamo. Luego puedes importar sus extractos.'">
    <template #body>
      <form id="account-form" class="space-y-4" @submit.prevent="save">
        <UFormField :label="manual ? 'Nombre' : 'Nombre para ti'" :hint="!manual ? account?.name : undefined" required>
          <UInput v-model="form.name" :placeholder="manual ? 'Cuenta nómina, Tarjeta Amex…' : account?.name" class="w-full" autofocus />
        </UFormField>
        <UFormField label="Tipo" :description="!manual && account?.type !== form.type && (form.type === 'card' || form.type === 'loan') ? 'Su saldo pasa a ser lo que debes, en negativo' : undefined">
          <USelect v-model="form.type" :items="types" class="w-full" />
        </UFormField>
        <template v-if="manual">
          <div class="grid grid-cols-[1fr_7rem] gap-3">
            <UFormField label="Saldo actual" hint="Opcional" :description="form.type === 'card' || form.type === 'loan' ? 'Lo que debes, en negativo' : undefined">
              <UInput v-model="form.balance" inputmode="decimal" placeholder="0,00" class="w-full" />
            </UFormField>
            <UFormField label="Divisa">
              <UInput v-model="form.currency" maxlength="3" class="w-full uppercase" />
            </UFormField>
          </div>
        </template>
      </form>
    </template>
    <template #footer>
      <UButton label="Cancelar" color="neutral" variant="ghost" @click="open = false" />
      <UButton type="submit" form="account-form" :label="account ? 'Guardar' : 'Crear cuenta'" :loading="saving" :disabled="!form.name.trim()" />
    </template>
  </AppSheet>
</template>
