<script setup lang="ts">
const { signup } = useAuth()
const track = useTrack()
const name = ref('')
const email = ref('')
const password = ref('')
const error = ref('')
const busy = ref(false)

async function submit() {
  busy.value = true
  error.value = ''
  try {
    await signup(email.value, password.value, name.value)
    track('signup')
    await navigateTo('/account')
  } catch (e) {
    error.value = errorMessage(e)
  } finally {
    busy.value = false
  }
}
</script>

<template>
  <UCard class="max-w-sm mx-auto">
    <template #header><h1 class="font-semibold">Create your account</h1></template>
    <form class="space-y-4" @submit.prevent="submit">
      <UAlert v-if="error" color="error" variant="subtle" :title="error" />
      <UFormField label="Name"><UInput v-model="name" autocomplete="name" class="w-full" /></UFormField>
      <UFormField label="Email"><UInput v-model="email" type="email" autocomplete="email" required class="w-full" /></UFormField>
      <UFormField label="Password" hint="At least 8 characters"><UInput v-model="password" type="password" autocomplete="new-password" minlength="8" required class="w-full" /></UFormField>
      <UButton type="submit" block :loading="busy">Create account</UButton>
    </form>
    <template #footer><p class="text-sm text-muted">Already have one? <NuxtLink to="/login" class="text-primary">Sign in</NuxtLink></p></template>
  </UCard>
</template>
