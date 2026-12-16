<script setup lang="ts">
// First run (no account yet): the admin account, the AI and where PDFs go. Afterwards the admin comes back
// here (Cuenta › Servidor) to change the AI or storage. Settings are stored on the server, never in the browser.
definePageMeta({ layout: false, middleware: () => { if (useRuntimeConfig().public.lite) return navigateTo('/') } })
const { t } = useI18n()
useHead({ title: `${t('Configurar')} · FinBites` })
const { refresh } = useAuth()
const toast = useToast()

type Setup = { first: boolean, admin: boolean, settings: null | {
  signup: boolean
  ai: null | { url: string, model: string, hasKey: boolean }
  s3: null | { bucket: string, region: string, endpoint: string, accessKey: string, hasSecret: boolean }
  banking: null | { appId: string, hasKey: boolean }
} }
const { data } = await useFetch<Setup>('/api/auth/setup')
const first = computed(() => Boolean(data.value?.first))
const stored = data.value?.settings

const form = reactive({
  name: '', email: '', password: '',
  ai: { url: stored?.ai?.url || '', key: '', model: stored?.ai?.model || '' },
  storage: stored?.s3 ? 's3' : 'db',
  s3: { bucket: '', region: 'us-east-1', endpoint: '', accessKey: '', secretKey: '', ...stored?.s3 },
  signup: Boolean(stored?.signup),
  banking: { appId: stored?.banking?.appId || '', key: '' }
})
const storageItems = [
  { value: 'db', label: t('En la base de datos'), description: t('MongoDB, en este mismo servidor. No necesitas nada más.') },
  { value: 's3', label: t('En un bucket S3'), description: t('AWS S3, Cloudflare R2, MinIO, RustFS… El bucket puede ser privado: la app sirve los PDF.') }
]

const models = ref<string[]>([])
const aiStatus = ref<{ ok: boolean, text: string } | null>(null)
const testing = ref(false)
async function testAi() {
  testing.value = true
  aiStatus.value = null
  try {
    models.value = (await $fetch<{ models: string[] }>('/api/auth/setup-models', { method: 'POST', body: { url: form.ai.url, key: form.ai.key } })).models
    if (!form.ai.model && models.value.length) form.ai.model = models.value[0]!
    aiStatus.value = { ok: true, text: models.value.length ? t('Conectado: {n} modelos', { n: models.value.length }) : t('Conectado (no lista modelos: escribe el nombre)') }
  } catch (e) {
    aiStatus.value = { ok: false, text: errorMessage(e) }
  } finally {
    testing.value = false
  }
}

const error = ref('')
const saving = ref(false)
async function save() {
  saving.value = true
  error.value = ''
  try {
    const { storage, s3, banking, ...rest } = form
    await $fetch('/api/auth/setup', { method: 'POST', body: { ...rest, s3: storage === 's3' ? s3 : null, banking: banking.appId ? banking : null } })
    form.banking.key = ''
    if (!first.value) return toast.add({ title: t('Guardado'), color: 'success', icon: 'i-lucide-check' })
    await refresh()
    await navigateTo('/')
  } catch (e) {
    error.value = errorMessage(e)
  } finally {
    saving.value = false
  }
}
</script>

<template>
  <div class="min-h-dvh bg-(--app-canvas) px-4 pt-[max(2.5rem,var(--safe-top))] pb-[max(2.5rem,var(--safe-bottom))]">
    <div class="max-w-xl mx-auto space-y-6">
      <AppLogo class="justify-center text-lg" />
      <div class="text-center space-y-1">
        <h1 class="display text-3xl text-highlighted">
          {{ first ? t('Configura FinBites') : t('Ajustes del servidor') }}
        </h1>
        <p class="text-muted">
          {{ first ? t('Solo esta vez. Podrás cambiar la IA y el almacenamiento más adelante.') : t('Para todas las cuentas de este servidor.') }}
        </p>
      </div>

      <UAlert v-if="!first && !data?.admin" color="warning" variant="subtle" icon="i-lucide-lock" :title="t('Solo la cuenta que configuró este servidor puede cambiar estos ajustes.')" />

      <UForm v-else :state="form" class="space-y-4" @submit="save">
        <UPageCard v-if="first" :title="t('Tu cuenta')" :description="t('La cuenta administradora: la única que puede volver a esta página.')" variant="outline">
          <UFormField :label="t('Nombre')" name="name">
            <UInput v-model="form.name" autocomplete="name" class="w-full" />
          </UFormField>
          <UFormField :label="t('Email')" name="email" required>
            <UInput v-model="form.email" type="email" autocomplete="email" required class="w-full" />
          </UFormField>
          <UFormField :label="t('Contraseña')" name="password" :hint="t('Mínimo 8 caracteres')" required>
            <UInput v-model="form.password" type="password" autocomplete="new-password" minlength="8" required class="w-full" />
          </UFormField>
        </UPageCard>

        <UPageCard :title="t('IA')" :description="t('Lee tus nóminas y responde en el Asistente. Cualquier API compatible con OpenAI: OpenAI, OpenRouter, LiteLLM, Ollama, LM Studio…')" variant="outline">
          <UFormField :label="t('URL base')" name="ai.url" :hint="t('Opcional')" :help="t('Sin IA puedes entrar e importar nóminas en JSON, pero no leer PDF.')">
            <UInput v-model="form.ai.url" type="url" placeholder="https://api.openai.com/v1" class="w-full" />
          </UFormField>
          <template v-if="form.ai.url">
            <UFormField :label="t('API key')" name="ai.key">
              <UInput v-model="form.ai.key" type="password" autocomplete="off" :placeholder="stored?.ai?.hasKey ? t('Guardada (déjala vacía para mantenerla)') : t('Vacía si tu servidor no la pide')" class="w-full" />
            </UFormField>
            <UFormField :label="t('Modelo')" name="ai.model" required>
              <div class="flex gap-2">
                <UInput v-model="form.ai.model" list="setup-models" placeholder="gpt-4o-mini" required class="flex-1" />
                <UButton :label="t('Probar conexión')" color="neutral" variant="outline" icon="i-lucide-plug" :loading="testing" @click="testAi" />
              </div>
              <datalist id="setup-models">
                <option v-for="m in models" :key="m" :value="m" />
              </datalist>
            </UFormField>
            <UAlert v-if="aiStatus" :color="aiStatus.ok ? 'success' : 'error'" variant="subtle" :icon="aiStatus.ok ? 'i-lucide-check' : 'i-lucide-circle-alert'" :title="aiStatus.text" />
          </template>
        </UPageCard>

        <UPageCard :title="t('Dónde guardar los PDF')" variant="outline">
          <URadioGroup v-model="form.storage" :items="storageItems" />
          <template v-if="form.storage === 's3'">
            <div class="grid sm:grid-cols-2 gap-4">
              <UFormField label="Bucket" name="s3.bucket" required>
                <UInput v-model="form.s3.bucket" required class="w-full" />
              </UFormField>
              <UFormField :label="t('Región')" name="s3.region">
                <UInput v-model="form.s3.region" placeholder="us-east-1" class="w-full" />
              </UFormField>
            </div>
            <UFormField label="Endpoint" name="s3.endpoint" :help="t('Vacío para AWS S3. R2: https://<cuenta>.r2.cloudflarestorage.com; MinIO o RustFS: su URL.')">
              <UInput v-model="form.s3.endpoint" type="url" placeholder="https://s3.example.com" class="w-full" />
            </UFormField>
            <div class="grid sm:grid-cols-2 gap-4">
              <UFormField label="Access key" name="s3.accessKey" required>
                <UInput v-model="form.s3.accessKey" autocomplete="off" required class="w-full" />
              </UFormField>
              <UFormField label="Secret key" name="s3.secretKey" :required="!stored?.s3?.hasSecret">
                <UInput v-model="form.s3.secretKey" type="password" autocomplete="off" :placeholder="stored?.s3?.hasSecret ? t('Guardada') : ''" :required="!stored?.s3?.hasSecret" class="w-full" />
              </UFormField>
            </div>
          </template>
        </UPageCard>

        <UPageCard :title="t('Bancos')" :description="t('Para que cada cuenta conecte sus bancos (solo lectura) con Enable Banking. Opcional: sin esto se pueden importar extractos.')" variant="outline">
          <EbAppFields v-model:app-id="form.banking.appId" v-model:pem="form.banking.key" :has-key="stored?.banking?.hasKey && stored.banking.appId === form.banking.appId" />
        </UPageCard>

        <UPageCard :title="t('Otras cuentas')" variant="outline">
          <USwitch v-model="form.signup" :label="t('Permitir que otras personas creen su cuenta')" :description="t('Cada cuenta ve solo sus nóminas y usa la IA de este servidor.')" />
        </UPageCard>

        <UAlert v-if="error" color="error" variant="subtle" icon="i-lucide-circle-alert" :title="error" />
        <UButton type="submit" block size="lg" :label="first ? t('Crear cuenta y empezar') : t('Guardar')" :loading="saving" />
      </UForm>
    </div>
  </div>
</template>
