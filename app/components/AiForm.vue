<script setup lang="ts">
// Lite only: the user's own AI. In Ajustes and in the first-run setup (layouts/default.vue).
const emit = defineEmits<{ saved: [] }>()
const toast = useToast()
const models = useModels()
const route = useRoute()
const router = useRouter()
const { t, dateLocale } = useI18n()

const form = reactive(readAi())
const available = ref<string[]>([])
// The provider's order, typed names after: the list must not reorder as models are picked.
const choices = computed(() => [...new Set([...available.value, ...form.models])])
const testing = ref(false)
// `hint`, not `description`: the label slot draws both, beside the icon.
const PROVIDERS = [
  { label: 'OpenAI', hint: t('O compatible: OpenRouter, Ollama, LM Studio…'), icon: 'i-lucide-sparkles', value: 'openai' },
  { label: 'Anthropic', hint: t('Claude, con tu clave de API'), icon: 'i-lucide-asterisk', value: 'anthropic' },
  { label: 'LiteLLM', hint: t('Tu proxy LiteLLM'), icon: 'i-lucide-server', value: 'litellm' },
  { label: 'ChatGPT', hint: t('Tu plan de ChatGPT, sin clave'), icon: 'i-lucide-message-circle', value: 'chatgpt' },
  { label: 'IBM Bob', hint: t('Tu cuenta de Bob, con Bob Shell'), icon: 'i-lucide-terminal', value: 'bob' }
]
const URLS = {
  openai: { placeholder: 'https://api.openai.com/v1', description: t('Vacía para la de OpenAI. Ollama en tu Mac, desde Docker: http://host.docker.internal:11434/v1') },
  anthropic: { placeholder: 'https://api.anthropic.com/v1', description: t('Vacía para la de Anthropic.') },
  litellm: { placeholder: 'http://host.docker.internal:4000', description: t('Vacía para un LiteLLM en tu Mac, en el puerto 4000.') },
  chatgpt: { placeholder: '', description: '' },
  bob: { placeholder: 'http://host.docker.internal:4001', description: t('FinBites lo busca solo en el puerto 4001 de este ordenador. En otro puerto: http://localhost:<puerto> (desde Docker, http://host.docker.internal:<puerto>).') }
}
const KEYS = { openai: 'sk-…', anthropic: 'sk-ant-…', litellm: t('Clave de LiteLLM'), chatgpt: '', bob: t('La KEY con la que arrancaste el puente') }
// The Bob bridge (public/bob-bridge.mjs) runs on this machine, where Bob Shell is signed in; this app serves it.
const install = 'npm install -g @ibm/bob'
const bridge = `curl -fsSO ${location.origin}/bob-bridge.mjs && node bob-bridge.mjs`
const copied = ref('')
const copy = (text: string) => navigator.clipboard.writeText(text).then(
  () => { copied.value = text; setTimeout(() => copied.value === text && (copied.value = ''), 2000) },
  () => toast.add({ title: t('No se pudo copiar: selecciónalo y cópialo'), color: 'error', icon: 'i-lucide-circle-alert' })
)
// Bob's URL and key are rarely needed: folded away unless already set.
const advanced = ref(!!(form.url || form.key))
const current = () => ({ ...form, url: form.url.trim(), key: form.key.trim(), models: [...form.models] })
// Models, URL and key belong to a provider: another's would fail, unseen under Bob's fold.
watch(() => form.provider, () => { available.value = []; form.models = []; form.url = ''; form.key = '' })

// Bob: while it's picked, the server looks for the bridge every 3 s (api/lite/bob.get.ts). It shows how Bob is
// doing, with the bridge's log, and fills in where the bridge answered and its one model.
type Bridge = { url: string, status: 'offline' | 'starting' | 'signing-in' | 'ready' | 'error', error: string, log: { at: string, text: string, error: boolean }[] }
const BOB = {
  'offline': { title: t('Esperando al puente'), hint: t('Arráncalo (paso 2): aquí verás cuándo Bob está listo.'), color: 'neutral', icon: 'i-lucide-unplug' },
  'starting': { title: t('Bob está arrancando'), hint: t('La primera vez tarda un par de minutos.'), color: 'info', icon: 'i-lucide-loader-circle' },
  'signing-in': { title: t('Inicia sesión con IBM'), hint: t('Bob ha abierto tu navegador: sigue los pasos allí.'), color: 'warning', icon: 'i-lucide-log-in' },
  'ready': { title: t('Bob listo'), hint: t('Pulsa «Guardar».'), color: 'success', icon: 'i-lucide-circle-check' },
  'error': { title: t('Bob no responde'), hint: t('Corrígelo y pulsa «Probar conexión» para reintentar.'), color: 'error', icon: 'i-lucide-circle-x' }
} as const
const bob = ref<Bridge>()
let polls = 0
let timer: ReturnType<typeof setTimeout> | undefined
async function poll(run = ++polls) {
  clearTimeout(timer)
  if (form.provider !== 'bob') return (bob.value = undefined)
  const b = await $fetch<Bridge>('/api/lite/bob', { headers: aiHeaders(current()) })
    .catch((e): Bridge => ({ url: '', status: 'error', error: errorMessage(e), log: [] }))
  if (run !== polls || form.provider !== 'bob') return // superseded, or another provider now
  bob.value = b
  if (b.status !== 'offline' && !form.url.trim()) form.url = b.url
  if (b.status === 'ready' && !form.models.length) {
    available.value = ['bob']
    form.models = ['bob']
  }
  timer = setTimeout(() => poll(), 3000)
}
watch(() => form.provider, () => poll(), { immediate: true })
onBeforeUnmount(() => { polls++; clearTimeout(timer) })

async function test(quiet = false) {
  testing.value = true
  try {
    available.value = await $fetch<string[]>('/api/lite/models', { headers: aiHeaders(current()) })
    if ((form.provider === 'chatgpt' || form.provider === 'bob') && !form.models.length && available.value[0]) form.models = [available.value[0]]
    if (!quiet) toast.add({ title: t('Conexión correcta'), description: t('{n} modelos disponibles: elige en «Modelo».', { n: available.value.length }), color: 'success', icon: 'i-lucide-plug' })
  } catch (e) {
    available.value = []
    advanced.value = true // Bob: the URL field and its "Sin Docker" hint
    toast.add({ title: errorMessage(e), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    testing.value = false
  }
}

function save() {
  const s = current()
  if (s.provider === 'chatgpt' && !chatgpt.value?.connected) return toast.add({ title: t('Conecta tu cuenta de ChatGPT'), color: 'error', icon: 'i-lucide-circle-alert' })
  if (!s.models.length) return toast.add({ title: t('Elige un modelo'), description: t('«Probar conexión» lista los de tu proveedor.'), color: 'error', icon: 'i-lucide-circle-alert' })
  writeAi(s)
  models.value = s.models
  toast.add({ title: t('Ajustes guardados'), color: 'success', icon: 'i-lucide-check' })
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
    title: t('Sesión de ChatGPT cerrada'),
    description: revoked ? undefined : t('OpenAI no confirmó el cierre: desconecta FinBites en los ajustes de ChatGPT.'),
    color: revoked ? 'success' : 'warning', icon: 'i-lucide-log-out'
  })
  available.value = []
  form.models = []
  await loadChatgpt()
}

// Back from the sign-in (server/utils/chatgpt.ts): ?chatgpt=new|ok|noplan|denied|error.
const welcome = ref(route.query.chatgpt === 'new')
const RESULTS: Record<string, Parameters<typeof toast.add>[0]> = {
  ok: { title: t('Conectado con ChatGPT'), color: 'success', icon: 'i-lucide-check' },
  noplan: { title: t('Conectado, pero sin permiso para usar tu plan'), description: t('Vuelve a conectar y acepta usar tu plan de ChatGPT.'), color: 'warning', icon: 'i-lucide-circle-alert' },
  denied: { title: t('Inicio de sesión cancelado'), color: 'neutral', icon: 'i-lucide-circle-minus' },
  error: { title: t('No se pudo conectar con ChatGPT'), description: serverText(String(route.query.why || ''), t), color: 'error', icon: 'i-lucide-circle-alert' }
}
const result = RESULTS[String(route.query.chatgpt)]
if (result) toast.add(result)
if (route.query.chatgpt) router.replace({ query: {} })
</script>

<template>
  <UForm :state="form" class="min-w-0 space-y-6 text-sm" @submit="save">
    <URadioGroup
      v-model="form.provider"
      :legend="t('Proveedor')"
      :items="PROVIDERS"
      variant="table"
      indicator="end"
      :ui="{
        fieldset: 'min-w-0',
        legend: 'mb-3 font-semibold text-highlighted',
        item: 'group items-center has-data-[state=checked]:z-[1]',
        wrapper: 'min-w-0'
      }"
    >
      <template #label="{ item }">
        <span class="flex items-center gap-3">
          <span class="grid size-9 shrink-0 place-items-center rounded-md bg-elevated text-muted ring ring-inset ring-default group-has-data-[state=checked]:bg-primary/15 group-has-data-[state=checked]:text-primary group-has-data-[state=checked]:ring-primary/25">
            <UIcon :name="item.icon" class="size-[18px]" />
          </span>
          <span class="min-w-0">
            <span class="block text-highlighted">{{ item.label }}</span>
            <span class="block font-normal text-muted">{{ item.hint }}</span>
          </span>
        </span>
      </template>
    </URadioGroup>

    <section v-if="form.provider === 'chatgpt'" class="space-y-3">
      <h3 class="font-semibold text-highlighted">{{ t('Tu cuenta de ChatGPT') }}</h3>
      <div class="space-y-4 rounded-lg border border-default bg-default p-4">
        <template v-if="chatgpt?.connected">
          <div class="flex items-center gap-3">
            <span class="grid size-9 shrink-0 place-items-center rounded-full bg-success/10 text-success">
              <UIcon name="i-lucide-check" class="size-5" />
            </span>
            <div class="min-w-0">
              <p class="font-medium text-highlighted">{{ t('Conectado') }}</p>
              <p class="truncate text-muted">{{ chatgpt.email }}</p>
            </div>
          </div>
          <p class="text-muted">{{ t('La IA de esta app usa tu plan de ChatGPT.') }}</p>
          <div class="flex flex-wrap gap-2">
            <UButton :label="t('Gestionar uso')" to="https://chatgpt.com/settings/usage" target="_blank" trailing-icon="i-lucide-external-link" size="sm" color="neutral" variant="outline" />
            <UButton :label="t('Otra cuenta')" size="sm" color="neutral" variant="ghost" @click="connect(true)" />
            <UButton :label="t('Cerrar sesión')" icon="i-lucide-log-out" size="sm" color="neutral" variant="ghost" @click="logout" />
          </div>
        </template>
        <template v-else>
          <p class="text-muted">{{ t('Inicia sesión con tu cuenta de ChatGPT: la IA usa tu plan, sin clave de API.') }}</p>
          <div class="flex flex-wrap gap-2">
            <UButton :label="t('Continuar con ChatGPT')" icon="i-lucide-log-in" color="neutral" :disabled="!here" @click="connect()" />
            <UButton v-if="chatgpt?.registered" :label="t('Otra cuenta')" color="neutral" variant="ghost" :disabled="!here" @click="connect(true)" />
          </div>
          <UAlert
            v-if="!here"
            icon="i-lucide-monitor"
            color="warning"
            variant="subtle"
            :description="t('Para conectar ChatGPT, abre la app en este ordenador: {url}', { url: `http://localhost:${port}` })"
          />
        </template>
      </div>
    </section>

    <section v-else class="space-y-3">
      <h3 class="font-semibold text-highlighted">{{ form.provider === 'bob' ? t('Prepara Bob Shell') : t('Conexión') }}</h3>

      <div v-if="form.provider === 'bob'" class="space-y-4 rounded-lg border border-default bg-default p-4">
        <p class="text-muted">
          {{ t('Bob no tiene una API para la app: un pequeño puente en este ordenador le pasa las peticiones a Bob Shell, con tu cuenta.') }}
        </p>
        <ol class="space-y-4">
          <li class="flex gap-3">
            <span class="grid size-5 shrink-0 place-items-center rounded-full bg-primary/10 text-xs font-semibold text-primary">1</span>
            <div class="min-w-0 flex-1 space-y-2">
              <p class="text-muted">
                <b class="font-medium text-highlighted">{{ t('Instala Bob Shell.') }}</b>
                <I18nText k="Necesita {node} 22.15 o posterior ({guide}).">
                  <template #node><ULink to="https://nodejs.org/es/download" target="_blank" class="underline">Node.js</ULink></template>
                  <template #guide><ULink to="https://bob.ibm.com/docs/shell/getting-started/install-and-setup" target="_blank" class="underline">{{ t('guía de IBM') }}</ULink></template>
                </I18nText>
              </p>
              <div class="flex items-start gap-1 rounded-md bg-elevated ps-3 pe-1 font-mono text-xs ring ring-inset ring-default">
                <code class="min-w-0 flex-1 py-2 wrap-anywhere">{{ install }}</code>
                <UButton :icon="copied === install ? 'i-lucide-check' : 'i-lucide-copy'" size="xs" color="neutral" variant="ghost" class="my-1" :aria-label="t('Copiar el comando')" @click="copy(install)" />
              </div>
            </div>
          </li>
          <li class="flex gap-3">
            <span class="grid size-5 shrink-0 place-items-center rounded-full bg-primary/10 text-xs font-semibold text-primary">2</span>
            <div class="min-w-0 flex-1 space-y-2">
              <p class="text-muted">
                <I18nText k="{start} en una terminal y déjala abierta mientras uses la IA.">
                  <template #start><b class="font-medium text-highlighted">{{ t('Arranca el puente') }}</b></template>
                </I18nText>
              </p>
              <div class="flex items-start gap-1 rounded-md bg-elevated ps-3 pe-1 font-mono text-xs ring ring-inset ring-default">
                <code class="min-w-0 flex-1 py-2 wrap-anywhere">{{ bridge }}</code>
                <UButton :icon="copied === bridge ? 'i-lucide-check' : 'i-lucide-copy'" size="xs" color="neutral" variant="ghost" class="my-1" :aria-label="t('Copiar el comando')" @click="copy(bridge)" />
              </div>
              <p class="text-xs text-muted">
                <I18nText k="O {download} y ejecuta {command} en su carpeta.">
                  <template #download><ULink to="/bob-bridge.mjs" download="bob-bridge.mjs" external class="underline">{{ t('descarga bob-bridge.mjs') }}</ULink></template>
                  <template #command><code class="font-mono">node bob-bridge.mjs</code></template>
                </I18nText>
              </p>
            </div>
          </li>
          <li class="flex gap-3">
            <span class="grid size-5 shrink-0 place-items-center rounded-full bg-primary/10 text-xs font-semibold text-primary">3</span>
            <p class="min-w-0 flex-1 text-muted">
              <b class="font-medium text-highlighted">{{ t('Inicia sesión con IBM.') }}</b> {{ t('La primera vez, Bob abre tu navegador. Aquí debajo verás cuándo está listo.') }}
            </p>
          </li>
        </ol>
        <div v-if="bob" class="space-y-2">
          <UAlert
            :title="BOB[bob.status].title"
            :description="[bob.error.replace(/[^.!?]$/, '$&.'), bob.status === 'ready' ? t('En {url}.', { url: bob.url }) : '', BOB[bob.status].hint].filter(Boolean).join(' ')"
            :color="BOB[bob.status].color"
            :icon="BOB[bob.status].icon"
            variant="subtle"
            :ui="{ icon: bob.status === 'starting' ? 'animate-spin' : '', description: 'wrap-anywhere' }"
            aria-live="polite"
          />
          <details v-if="bob.log.length" class="text-xs">
            <summary class="cursor-pointer select-none text-muted">{{ t('Registro del puente') }}</summary>
            <ol class="mt-2 max-h-48 space-y-0.5 overflow-y-auto rounded-md bg-elevated p-2 font-mono ring ring-inset ring-default">
              <li v-for="(l, i) in [...bob.log].reverse()" :key="i" class="wrap-anywhere" :class="l.error ? 'text-error' : 'text-muted'">
                <time :datetime="l.at" class="text-dimmed">{{ new Date(l.at).toLocaleTimeString(dateLocale) }}</time> {{ l.text }}
              </li>
            </ol>
          </details>
        </div>
        <p class="flex gap-2 border-t border-default pt-3 text-xs text-muted">
          <UIcon name="i-lucide-info" class="mt-px size-4 shrink-0" />
          {{ t('Las nóminas y tus preguntas pasan por Bob (IBM) y gastan de tu equipo de Bob. Bob no puede usar las herramientas del Asistente (cotizaciones, renta).') }}
        </p>
      </div>

      <UButton
        v-if="form.provider === 'bob'"
        :label="t('Puente en otro puerto u ordenador')"
        :trailing-icon="advanced ? 'i-lucide-chevron-up' : 'i-lucide-chevron-down'"
        size="sm"
        color="neutral"
        variant="link"
        class="px-0"
        :aria-expanded="advanced"
        @click="advanced = !advanced"
      />
      <div v-show="form.provider !== 'bob' || advanced" class="space-y-4">
        <UFormField :label="form.provider === 'bob' ? t('Clave del puente') : t('Clave de API')" name="key" :hint="['litellm', 'bob'].includes(form.provider) ? t('Opcional') : undefined">
          <UInput v-model="form.key" type="password" autocomplete="off" :placeholder="KEYS[form.provider]" class="w-full" />
        </UFormField>
        <UFormField :label="form.provider === 'bob' ? t('URL del puente') : t('URL de la API')" name="url" :hint="t('Opcional')" :description="URLS[form.provider].description" :ui="{ description: 'break-words' }">
          <UInput v-model="form.url" type="url" :placeholder="URLS[form.provider].placeholder" class="w-full" />
        </UFormField>
      </div>
    </section>

    <section class="space-y-3">
      <h3 class="font-semibold text-highlighted">{{ t('Modelo') }}</h3>
      <UFormField name="models" :description="t('El primero es el predeterminado. «Probar conexión» lista los de tu proveedor; también puedes escribir el nombre.')">
        <div class="flex flex-col gap-2 sm:flex-row">
          <USelectMenu v-model="form.models" :items="choices" multiple create-item :placeholder="t('p. ej. {models}', { models: 'gpt-5-mini, claude-sonnet-5-5' })" class="min-w-0 flex-1" @create="(m: string) => form.models.push(m)" />
          <UButton
            :label="t('Probar conexión')"
            icon="i-lucide-plug"
            color="neutral"
            variant="outline"
            class="justify-center"
            :loading="testing"
            :disabled="form.provider === 'chatgpt' && !chatgpt?.connected"
            @click="test()"
          />
        </div>
      </UFormField>
      <p v-if="available.length" class="flex items-center gap-1.5 text-success">
        <UIcon name="i-lucide-circle-check" class="size-4 shrink-0" />
        {{ t('Conectado: {n} modelos disponibles', { n: available.length }) }}
      </p>
    </section>

    <div class="flex flex-wrap items-center justify-between gap-3 border-t border-default pt-4">
      <p class="flex min-w-0 flex-1 basis-64 gap-2 text-xs text-muted">
        <UIcon name="i-lucide-lock" class="mt-px size-3.5 shrink-0" />
        {{ form.provider === 'chatgpt'
          ? t('Tu sesión de ChatGPT se guarda en este servidor; el resto, en este navegador.')
          : t('Se guarda en este navegador. La clave pasa por este servidor hacia tu proveedor en cada petición, sin guardarse en él.') }}
      </p>
      <UButton type="submit" :label="t('Guardar')" icon="i-lucide-check" />
    </div>

    <AppSheet v-model:open="welcome" :title="t('Estás usando tu plan de ChatGPT')" :description="t('La IA de FinBites (leer nóminas y el Asistente) usa ahora tu plan de ChatGPT. Revisa el uso y los límites en los ajustes de ChatGPT.')">
      <template #footer>
        <UButton :label="t('Entendido')" @click="welcome = false" />
        <UButton :label="t('Gestionar uso')" to="https://chatgpt.com/settings/usage" target="_blank" color="neutral" variant="ghost" />
      </template>
    </AppSheet>
  </UForm>
</template>
