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
      <AppNavbar title="Ajustes" :years="false" />
    </template>
    <template #body>
      <div class="max-w-xl w-full mx-auto space-y-4">
        <UPageCard
          title="Tu IA"
          description="Lee los PDF y responde en el Asistente. Se guarda en este navegador; la clave viaja con cada petición a este servidor y de ahí a tu proveedor, sin guardarse en el servidor (una sesión de ChatGPT sí se guarda en él)."
          variant="subtle"
        >
          <AiForm />
        </UPageCard>

        <UPageCard
          v-if="demo.on.value"
          title="Demo"
          :description="`Estás viendo ${data.length} nóminas de ejemplo. Las tuyas siguen guardadas y vuelven al salir; lo que subas en la demo se borra con ella.`"
          variant="subtle"
        >
          <div>
            <UButton label="Salir de la demo" icon="i-lucide-flask-conical-off" color="warning" variant="soft" @click="demo.stop" />
          </div>
        </UPageCard>
        <UPageCard
          v-else
          title="Tus nóminas"
          :description="`${data.length} nóminas, solo en este navegador. Borrar los datos del navegador las borra: guarda una copia de vez en cuando e impórtala con «Subir nóminas › JSON».`"
          variant="subtle"
        >
          <div class="flex flex-wrap gap-2">
            <UButton label="Ver demo" icon="i-lucide-flask-conical" color="neutral" variant="outline" @click="demo.start" />
            <UButton label="Exportar copia (JSON)" icon="i-lucide-download" color="neutral" variant="outline" :disabled="!data.length" @click="download('nominas.json', JSON.stringify(data, null, 1))" />
            <UPopover>
              <UButton label="Borrar todas" icon="i-lucide-trash-2" color="error" variant="soft" :disabled="!data.length" />
              <template #content>
                <div class="p-3 space-y-2 max-w-64">
                  <p class="text-sm">¿Borrar las {{ data.length }} nóminas y sus PDF de este navegador? No se puede deshacer.</p>
                  <UButton label="Borrar" color="error" size="sm" block :loading="clearing" @click="clearAll" />
                </div>
              </template>
            </UPopover>
          </div>
        </UPageCard>
      </div>
    </template>
  </UDashboardPanel>
</template>
