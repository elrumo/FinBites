<script setup lang="ts">
// Inversiones › Conectar Trade Republic: phone and PIN → TR asks for approval in its app (or, for some, a code from an
// authenticator) → the portfolio fills in the background. Unofficial (pytr): said before anything is typed. The PIN
// goes to the server for this login only; the form forgets it as soon as it's sent.
const open = defineModel<boolean>('open', { default: false })
const emit = defineEmits<{ done: [] }>()
const { t } = useI18n()
const toast = useToast()

const phone = ref('')
const pin = ref('')
const code = ref('')
const step = ref<'form' | 'approve' | 'code'>('form')
const busy = ref(false)
const error = ref('')

watch(open, (o) => {
  if (!o) return
  pin.value = code.value = error.value = ''
  step.value = 'form'
})

async function finish(withCode?: string) {
  busy.value = true
  error.value = ''
  try {
    await $fetch('/api/investments/traderepublic/code', { method: 'POST', body: withCode ? { code: withCode } : {}, timeout: 160_000 })
    toast.add({ title: t('Trade Republic conectado'), description: t('Leyendo tu cartera: tarda un par de minutos.'), color: 'success', icon: 'i-lucide-check' })
    emit('done')
    open.value = false
  } catch (e) {
    error.value = errorText(e)
    step.value = 'form'
  } finally {
    busy.value = false
  }
}

async function start() {
  busy.value = true
  error.value = ''
  try {
    const r = await $fetch<{ countdown: number, authenticator: boolean }>('/api/investments/traderepublic/login', { method: 'POST', body: { phone: phone.value, pin: pin.value } })
    pin.value = ''
    step.value = r.authenticator ? 'code' : 'approve'
    busy.value = false
    if (!r.authenticator) await finish()
  } catch (e) {
    error.value = errorText(e)
    busy.value = false
  }
}
</script>

<template>
  <AppSheet v-model:open="open" :title="t('Conectar Trade Republic')" :dismissible="!busy">
    <template #body>
      <div class="space-y-4">
        <UAlert
          color="warning"
          variant="subtle"
          icon="i-lucide-triangle-alert"
          :title="t('Conexión no oficial')"
          :description="t('Trade Republic no ofrece una API: FinBites usa pytr, un cliente de código abierto que no es de Trade Republic y puede dejar de funcionar. Solo lee tu cartera y sus operaciones: nunca compra, vende ni mueve dinero. Tu PIN no se guarda.')"
        />
        <template v-if="step === 'form'">
          <UFormField :label="t('Teléfono')" :hint="t('Con prefijo, el de tu cuenta de Trade Republic')">
            <UInput v-model="phone" type="tel" autocomplete="tel" inputmode="tel" placeholder="+34 600 000 000" class="w-full" />
          </UFormField>
          <UFormField :label="t('PIN de Trade Republic')">
            <UInput v-model="pin" type="password" inputmode="numeric" autocomplete="off" maxlength="4" class="w-full" />
          </UFormField>
        </template>
        <div v-else-if="step === 'approve'" class="flex items-start gap-3 rounded-xl bg-elevated/60 p-4 text-sm">
          <UIcon name="i-lucide-smartphone" class="mt-0.5 size-5 shrink-0 text-primary" />
          <span>
            <strong class="block text-highlighted">{{ t('Aprueba el acceso en la app de Trade Republic') }}</strong>
            <span class="text-muted">{{ t('Te ha llegado un aviso al móvil. Esperamos hasta dos minutos.') }}</span>
          </span>
          <UIcon name="i-lucide-loader-circle" class="ms-auto size-5 shrink-0 animate-spin text-muted" />
        </div>
        <UFormField v-else :label="t('Código de tu app de autenticación')">
          <UInput v-model="code" inputmode="numeric" autocomplete="one-time-code" maxlength="8" class="w-full" />
        </UFormField>
        <p v-if="error" class="text-sm text-error">
          {{ error }}
        </p>
      </div>
    </template>
    <template #footer>
      <UButton :label="t('Cancelar')" color="neutral" variant="ghost" :disabled="busy" @click="open = false" />
      <UButton v-if="step === 'form'" :label="t('Continuar')" :loading="busy" :disabled="!phone.trim() || !/^\d{4}$/.test(pin)" @click="start" />
      <UButton v-else-if="step === 'code'" :label="t('Conectar')" :loading="busy" :disabled="!/^\d{4,8}$/.test(code)" @click="finish(code)" />
    </template>
  </AppSheet>
</template>
