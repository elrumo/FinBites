<script setup lang="ts">
// Lite only (left out of the full build): the user's own AI, and the payslips kept in this browser.
useHead({ title: 'Ajustes · financeBites' })
const toast = useToast()
const { data, refresh } = usePayslips()
const demo = useDemo()

const clearing = ref(false)
async function clearAll() {
  clearing.value = true
  await clearLocal()
  await refresh()
  clearing.value = false
  toast.add({ title: 'Nóminas borradas de este navegador', color: 'success', icon: 'i-lucide-check' })
}
</script>

<template>
  <UDashboardPanel id="settings">
    <template #header>
      <AppNavbar title="Ajustes" description="Tu IA, tus datos en este navegador y cómo se ve la app" :years="false" />
    </template>
    <template #body>
      <div class="mx-auto w-full max-w-2xl space-y-8">
        <section aria-labelledby="s-ai" class="space-y-2">
          <h2 id="s-ai" class="eyebrow px-1">
            Tu IA
          </h2>
          <div class="surface p-5 sm:p-6">
            <p class="mb-5 text-sm text-muted">
              Lee tus nóminas en PDF y responde en el Asistente. Tu clave se queda en este navegador.
            </p>
            <AiForm />
          </div>
        </section>

        <section aria-labelledby="s-data" class="space-y-2">
          <h2 id="s-data" class="eyebrow px-1">
            Tus nóminas
          </h2>
          <div v-if="demo.on.value" class="surface flex flex-wrap items-center gap-4 p-5 sm:p-6">
            <span class="grid size-10 shrink-0 place-items-center rounded-xl bg-warning/10 text-warning" aria-hidden="true">
              <UIcon name="i-lucide-flask-conical" class="size-5" />
            </span>
            <p class="min-w-0 flex-1 text-sm text-muted">
              <span class="block font-medium text-highlighted">Estás en la demo</span>
              {{ data.length }} nóminas de ejemplo. Las tuyas siguen guardadas y vuelven al salir; lo que subas en la demo se borra con ella.
            </p>
            <UButton label="Salir de la demo" icon="i-lucide-flask-conical-off" color="warning" variant="soft" class="max-sm:w-full" @click="demo.stop" />
          </div>
          <div v-else class="surface divide-y divide-default">
            <div class="flex items-center gap-4 p-5 sm:px-6">
              <span class="grid size-10 shrink-0 place-items-center rounded-xl bg-primary/10 text-primary" aria-hidden="true">
                <UIcon name="i-lucide-hard-drive" class="size-5" />
              </span>
              <p class="min-w-0 flex-1 text-sm text-muted">
                <span class="block font-medium text-highlighted">{{ data.length }} {{ data.length === 1 ? 'nómina' : 'nóminas' }}, solo en este navegador</span>
                Borrar los datos del navegador las borra: guarda una copia de vez en cuando e impórtala con «Subir nóminas › JSON».
              </p>
            </div>
            <div class="flex flex-wrap gap-2 p-5 sm:px-6 max-sm:*:flex-1">
              <UButton label="Exportar copia" icon="i-lucide-download" color="neutral" variant="outline" :disabled="!data.length" @click="download('nominas.json', JSON.stringify(data, null, 1))" />
              <UButton label="Ver demo" icon="i-lucide-flask-conical" color="neutral" variant="outline" @click="demo.start" />
              <UPopover>
                <UButton label="Borrar todas" icon="i-lucide-trash-2" color="error" variant="soft" :disabled="!data.length" />
                <template #content>
                  <div class="max-w-64 space-y-2 p-3">
                    <p class="text-sm">
                      ¿Borrar las {{ data.length }} nóminas y sus PDF de este navegador? No se puede deshacer.
                    </p>
                    <UButton label="Borrar" color="error" size="sm" block :loading="clearing" @click="clearAll" />
                  </div>
                </template>
              </UPopover>
            </div>
          </div>
        </section>

        <section aria-labelledby="s-prefs" class="space-y-2">
          <h2 id="s-prefs" class="eyebrow px-1">
            Preferencias
          </h2>
          <AppPreferences class="surface overflow-hidden" />
        </section>
      </div>
    </template>
  </UDashboardPanel>
</template>
