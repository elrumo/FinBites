<script setup lang="ts">
useHead({ title: 'Ajustes · financeBites' })
const { user } = useAuth()
const toast = useToast()
const legal = useLegal()
const form = reactive({ current: '', next: '' })
const loading = ref(false)
// The account made in /setup may change the server's AI and storage there.
const { data: server } = await useFetch<{ admin: boolean }>('/api/auth/setup', { pick: ['admin'] })

// Your own Enable Banking application, for when this server has none (or you'd rather use yours).
type BankApp = { own: { appId: string } | null, server: boolean }
const { data: bank } = await useFetch<BankApp>('/api/banking/app')
const bankForm = reactive({ appId: bank.value?.own?.appId || '', key: '' })
const bankSaving = ref(false)
async function saveBank(remove = false) {
  bankSaving.value = true
  try {
    bank.value = await $fetch<BankApp>('/api/banking/app', remove ? { method: 'DELETE' } : { method: 'PUT', body: bankForm })
    Object.assign(bankForm, { appId: bank.value.own?.appId || '', key: '' })
    toast.add({ title: remove ? 'Aplicación quitada' : 'Aplicación guardada', color: 'success', icon: 'i-lucide-check' })
  } catch (e) {
    toast.add({ title: errorMessage(e), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    bankSaving.value = false
  }
}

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
      <AppNavbar title="Ajustes" description="Tu cuenta, tu contraseña y cómo se ve la app" :years="false" />
    </template>
    <template #body>
      <div class="mx-auto w-full max-w-2xl space-y-8">
        <section aria-labelledby="s-account" class="space-y-2">
          <h2 id="s-account" class="eyebrow px-1">
            Tu cuenta
          </h2>
          <div class="surface divide-y divide-default">
            <UUser :name="user?.name || user?.email" :description="user?.email" :avatar="{ alt: user?.name || user?.email }" size="lg" class="p-5 sm:px-6" />
            <NuxtLink v-if="server?.admin" to="/setup" class="pressable flex items-center gap-4 p-5 hover:bg-elevated/40 sm:px-6">
              <span class="grid size-10 shrink-0 place-items-center rounded-xl bg-primary/10 text-primary" aria-hidden="true">
                <UIcon name="i-lucide-server" class="size-5" />
              </span>
              <span class="min-w-0 flex-1 text-sm text-muted">
                <span class="block font-medium text-highlighted">Servidor</span>
                La IA, dónde se guardan los PDF, los bancos y si otras personas pueden crear cuenta.
              </span>
              <UIcon name="i-lucide-chevron-right" class="size-4 shrink-0 text-dimmed" aria-hidden="true" />
            </NuxtLink>
          </div>
        </section>

        <section aria-labelledby="s-password" class="space-y-2">
          <h2 id="s-password" class="eyebrow px-1">
            Cambiar contraseña
          </h2>
          <div class="surface p-5 sm:p-6">
            <p class="mb-5 text-sm text-muted">
              Se cerrarán tus otras sesiones.
            </p>
            <UForm :state="form" class="space-y-4" @submit="changePassword">
              <UFormField label="Contraseña actual" name="current" required>
                <UInput v-model="form.current" type="password" autocomplete="current-password" class="w-full" />
              </UFormField>
              <UFormField label="Nueva contraseña" name="next" hint="Mínimo 8 caracteres" required>
                <UInput v-model="form.next" type="password" autocomplete="new-password" minlength="8" class="w-full" />
              </UFormField>
              <UButton type="submit" label="Guardar" :loading="loading" class="max-sm:w-full max-sm:justify-center" />
            </UForm>
          </div>
        </section>

        <section v-if="bank" aria-labelledby="s-bank" class="space-y-2">
          <h2 id="s-bank" class="eyebrow px-1">
            Bancos
          </h2>
          <div class="surface p-5 sm:p-6">
            <p class="mb-5 text-sm text-muted">
              {{ bank.server ? 'Este servidor ya conecta bancos. Si prefieres usar tu propia aplicación de Enable Banking (gratis para uso personal), ponla aquí: tus conexiones nuevas irán por ella.' : 'Este servidor no conecta bancos. Puedes usar tu propia aplicación de Enable Banking (gratis para uso personal, enablebanking.com).' }}
            </p>
            <UForm :state="bankForm" class="space-y-4" @submit="saveBank()">
              <EbAppFields v-model:app-id="bankForm.appId" v-model:pem="bankForm.key" :has-key="bank.own?.appId === bankForm.appId" />
              <div class="flex flex-wrap gap-2">
                <UButton type="submit" label="Guardar" :loading="bankSaving" :disabled="!bankForm.appId || !bankForm.key" class="max-sm:w-full max-sm:justify-center" />
                <UButton v-if="bank.own" label="Quitar" color="neutral" variant="ghost" :disabled="bankSaving" @click="saveBank(true)" />
              </div>
            </UForm>
          </div>
        </section>

        <section aria-labelledby="s-prefs" class="space-y-2">
          <h2 id="s-prefs" class="eyebrow px-1">
            Preferencias
          </h2>
          <AppPreferences class="surface overflow-hidden" />
        </section>

        <p class="flex justify-center gap-4 text-xs text-muted">
          <ULink :to="legal.privacy" target="_blank">Política de privacidad</ULink>
          <ULink :to="legal.terms" target="_blank">Términos</ULink>
        </p>
      </div>
    </template>
  </UDashboardPanel>
</template>
