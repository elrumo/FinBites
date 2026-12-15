<script setup lang="ts">
// Lite only (left out of the full build): the user's own AI, and the payslips kept in this browser.
useHead({ title: 'Ajustes · financeBites' })
const toast = useToast()
const models = useModels()
const { data, refresh } = usePayslips()
const demo = useDemo()

const form = reactive(readAi())
const available = ref<string[]>([])
// The provider's order, typed names after: the list must not reorder as models are picked.
const choices = computed(() => [...new Set([...available.value, ...form.models])])
const testing = ref(false)
const PROVIDERS = [
  { label: 'OpenAI o compatible (OpenRouter, Ollama, LM Studio…)', value: 'openai' },
  { label: 'Anthropic', value: 'anthropic' }
]
const defaultUrl = computed(() => form.provider === 'anthropic' ? 'https://api.anthropic.com/v1' : 'https://api.openai.com/v1')
const current = () => ({ ...form, url: form.url.trim(), key: form.key.trim(), models: [...form.models] })

function save() {
  writeAi(current())
  models.value = current().models
  toast.add({ title: 'Ajustes guardados', color: 'success', icon: 'i-lucide-check' })
}

async function test() {
  testing.value = true
  try {
    available.value = await $fetch<string[]>('/api/lite/models', { headers: aiHeaders(current()) })
    toast.add({ title: 'Conexión correcta', description: `${available.value.length} modelos disponibles: elige en «Modelos».`, color: 'success', icon: 'i-lucide-plug' })
  } catch (e) {
    toast.add({ title: errorMessage(e), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    testing.value = false
  }
}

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
          description="Lee los PDF y responde en el Asistente. Se guarda en este navegador; la clave viaja con cada petición a este servidor y de ahí a tu proveedor, sin guardarse en el servidor."
          variant="subtle"
        >
          <UForm :state="form" class="space-y-4" @submit="save">
            <UFormField label="Proveedor" name="provider">
              <USelect v-model="form.provider" :items="PROVIDERS" class="w-full" />
            </UFormField>
            <UFormField label="URL de la API" name="url" :hint="form.url ? undefined : 'Opcional'" description="Vacía para la oficial. Ollama en tu Mac, desde Docker: http://host.docker.internal:11434/v1">
              <UInput v-model="form.url" type="url" :placeholder="defaultUrl" class="w-full" />
            </UFormField>
            <UFormField label="Clave de API" name="key">
              <UInput v-model="form.key" type="password" autocomplete="off" placeholder="sk-…" class="w-full" />
            </UFormField>
            <UFormField label="Modelos" name="models" description="El primero es el predeterminado. «Probar conexión» lista los de tu proveedor, o escribe el nombre.">
              <USelectMenu v-model="form.models" :items="choices" multiple create-item placeholder="p. ej. gpt-5-mini, claude-sonnet-5-5" class="w-full" @create="(m: string) => form.models.push(m)" />
            </UFormField>
            <div class="flex gap-2">
              <UButton type="submit" label="Guardar" />
              <UButton label="Probar conexión" icon="i-lucide-plug" color="neutral" variant="outline" :loading="testing" @click="test" />
            </div>
          </UForm>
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
