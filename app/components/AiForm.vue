<script setup lang="ts">
// Lite only: the user's own AI. In Ajustes and in the first-run setup (layouts/default.vue).
const emit = defineEmits<{ saved: [] }>()
const toast = useToast()
const models = useModels()
const route = useRoute()
const router = useRouter()

const form = reactive(readAi())
const available = ref<string[]>([])
// The provider's order, typed names after: the list must not reorder as models are picked.
const choices = computed(() => [...new Set([...available.value, ...form.models])])
const testing = ref(false)
const PROVIDERS = [
  { label: 'OpenAI', description: 'O compatible: OpenRouter, Ollama, LM Studio…', value: 'openai' },
  { label: 'Anthropic', description: 'Claude, con tu clave de API', value: 'anthropic' },
  { label: 'LiteLLM', description: 'Tu proxy LiteLLM', value: 'litellm' },
  { label: 'ChatGPT', description: 'Tu plan de ChatGPT, sin clave', value: 'chatgpt' },
  { label: 'IBM Bob', description: 'Tu cuenta de Bob, con Bob Shell', value: 'bob' }
]
const URLS = {
  openai: { placeholder: 'https://api.openai.com/v1', description: 'Vacía para la oficial. Ollama en tu Mac, desde Docker: http://host.docker.internal:11434/v1' },
  anthropic: { placeholder: 'https://api.anthropic.com/v1', description: 'Vacía para la oficial.' },
  litellm: { placeholder: 'http://host.docker.internal:4000', description: 'Vacía para un LiteLLM en tu Mac, en el puerto 4000.' },
  chatgpt: { placeholder: '', description: '' },
  bob: { placeholder: 'http://host.docker.internal:4001', description: 'Vacía para el puente en este ordenador, en el puerto 4001. Sin Docker: http://localhost:4001' }
}
const KEYS = { openai: 'sk-…', anthropic: 'sk-ant-…', litellm: 'Clave de LiteLLM (opcional)', chatgpt: '', bob: 'KEY del puente (opcional)' }
// The Bob bridge (public/bob-bridge.mjs) runs on this machine, where Bob Shell is signed in; this app serves it.
const bridge = `curl -fsSO ${location.origin}/bob-bridge.mjs && node bob-bridge.mjs`
const copyBridge = () => navigator.clipboard.writeText(bridge).then(
  () => toast.add({ title: 'Comando copiado', color: 'success', icon: 'i-lucide-check' }),
  () => toast.add({ title: 'No se pudo copiar: selecciónalo y cópialo', color: 'error', icon: 'i-lucide-circle-alert' })
)
const current = () => ({ ...form, url: form.url.trim(), key: form.key.trim(), models: [...form.models] })
// Models belong to a provider.
watch(() => form.provider, () => { available.value = []; form.models = [] })

async function test(quiet = false) {
  testing.value = true
  try {
    available.value = await $fetch<string[]>('/api/lite/models', { headers: aiHeaders(current()) })
    if ((form.provider === 'chatgpt' || form.provider === 'bob') && !form.models.length && available.value[0]) form.models = [available.value[0]]
    if (!quiet) toast.add({ title: 'Conexión correcta', description: `${available.value.length} modelos disponibles: elige en «Modelos».`, color: 'success', icon: 'i-lucide-plug' })
  } catch (e) {
    toast.add({ title: errorMessage(e), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    testing.value = false
  }
}

function save() {
  const s = current()
  if (s.provider === 'chatgpt' && !chatgpt.value?.connected) return toast.add({ title: 'Conecta tu cuenta de ChatGPT', color: 'error', icon: 'i-lucide-circle-alert' })
  if (!s.models.length) return toast.add({ title: 'Elige un modelo', description: '«Probar conexión» lista los de tu proveedor.', color: 'error', icon: 'i-lucide-circle-alert' })
  writeAi(s)
  models.value = s.models
  toast.add({ title: 'Ajustes guardados', color: 'success', icon: 'i-lucide-check' })
  emit('saved')
}

// ChatGPT: the sign-in lives in the server (OpenAI wants its tokens out of the browser) and needs the app
// open on this machine, as its callback is http://127.0.0.1:<port>.
const chatgpt = ref<{ connected: boolean, plan: boolean, email?: string, registered: boolean }>()
const here = ['localhost', '127.0.0.1', '[::1]'].includes(location.hostname)
const port = location.port || '80'
async function loadChatgpt() {
  chatgpt.value = await $fetch<NonNullable<typeof chatgpt.value>>('/api/lite/chatgpt').catch(() => undefined)
  if (!chatgpt.value?.connected || !chatgpt.value.plan) return
  await test(true)
  // Signed in, a model picked, nothing else to fill in: save, or the app has ChatGPT without a model.
  if (!readAi().models.length && form.models.length) {
    writeAi(current())
    models.value = current().models
    emit('saved')
  }
}
watch(() => form.provider === 'chatgpt' && here, on => on && loadChatgpt(), { immediate: true })

function connect(fresh = false) {
  writeAi({ ...current(), provider: 'chatgpt' }) // back on Ajustes with ChatGPT picked
  location.href = `/api/lite/chatgpt/login${fresh ? '?new=1' : ''}`
}
async function logout() {
  const { revoked } = await $fetch<{ revoked: boolean }>('/api/lite/chatgpt/logout', { method: 'POST' })
  toast.add({
    title: 'Sesión de ChatGPT cerrada',
    description: revoked ? undefined : 'OpenAI no confirmó el cierre: desconecta financeBites en los ajustes de ChatGPT.',
    color: revoked ? 'success' : 'warning', icon: 'i-lucide-log-out'
  })
  available.value = []
  form.models = []
  await loadChatgpt()
}

// Back from the sign-in (server/utils/chatgpt.ts): ?chatgpt=new|ok|noplan|denied|error.
const welcome = ref(route.query.chatgpt === 'new')
const RESULTS: Record<string, Parameters<typeof toast.add>[0]> = {
  ok: { title: 'Conectado con ChatGPT', color: 'success', icon: 'i-lucide-check' },
  noplan: { title: 'Conectado, pero sin permiso para usar tu plan', description: 'Vuelve a conectar y acepta usar tu plan de ChatGPT.', color: 'warning', icon: 'i-lucide-circle-alert' },
  denied: { title: 'Inicio de sesión cancelado', color: 'neutral', icon: 'i-lucide-circle-minus' },
  error: { title: 'No se pudo conectar con ChatGPT', description: String(route.query.why || ''), color: 'error', icon: 'i-lucide-circle-alert' }
}
const result = RESULTS[String(route.query.chatgpt)]
if (result) toast.add(result)
if (route.query.chatgpt) router.replace({ query: {} })
</script>

<template>
  <UForm :state="form" class="space-y-4" @submit="save">
    <UFormField label="Proveedor" name="provider">
      <URadioGroup v-model="form.provider" :items="PROVIDERS" variant="card" :ui="{ fieldset: 'grid sm:grid-cols-2 gap-2' }" />
    </UFormField>

    <div v-if="form.provider === 'chatgpt'" class="rounded-md border border-default p-3 space-y-3 text-sm">
      <template v-if="chatgpt?.connected">
        <p>Conectado como <b>{{ chatgpt.email }}</b>. La IA de esta app usa tu plan de ChatGPT.</p>
        <div class="flex flex-wrap gap-2">
          <UButton label="Gestionar uso" to="https://chatgpt.com/settings/usage" target="_blank" icon="i-lucide-external-link" size="sm" color="neutral" variant="outline" />
          <UButton label="Cerrar sesión" size="sm" color="neutral" variant="ghost" @click="logout" />
          <UButton label="Otra cuenta" size="sm" color="neutral" variant="ghost" @click="connect(true)" />
        </div>
      </template>
      <template v-else>
        <p class="text-muted">
          Usa tu plan de ChatGPT en vez de una clave de API. La sesión se guarda en este contenedor, no en el navegador.
        </p>
        <div class="flex flex-wrap gap-2">
          <UButton label="Continuar con ChatGPT" color="neutral" :disabled="!here" @click="connect()" />
          <UButton v-if="chatgpt?.registered" label="Otra cuenta" color="neutral" variant="ghost" :disabled="!here" @click="connect(true)" />
        </div>
        <p v-if="!here" class="text-warning">
          Para conectar ChatGPT, abre la app en este ordenador: http://localhost:{{ port }}
        </p>
      </template>
    </div>

    <template v-else>
      <div v-if="form.provider === 'bob'" class="rounded-md border border-default p-3 space-y-3 text-sm">
        <p class="text-muted">
          Bob no tiene una API para la app: un pequeño puente en este ordenador le pasa las peticiones a Bob Shell, con tu cuenta.
        </p>
        <ol class="list-decimal pl-5 space-y-3">
          <li>
            Instala <ULink to="https://nodejs.org/es/download" target="_blank" class="underline">Node.js</ULink> (22.15 o posterior) y Bob Shell:
            <code class="text-xs">npm install -g @ibm/bob</code>
            (<ULink to="https://bob.ibm.com/docs/shell/getting-started/install-and-setup" target="_blank" class="underline">guía de IBM</ULink>).
          </li>
          <li class="space-y-2">
            <p>En una terminal, descarga y arranca el puente; déjala abierta mientras uses la IA:</p>
            <div class="flex items-start gap-1">
              <pre class="flex-1 whitespace-pre-wrap break-all rounded bg-elevated p-2 text-xs select-all"><code>{{ bridge }}</code></pre>
              <UButton icon="i-lucide-copy" size="sm" color="neutral" variant="ghost" aria-label="Copiar el comando" @click="copyBridge" />
            </div>
            <p class="text-muted">
              O <ULink to="/bob-bridge.mjs" download="bob-bridge.mjs" external class="underline">descarga bob-bridge.mjs</ULink>
              y ejecuta <code class="text-xs">node bob-bridge.mjs</code> en la carpeta donde lo guardaste.
            </p>
          </li>
          <li>
            La primera vez, Bob abre tu navegador para iniciar sesión con IBM. Cuando la terminal diga «Bob listo.», pulsa «Probar conexión» y «Guardar».
          </li>
        </ol>
        <p class="text-muted">
          Las nóminas y tus preguntas pasan por Bob (IBM) y gastan de tu equipo de Bob. Bob no puede usar las herramientas del Asistente (cotizaciones, renta).
        </p>
      </div>
      <UFormField label="URL de la API" name="url" :hint="form.url ? undefined : 'Opcional'" :description="URLS[form.provider].description">
        <UInput v-model="form.url" type="url" :placeholder="URLS[form.provider].placeholder" class="w-full" />
      </UFormField>
      <UFormField label="Clave de API" name="key">
        <UInput v-model="form.key" type="password" autocomplete="off" :placeholder="KEYS[form.provider]" class="w-full" />
      </UFormField>
    </template>

    <UFormField label="Modelos" name="models" description="El primero es el predeterminado. «Probar conexión» lista los de tu proveedor, o escribe el nombre.">
      <USelectMenu v-model="form.models" :items="choices" multiple create-item placeholder="p. ej. gpt-5-mini, claude-sonnet-5-5" class="w-full" @create="(m: string) => form.models.push(m)" />
    </UFormField>
    <div class="flex gap-2">
      <UButton type="submit" label="Guardar" />
      <UButton
        label="Probar conexión"
        icon="i-lucide-plug"
        color="neutral"
        variant="outline"
        :loading="testing"
        :disabled="form.provider === 'chatgpt' && !chatgpt?.connected"
        @click="test()"
      />
    </div>

    <UModal v-model:open="welcome" title="Estás usando tu plan de ChatGPT" description="La IA de financeBites (leer nóminas y el Asistente) usa ahora tu plan de ChatGPT. Revisa el uso y los límites en los ajustes de ChatGPT.">
      <template #footer>
        <UButton label="Entendido" @click="welcome = false" />
        <UButton label="Gestionar uso" to="https://chatgpt.com/settings/usage" target="_blank" color="neutral" variant="ghost" />
      </template>
    </UModal>
  </UForm>
</template>
