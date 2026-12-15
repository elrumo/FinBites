<script setup lang="ts">
useHead({ title: 'Cuenta · financeBites' })
const { user } = useAuth()
const toast = useToast()
const form = reactive({ current: '', next: '' })
const loading = ref(false)
// The account made in /setup may change the server's AI and storage there.
const { data: server } = await useFetch<{ admin: boolean }>('/api/auth/setup', { pick: ['admin'] })

async function changePassword() {
  loading.value = true
  try {
    await $fetch('/api/auth/password', { method: 'POST', body: form })
    Object.assign(form, { current: '', next: '' })
    toast.add({ title: 'Contraseña cambiada', color: 'success', icon: 'i-lucide-check' })
  } catch (e) {
    toast.add({ title: errorMessage(e), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    loading.value = false
  }
}
</script>

<template>
  <UDashboardPanel id="account">
    <template #header>
      <AppNavbar title="Cuenta" :years="false" />
    </template>
    <template #body>
      <div class="max-w-xl w-full mx-auto space-y-4">
        <UPageCard title="Tu cuenta" variant="subtle">
          <UUser :name="user?.name || user?.email" :description="user?.email" :avatar="{ alt: user?.name || user?.email }" size="lg" />
        </UPageCard>
        <UPageCard v-if="server?.admin" title="Servidor" description="La IA, dónde se guardan los PDF y si otras personas pueden crear cuenta." to="/setup" icon="i-lucide-server" variant="subtle" />
        <UPageCard title="Cambiar contraseña" description="Se cerrarán tus otras sesiones." variant="subtle">
          <UForm :state="form" class="space-y-4" @submit="changePassword">
            <UFormField label="Contraseña actual" name="current" required>
              <UInput v-model="form.current" type="password" autocomplete="current-password" class="w-full" />
            </UFormField>
            <UFormField label="Nueva contraseña" name="next" hint="Mínimo 8 caracteres" required>
              <UInput v-model="form.next" type="password" autocomplete="new-password" minlength="8" class="w-full" />
            </UFormField>
            <UButton type="submit" label="Guardar" :loading="loading" />
          </UForm>
        </UPageCard>
      </div>
    </template>
  </UDashboardPanel>
</template>
