<script setup lang="ts">
import type { AuthFormField, FormSubmitEvent } from '@nuxt/ui'

const legal = useLegal()

definePageMeta({ layout: 'auth' })
useHead({ title: 'Crear cuenta · financeBites' })
const { signup } = useAuth()
const error = ref('')
const loading = ref(false)

const fields: AuthFormField[] = [
  { name: 'name', type: 'text', label: 'Nombre', autocomplete: 'name' },
  { name: 'email', type: 'email', label: 'Email', autocomplete: 'email', required: true },
  { name: 'password', type: 'password', label: 'Contraseña', description: 'Mínimo 8 caracteres', autocomplete: 'new-password', required: true }
]

async function submit({ data }: FormSubmitEvent<any>) {
  loading.value = true
  error.value = ''
  try {
    await signup(data.email, data.password, data.name)
    await navigateTo('/')
  } catch (e) {
    const msg = errorMessage(e)
    error.value = /invite only/i.test(msg) ? 'El registro es solo por invitación.' : msg
  } finally {
    loading.value = false
  }
}
</script>

<template>
  <UAuthForm title="Crear cuenta" description="El registro es solo por invitación." icon="i-lucide-user-plus" :fields="fields" :loading="loading" :submit="{ label: 'Crear cuenta' }" @submit="submit">
    <template #validation>
      <UAlert v-if="error" color="error" variant="subtle" icon="i-lucide-circle-alert" :title="error" />
    </template>
    <template #footer>
      ¿Ya tienes cuenta? <ULink to="/login" class="text-primary font-medium">Entra</ULink>
      <p class="mt-3 text-xs text-muted">
        Al crear la cuenta aceptas los <ULink :to="legal.terms" target="_blank" class="underline">términos</ULink> y la
        <ULink :to="legal.privacy" target="_blank" class="underline">política de privacidad</ULink>.
      </p>
    </template>
  </UAuthForm>
</template>
