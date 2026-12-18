<script setup lang="ts">
import type { Recurring } from '../../shared/utils/analysis'
import type { Reminders } from '../../shared/utils/reminders'

// Pagos periódicos › Avisos: a notification in the Apple app and an email, `days` before each recurring payment, for
// every one (those to come too) or only those picked. PUT /api/recurring/reminders → the page's new data.
const props = defineProps<{ reminders: Reminders & { canEmail: boolean }, items: Recurring[], nameOf: (key: string, payee: string) => string }>()
const open = defineModel<boolean>('open', { default: false })
const emit = defineEmits<{ saved: [view: any] }>()
const { t } = useI18n()
const toast = useToast()

const form = reactive({ app: false, email: false, days: 2, all: 'all', keys: [] as string[] })
watch(open, (v) => {
  const r = props.reminders
  if (v) Object.assign(form, { app: r.app, email: r.email, days: r.days, all: r.all ? 'all' : 'some', keys: [...r.keys] })
}, { immediate: true })
const SCOPES = computed(() => [
  { value: 'all', label: t('Todos los pagos periódicos'), description: t('También los que aparezcan más adelante.') },
  { value: 'some', label: t('Solo los que elija') }
])
const pick = (key: string, on: boolean | 'indeterminate') => { form.keys = on === true ? [...form.keys, key] : form.keys.filter(k => k !== key) }

const busy = ref(false)
async function save() {
  busy.value = true
  try {
    emit('saved', await $fetch('/api/recurring/reminders', { method: 'PUT', body: { app: form.app, email: form.email, days: form.days, all: form.all === 'all', keys: form.keys } }))
    open.value = false
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    busy.value = false
  }
}
</script>

<template>
  <AppSheet v-model:open="open" :title="t('Avisos de pagos')" :description="t('Te avisamos antes de cada pago periódico, por la mañana.')" width="sm:max-w-md">
    <template #body>
      <form class="space-y-5" @submit.prevent="save">
        <div class="space-y-3">
          <USwitch v-model="form.app" :label="t('Notificaciones en la app')" :description="t('En tu iPhone, iPad y Mac con la app de FinBites.')" />
          <USwitch v-model="form.email" :disabled="!reminders.canEmail && !form.email" :label="t('Por email')" :description="reminders.canEmail ? t('A la dirección de tu cuenta.') : t('Este servidor no envía emails.')" />
        </div>
        <UFormField :label="t('Días antes')" :help="form.days === 0 ? t('El mismo día del pago.') : undefined">
          <UInputNumber v-model="form.days" :min="0" :max="30" class="w-32" />
        </UFormField>
        <UFormField :label="t('De qué pagos')">
          <URadioGroup v-model="form.all" :items="SCOPES" />
        </UFormField>
        <ul v-if="form.all === 'some'" class="space-y-2">
          <li v-if="!items.length" class="text-sm text-muted">
            {{ t('Aún no hay pagos periódicos: márcalos desde el calendario o añade uno con +.') }}
          </li>
          <li v-for="r in items" :key="r.key">
            <UCheckbox :model-value="form.keys.includes(r.key)" :label="nameOf(r.key, r.payee)" @update:model-value="pick(r.key, $event)" />
          </li>
        </ul>
      </form>
    </template>
    <template #footer>
      <UButton :label="t('Cancelar')" color="neutral" variant="ghost" @click="open = false" />
      <UButton :label="t('Guardar')" :loading="busy" @click="save" />
    </template>
  </AppSheet>
</template>
