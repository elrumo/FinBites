<script setup lang="ts">
import type { AuthFormField, FormSubmitEvent } from '@nuxt/ui'

const legal = useLegal()

definePageMeta({ layout: 'auth' })
const { t } = useI18n()
useHead({ title: `${t('Crear cuenta')} · FinBites` })
const { signup } = useAuth()
const error = ref('')
const loading = ref(false)

const fields: AuthFormField[] = [
  { name: 'name', type: 'text', label: t('Nombre'), autocomplete: 'name' },
  { name: 'email', type: 'email', label: t('Email'), autocomplete: 'email', required: true },
  { name: 'password', type: 'password', label: t('Contraseña'), description: t('Mínimo 8 caracteres'), autocomplete: 'new-password', required: true }
]

async function submit({ data }: FormSubmitEvent<any>) {
  loading.value = true
  error.value = ''
  try {
    await signup(data.email, data.password, data.name)
    await navigateTo('/')
  } catch (e) {
    const msg = errorMessage(e)
    error.value = /invite only/i.test(msg) ? t('El registro es solo por invitación.') : msg
  } finally {
    loading.value = false
  }
}
</script>

<template>
  <UAuthForm :title="t('Crear cuenta')" :description="t('El registro es solo por invitación.')" icon="i-lucide-user-plus" :fields="fields" :loading="loading" :submit="{ label: t('Crear cuenta') }" @submit="submit">
    <template #validation>
      <UAlert v-if="error" color="error" variant="subtle" icon="i-lucide-circle-alert" :title="error" />
    </template>
    <template #footer>
      {{ t('¿Ya tienes cuenta?') }} <ULink to="/login" class="text-primary font-medium">{{ t('Entra') }}</ULink>
      <p class="mt-3 text-xs text-muted">
        <I18nText k="Al crear la cuenta aceptas los {terms} y la {privacy}.">
          <template #terms><ULink :to="legal.terms" target="_blank" class="underline">{{ t('términos') }}</ULink></template>
          <template #privacy><ULink :to="legal.privacy" target="_blank" class="underline">{{ t('política de privacidad') }}</ULink></template>
        </I18nText>
      </p>
    </template>
  </UAuthForm>
</template>
