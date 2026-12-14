<script setup lang="ts">
import type { AuthFormField, FormSubmitEvent } from '@nuxt/ui'

definePageMeta({ layout: 'auth' })
useHead({ title: 'Entrar · financeBites' })
const { login } = useAuth()
const route = useRoute()
const error = ref('')
const loading = ref(false)

const fields: AuthFormField[] = [
  { name: 'email', type: 'email', label: 'Email', autocomplete: 'email', required: true },
  { name: 'password', type: 'password', label: 'Contraseña', autocomplete: 'current-password', required: true }
]

async function submit({ data }: FormSubmitEvent<any>) {
  loading.value = true
  error.value = ''
  try {
    await login(data.email, data.password)
    const next = String(route.query.next || '/')
    await navigateTo(next.startsWith('/') && !next.startsWith('//') ? next : '/')
  } catch (e) {
    error.value = errorMessage(e)
  } finally {
    loading.value = false
  }
}
</script>

<template>
  <UAuthForm title="Entrar" description="Tus nóminas, analizadas." icon="i-lucide-lock" :fields="fields" :loading="loading" :submit="{ label: 'Entrar' }" @submit="submit">
    <template #validation>
      <UAlert v-if="error" color="error" variant="subtle" icon="i-lucide-circle-alert" :title="error" />
    </template>
    <template #footer>
      ¿Tienes invitación? <ULink to="/signup" class="text-primary font-medium">Crea tu cuenta</ULink>
    </template>
  </UAuthForm>
</template>
