<script setup lang="ts">
definePageMeta({ title: 'Sign in' })
const { login } = useAuth()
const route = useRoute()
const email = ref('')
const password = ref('')
const error = ref('')
const busy = ref(false)

async function submit() {
  busy.value = true
  error.value = ''
  try {
    await login(email.value, password.value)
    const next = String(route.query.next || '/account')
    await navigateTo(next.startsWith('/') && !next.startsWith('//') ? next : '/account')
  } catch (e) {
    error.value = errorMessage(e)
  } finally {
    busy.value = false
  }
}
</script>

<template>
  <UCard class="max-w-sm mx-auto">
    <template #header><h1 class="font-semibold">Sign in</h1></template>
    <form class="space-y-4" @submit.prevent="submit">
      <UAlert v-if="error" color="error" variant="subtle" :title="error" />
      <UFormField label="Email"><UInput v-model="email" type="email" autocomplete="email" required class="w-full" /></UFormField>
      <UFormField label="Password"><UInput v-model="password" type="password" autocomplete="current-password" required class="w-full" /></UFormField>
      <UButton type="submit" block :loading="busy">Sign in</UButton>
    </form>
    <template #footer><p class="text-sm text-muted">No account? <NuxtLink to="/signup" class="text-primary">Create one</NuxtLink></p></template>
  </UCard>
</template>
