<script setup lang="ts">
const open = defineModel<boolean>('open', { default: false })
const { refresh } = usePayslips()
const api = usePayslipApi()
const { lite } = useRuntimeConfig().public
const toast = useToast()
const models = useModels()
const model = ref<string>()
watchEffect(() => { model.value ??= models.value[0] })

type Job = { name: string, state: 'waiting' | 'working' | 'done' | 'skipped' | 'error', message?: string }
const ICONS = { waiting: 'i-lucide-clock', working: 'i-lucide-loader-circle', done: 'i-lucide-circle-check', skipped: 'i-lucide-circle-minus', error: 'i-lucide-circle-x' }
const pdfs = ref<File[]>([])
const json = ref<File | null>(null)
const jobs = ref<Job[]>([])
const finished = computed(() => jobs.value.filter(j => !['waiting', 'working'].includes(j.state)).length)
const busy = computed(() => finished.value < jobs.value.length)
const tab = ref('pdf')

// Files dropped anywhere in the app (layouts/default.vue): PDFs to the list, a JSON backup to its tab.
const dropped = useState<File[]>('dropped', () => [])
watch(dropped, (files) => {
  if (!files.length) return
  const isPdf = (f: File) => f.type === 'application/pdf' || /\.pdf$/i.test(f.name)
  const backup = files.find(f => f.type === 'application/json' || /\.json$/i.test(f.name))
  pdfs.value = [...pdfs.value, ...files.filter(isPdf)]
  if (backup) json.value = backup
  tab.value = files.some(isPdf) ? 'pdf' : backup ? 'json' : tab.value
  const others = files.filter(f => !isPdf(f) && f !== backup).length
  if (others) toast.add({ title: `${others} archivo${others > 1 ? 's' : ''} ignorado${others > 1 ? 's' : ''}`, description: 'Solo PDF o una copia JSON.', color: 'warning', icon: 'i-lucide-file-x' })
  dropped.value = []
})

async function processPdfs() {
  const queue = pdfs.value.map(file => ({ file, job: reactive<Job>({ name: file.name, state: 'waiting' }) }))
  jobs.value = queue.map(q => q.job)
  pdfs.value = []
  const worker = async () => {
    for (let q = queue.shift(); q; q = queue.shift()) {
      q.job.state = 'working'
      try {
        const p = await api.upload(q.file, model.value)
        Object.assign(q.job, { state: 'done', message: `${periodLabel(p)} · ${p.status === 'ok' ? 'cuadra' : 'revisar'}` })
      } catch (e: any) {
        // 409: this PDF, or another one for the same payslip, is already stored. Nothing uploaded.
        Object.assign(q.job, { state: e?.statusCode === 409 ? 'skipped' : 'error', message: errorMessage(e) })
      }
    }
  }
  await Promise.all([worker(), worker(), worker()])
  await refresh()
  const count = (s: Job['state']) => jobs.value.filter(j => j.state === s).length
  const [ok, skipped] = [count('done'), count('skipped')]
  toast.add({
    title: `${ok} de ${jobs.value.length} nóminas procesadas`,
    description: skipped ? `${skipped} ya tenían PDF y no se han subido. Para cambiarlo, usa «PDF › Reemplazar» en la nómina.` : undefined,
    color: ok === jobs.value.length ? 'success' : 'warning', icon: 'i-lucide-file-check'
  })
}

const importing = ref(false)
async function importJson() {
  if (!json.value) return
  importing.value = true
  try {
    const r = await api.importRows(JSON.parse(await json.value.text()))
    await refresh()
    toast.add({ title: `${r.imported} nóminas importadas`, description: r.skipped ? `${r.skipped} ya estaban` : undefined, color: 'success', icon: 'i-lucide-check' })
    json.value = null
    open.value = false
  } catch (e) {
    toast.add({ title: e instanceof SyntaxError ? 'El archivo no es un JSON válido' : errorMessage(e), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    importing.value = false
  }
}

const tabs = [
  { label: 'PDF', icon: 'i-lucide-file-text', slot: 'pdf' as const, value: 'pdf' },
  { label: 'JSON', icon: 'i-lucide-braces', slot: 'json' as const, value: 'json' }
]
// Read again on each open: Ajustes may have changed it.
const chatgpt = computed(() => open.value && lite && readAi().provider === 'chatgpt')
</script>

<template>
  <UModal v-model:open="open" title="Subir nóminas" description="La IA lee cada PDF y comprueba que bruto − deducciones = líquido." :dismissible="!busy">
    <template #body>
      <UTabs v-model="tab" :items="tabs" variant="link" class="w-full">
        <template #pdf>
          <div class="space-y-4 pt-2">
            <UAlert
              v-if="lite && !models.length"
              color="warning"
              variant="subtle"
              icon="i-lucide-key-round"
              title="Conecta tu IA para leer los PDF"
              description="Elige tu IA (OpenAI, Anthropic, LiteLLM, ChatGPT o IBM Bob) y un modelo en Ajustes. Importar un JSON no la necesita."
              :actions="[{ label: 'Ir a Ajustes', to: '/ajustes', color: 'warning', variant: 'outline', onClick: () => { open = false } }]"
            />
            <UFileUpload
              v-model="pdfs"
              multiple
              accept="application/pdf"
              layout="list"
              icon="i-lucide-file-up"
              label="Arrastra tus nóminas aquí"
              description="PDF, hasta 10 MB cada una. Puedes subir muchas a la vez."
              class="w-full min-h-40"
            />
            <UFormField label="Modelo" :description="chatgpt ? 'Usando tu plan de ChatGPT. Uno más potente si alguna nómina no cuadra.' : 'Uno más potente si alguna nómina no cuadra.'">
              <USelect v-model="model" :items="models" class="w-full" />
            </UFormField>

            <div v-if="jobs.length" class="space-y-2">
              <UProgress :model-value="finished" :max="jobs.length" size="sm" />
              <ul class="max-h-56 overflow-y-auto divide-y divide-default text-sm" aria-live="polite">
                <li v-for="j in jobs" :key="j.name" class="flex items-center gap-2 py-1.5">
                  <UIcon
                    :name="ICONS[j.state]"
                    class="size-4 shrink-0"
                    :class="{ 'animate-spin text-primary': j.state === 'working', 'text-success': j.state === 'done', 'text-warning': j.state === 'skipped', 'text-error': j.state === 'error', 'text-dimmed': j.state === 'waiting' }"
                  />
                  <span class="truncate flex-1">{{ j.name }}</span>
                  <span class="text-xs text-muted truncate max-w-48" :title="j.message">{{ j.message }}</span>
                </li>
              </ul>
            </div>

            <UButton block icon="i-lucide-sparkles" :label="busy ? 'Procesando…' : `Procesar ${pdfs.length || ''} PDF`" :loading="busy" :disabled="!pdfs.length" @click="processPdfs" />
          </div>
        </template>

        <template #json>
          <div class="space-y-4 pt-2">
            <UFileUpload v-model="json" accept="application/json,.json" icon="i-lucide-braces" label="Copia de seguridad JSON" description="Del panel «Mi nómina» o exportada desde financeBites." class="w-full min-h-40" />
            <UButton block icon="i-lucide-import" label="Importar" :loading="importing" :disabled="!json" @click="importJson" />
          </div>
        </template>
      </UTabs>
    </template>
  </UModal>
</template>
