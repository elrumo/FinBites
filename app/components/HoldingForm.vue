<script setup lang="ts">
import { fromMinor } from '../../shared/utils/money'

// Inversiones › Añadir a mano: a position at a broker with no connection (EquatePlus, Morgan Stanley's stock plan, or
// N26 without its PDFs): the security by ISIN or ticker, the units, what they cost and, for RSUs not yet vested, the
// day they vest. Yahoo Finance prices it every day (server/utils/investments.ts addHolding). With `holding`, that
// position's units, cost and vesting day, or its removal.
type Editing = { id: string, name: string, isin: string, quantity: number, avgCost?: number, currency: string, vests?: string }
const props = defineProps<{ portfolios: { id: string, name: string, provider: string }[], holding?: Editing | null }>()
const open = defineModel<boolean>('open', { default: false })
const emit = defineEmits<{ done: [] }>()
const { t } = useI18n()
const toast = useToast()

// Typed as text: a decimal comma is fine, the server reads it.
const form = reactive({ account: 'new', name: '', security: '', quantity: '', avgCost: '', unvested: false, vests: '' })
const busy = ref(false)
const mine = computed(() => props.portfolios.filter(p => p.provider === 'manual'))
const targets = computed(() => [...mine.value.map(p => ({ value: p.id, label: p.name })), { value: 'new', label: t('Una cartera nueva') }])
watch(open, (o) => {
  if (!o) return
  const h = props.holding
  Object.assign(form, {
    account: mine.value[0]?.id ?? 'new', name: '', security: '',
    quantity: h ? String(h.quantity) : '', avgCost: h?.avgCost != null ? String(fromMinor(h.avgCost, h.currency)) : '',
    unvested: !!h?.vests, vests: h?.vests ?? ''
  })
})

async function send(request: () => Promise<unknown>, done: string) {
  busy.value = true
  try {
    await request()
    toast.add({ title: done, color: 'success', icon: 'i-lucide-check' })
    emit('done')
    open.value = false
  } catch (e) {
    toast.add({ title: errorText(e, t('No se pudo guardar')), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    busy.value = false
  }
}
function save() {
  const body = { quantity: form.quantity, avgCost: form.avgCost, vests: form.unvested ? form.vests : null }
  const h = props.holding
  send(
    () => h
      ? $fetch(`/api/investments/holdings/${h.id}`, { method: 'PUT', body })
      : $fetch('/api/investments/holdings', { method: 'POST', body: { ...body, account: form.account, name: form.name, security: form.security } }),
    h ? t('Posición guardada') : t('Posición añadida')
  )
}
const remove = () => send(() => $fetch(`/api/investments/holdings/${props.holding!.id}`, { method: 'DELETE' }), t('Posición borrada'))
</script>

<template>
  <AppSheet
    v-model:open="open"
    :title="holding ? holding.name : t('Añadir una posición a mano')"
    :description="holding ? holding.isin : t('Para un bróker sin conexión, como EquatePlus o el plan de acciones de Morgan Stanley. Yahoo Finance le pone precio cada día.')"
    :dismissible="!busy"
  >
    <template #body>
      <form id="holding-form" class="space-y-4" @submit.prevent="save">
        <div v-if="!holding" class="grid gap-3 sm:grid-cols-2">
          <UFormField :label="t('A la cartera')">
            <USelect v-model="form.account" :items="targets" class="w-full" />
          </UFormField>
          <UFormField v-if="form.account === 'new'" :label="t('Nombre')">
            <UInput v-model="form.name" placeholder="Morgan Stanley" class="w-full" />
          </UFormField>
        </div>
        <UFormField v-if="!holding" :label="t('ISIN o ticker')" hint="IE00B4L5Y983 · IBM" required>
          <UInput v-model="form.security" required autocapitalize="characters" autocomplete="off" spellcheck="false" class="w-full" />
        </UFormField>
        <div class="grid gap-3 sm:grid-cols-2">
          <UFormField :label="t('Títulos')" required>
            <UInput v-model="form.quantity" inputmode="decimal" required autocomplete="off" class="w-full" />
          </UFormField>
          <UFormField :label="t('Precio medio de compra')" :hint="holding?.currency ?? t('Opcional, en su moneda')">
            <UInput v-model="form.avgCost" inputmode="decimal" autocomplete="off" class="w-full" />
          </UFormField>
        </div>
        <UCheckbox v-model="form.unvested" :label="t('Aún sin consolidar (RSU)')" :description="t('No cuentan en el valor hasta el día que consolidan.')" />
        <UFormField v-if="form.unvested" :label="t('Consolidan el')" required>
          <UInput v-model="form.vests" type="date" required class="w-48" />
        </UFormField>
      </form>
    </template>
    <template #footer>
      <UButton v-if="holding" :label="t('Borrar')" icon="i-lucide-trash-2" color="error" variant="ghost" class="me-auto" :disabled="busy" @click="remove" />
      <UButton :label="t('Cancelar')" color="neutral" variant="ghost" :disabled="busy" @click="open = false" />
      <UButton type="submit" form="holding-form" :label="t('Guardar')" :loading="busy" />
    </template>
  </AppSheet>
</template>
