<script setup lang="ts">
const open = defineModel<boolean>('open', { default: false })
const { refresh } = usePayslips()
const api = usePayslipApi()
const { lite } = useRuntimeConfig().public
const toast = useToast()
const models = useModels('payslips')
const model = ref<string>()
watchEffect(() => { model.value ??= models.value[0] })

/** The stages of a PDF's reading (Progress), as the dialog names them; the last three also explain it before uploading. */
const STAGES = [
  { stage: 'upload', label: 'Enviar', icon: 'i-lucide-upload', hint: '' },
  { stage: 'text', label: 'Leer', icon: 'i-lucide-scan-text', hint: 'El texto del PDF, sin IBAN ni DNI' },
  { stage: 'ai', label: 'Extraer', icon: 'i-lucide-sparkles', hint: 'La IA saca cada concepto e importe' },
  { stage: 'save', label: 'Comprobar', icon: 'i-lucide-check-check', hint: 'Bruto − deducciones = líquido' }
] as const

type Job = {
  file: File
  model?: string
  state: 'waiting' | 'working' | 'done' | 'skipped' | 'error'
  progress: Progress
  started?: number
  ended?: number
  payslips?: Payslip[]
  error?: { message: string, status: number, problems?: string[], answer?: string }
}
const ICONS = { waiting: 'i-lucide-clock', working: 'i-lucide-loader-circle', done: 'i-lucide-circle-check', skipped: 'i-lucide-circle-minus', error: 'i-lucide-circle-x' }
const TINT = { waiting: 'text-dimmed', working: 'animate-spin text-primary', done: 'text-success', skipped: 'text-muted', error: 'text-error' }

const pdfs = ref<File[]>([])
const json = ref<File | null>(null)
const view = ref<'pdf' | 'json'>('pdf')

// The queue: three PDFs read at a time. It goes on with the dialog closed (it stays mounted in the layout).
const jobs = ref<Job[]>([])
const busy = computed(() => jobs.value.some(j => j.state === 'waiting' || j.state === 'working'))
const finished = computed(() => jobs.value.length - jobs.value.filter(j => j.state === 'waiting' || j.state === 'working').length)
let workers = 0

function enqueue(files: File[]) {
  jobs.value.push(...files.map(file => ({ file, model: model.value, state: 'waiting' as const, progress: { stage: 'upload' as const } })))
  while (workers < 3 && jobs.value.some(j => j.state === 'waiting')) work()
}
async function work() {
  workers++
  for (let j = jobs.value.find(x => x.state === 'waiting'); j; j = jobs.value.find(x => x.state === 'waiting')) await read(j)
  if (!--workers) done()
}
async function read(j: Job) {
  Object.assign(j, { state: 'working', progress: { stage: 'upload' }, started: Date.now(), ended: undefined, error: undefined })
  try {
    j.payslips = await api.upload(j.file, j.model, p => Object.assign(j.progress, p))
    j.state = 'done'
    refresh() // the pages behind fill in as each PDF is read
  } catch (e: any) {
    // 409: this PDF, or another one for the same payslips, is already stored. Nothing uploaded.
    j.state = e?.statusCode === 409 ? 'skipped' : 'error'
    j.error = { message: errorMessage(e), status: e?.statusCode || 0, problems: e?.data?.problems, answer: e?.data?.answer }
  }
  j.ended = Date.now()
}
function retry(j: Job, m = j.model) {
  Object.assign(j, { state: 'waiting', model: m })
  enqueue([])
}
const retryFailed = () => { for (const j of jobs.value) if (j.state === 'error') retry(j) }

function process() {
  enqueue(pdfs.value)
  pdfs.value = []
}

const slips = computed(() => jobs.value.flatMap(j => j.payslips || []))
const counts = computed(() => ({
  ok: slips.value.filter(p => p.status === 'ok').length,
  review: slips.value.filter(p => p.status !== 'ok').length,
  skipped: jobs.value.filter(j => j.state === 'skipped').length,
  failed: jobs.value.filter(j => j.state === 'error').length
}))
const plural = (n: number, one: string, many: string) => `${n} ${n === 1 ? one : many}`

// With the dialog closed, a toast says how it went; with it open, the summary does.
function done() {
  if (open.value) return
  const { failed, skipped, review } = counts.value
  toast.add({
    title: `${plural(slips.value.length, 'nómina leída', 'nóminas leídas')} de ${plural(jobs.value.length, 'PDF', 'PDF')}`,
    description: [failed && plural(failed, 'con error', 'con error'), review && plural(review, 'para revisar', 'para revisar'), skipped && plural(skipped, 'ya estaba', 'ya estaban')].filter(Boolean).join(' · ') || undefined,
    color: failed ? 'error' : review || skipped ? 'warning' : 'success',
    icon: failed ? 'i-lucide-circle-alert' : 'i-lucide-file-check',
    actions: [{ label: 'Ver detalles', color: 'neutral', variant: 'outline', onClick: () => { open.value = true } }]
  })
}
// Closed once it's all done: the next opening starts afresh.
watch(open, (o) => { if (!o && !busy.value) jobs.value = [] })

// ModelSelect's «Conectar IA» opens the provider dialog (default layout): this one steps aside, and comes back
// with the PDFs still chosen once that one closes.
const setup = useState('ai-setup', () => false)
let back = false
watch(setup, (s) => {
  if (s && open.value) [back, open.value] = [true, false]
  else if (!s && back) [back, open.value] = [false, true]
})

// The sidebar's button shows the queue while the dialog is closed (layouts/default.vue).
const status = useState('upload-status', () => '')
watchEffect(() => { status.value = busy.value ? `${finished.value}/${jobs.value.length}` : '' })

// Elapsed time, ticking while anything is read; and a warning before leaving the page halfway (lite loses those PDFs).
const now = ref(Date.now())
let tick: ReturnType<typeof setInterval> | undefined
const leave = (e: BeforeUnloadEvent) => e.preventDefault()
watch(busy, (b) => {
  clearInterval(tick)
  if (b) tick = setInterval(() => { now.value = Date.now() }, 1000)
  if (b) window.addEventListener('beforeunload', leave)
  else window.removeEventListener('beforeunload', leave)
})
onBeforeUnmount(() => { clearInterval(tick); window.removeEventListener('beforeunload', leave) })
const clock = (ms: number) => { const s = Math.max(0, Math.round(ms / 1000)); return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}` }
const elapsed = (j: Job) => j.started ? clock((j.ended ?? now.value) - j.started) : ''

// A failed one keeps the progress it had: where it stopped.
const stageIndex = (j: Job) => STAGES.findIndex(s => s.stage === j.progress.stage)
const stageLabel = (stage: Progress['stage']) => STAGES.find(s => s.stage === stage)!.label

/** What is happening to a PDF right now, in words. */
function activity({ progress: p }: Job) {
  if (p.stage === 'upload') return 'Enviando el PDF…'
  if (p.stage === 'text') return 'Leyendo su texto y ocultando IBAN y DNI…'
  if (p.stage === 'save') return 'Comprobando que cuadra y guardando…'
  if (p.retry?.length) return 'La primera lectura tenía errores: la IA lo intenta de nuevo…'
  if (p.split) return `Buscando dónde empieza cada nómina en sus ${p.pages} páginas…`
  if ((p.parts ?? 1) > 1) return `La IA lee ${p.parts} nóminas: ${p.read ?? 0} de ${p.parts} listas…`
  return `La IA lee ${p.pages === 1 ? 'la página' : `las ${p.pages} páginas`} y extrae cada concepto…`
}

/** The line under a PDF's name. */
function meta(j: Job) {
  if (j.state === 'waiting') return j.error ? 'En cola para reintentar' : 'En cola'
  if (j.state === 'working') return [j.model, elapsed(j)].filter(Boolean).join(' · ')
  if (j.state === 'skipped') return 'No se ha subido: ya estaba'
  if (j.state === 'error') return `Falló en el paso «${stageLabel(j.progress.stage)}» · ${elapsed(j)}`
  return `${plural(j.payslips!.length, 'nómina', 'nóminas')} · ${[j.model, elapsed(j)].filter(Boolean).join(' · ')}`
}

/** What to do about an error. Ajustes exists in lite only. */
function hint(e: NonNullable<Job['error']>) {
  if (e.problems?.length) return 'Lo intentó dos veces. Prueba con un modelo más potente.'
  if (e.status === 422) return 'Usa el PDF original de tu portal de nóminas o, si solo lo tienes escaneado, un modelo que lea PDF.'
  if (e.status === 413) return 'Cada PDF puede ocupar hasta 10 MB.'
  if (e.status === 429) return 'Has subido muchos PDF en poco tiempo. Espera un rato y reinténtalo.'
  if (!e.status) return 'Comprueba tu conexión y reinténtalo.'
  return lite ? 'Comprueba en Ajustes que tu IA está conectada y que el modelo existe, y reinténtalo.' : 'Reinténtalo en un rato o con otro modelo.'
}
const toSettings = (e: NonNullable<Job['error']>) => lite && !e.problems?.length && ![0, 409, 413, 422, 429].includes(e.status)

// Files dropped anywhere in the app (layouts/default.vue): PDFs to the selection, or the queue if it's showing;
// a JSON backup to its view.
const dropped = useState<File[]>('dropped', () => [])
watch(dropped, (files) => {
  if (!files.length) return
  const isPdf = (f: File) => f.type === 'application/pdf' || /\.pdf$/i.test(f.name)
  const backup = files.find(f => f.type === 'application/json' || /\.json$/i.test(f.name))
  const found = files.filter(isPdf)
  if (jobs.value.length) enqueue(found)
  else pdfs.value = [...pdfs.value, ...found]
  if (backup) json.value = backup
  view.value = found.length ? 'pdf' : backup ? 'json' : view.value
  const others = files.filter(f => !isPdf(f) && f !== backup).length
  if (others) toast.add({ title: `${others} archivo${others > 1 ? 's' : ''} ignorado${others > 1 ? 's' : ''}`, description: 'Solo PDF o una copia JSON.', color: 'warning', icon: 'i-lucide-file-x' })
  dropped.value = []
})

const importing = ref(false)
async function importJson() {
  if (!json.value) return
  importing.value = true
  try {
    const r = await api.importRows(JSON.parse(await json.value.text()))
    await refresh()
    toast.add({ title: `${r.imported} nóminas importadas`, description: r.skipped ? `${r.skipped} ya estaban` : undefined, color: 'success', icon: 'i-lucide-check' })
    json.value = null
    view.value = 'pdf'
    open.value = false
  } catch (e) {
    toast.add({ title: e instanceof SyntaxError ? 'El archivo no es un JSON válido' : errorMessage(e), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    importing.value = false
  }
}

// Read again on each open: Ajustes may have changed it.
const chatgpt = computed(() => open.value && lite && readAi().provider === 'chatgpt')
const noAi = computed(() => lite && !models.value.length)
const modelHint = computed(() => noAi.value
  ? 'Conecta tu IA (OpenAI, Anthropic, LiteLLM, ChatGPT o IBM Bob) para leer los PDF. Importar una copia JSON no la necesita.'
  : `${chatgpt.value ? 'Con tu plan de ChatGPT. ' : ''}Si alguna no cuadra, reléela con uno más potente.`)
const title = computed(() => view.value === 'json' ? 'Importar copia JSON' : !jobs.value.length ? 'Subir nóminas' : busy.value ? 'Leyendo nóminas' : 'Nóminas leídas')
const description = computed(() => view.value === 'json'
  ? 'Restaura una copia de seguridad. No usa la IA.'
  : 'Sube los PDF que te da tu empresa: la IA extrae cada nómina y comprueba que cuadra.')
</script>

<template>
  <AppSheet v-model:open="open" :title="title" :description="description" width="sm:max-w-xl" footer="justify-between gap-3">
    <template #body>
      <!-- JSON backup -->
      <div v-if="view === 'json'" class="space-y-3">
        <UFileUpload
          v-model="json"
          accept="application/json,.json"
          icon="i-lucide-braces"
          label="Arrastra aquí tu copia JSON"
          description="Del panel «Mi nómina» o exportada desde financeBites."
          class="w-full min-h-44"
        />
        <p class="flex items-center gap-1.5 text-xs text-muted">
          <UIcon name="i-lucide-info" class="size-3.5 shrink-0" />
          Las nóminas que ya tienes, con el mismo mes e importes, se saltan.
        </p>
      </div>

      <!-- Choosing PDFs -->
      <div v-else-if="!jobs.length" class="space-y-5">
        <UFileUpload
          v-model="pdfs"
          multiple
          accept="application/pdf"
          layout="list"
          icon="i-lucide-file-up"
          label="Arrastra aquí tus nóminas en PDF"
          description="O haz clic para elegirlas. Hasta 10 MB cada una, todas las que quieras."
          class="w-full min-h-44"
        />

        <ol class="grid gap-2 sm:grid-cols-3" aria-label="Cómo se lee cada PDF">
          <li v-for="(s, i) in STAGES.slice(1)" :key="s.stage" class="flex items-start gap-2.5 rounded-lg bg-elevated/60 p-3">
            <span class="flex size-7 shrink-0 items-center justify-center rounded-md bg-primary/10 text-primary">
              <UIcon :name="s.icon" class="size-4" />
            </span>
            <div class="min-w-0">
              <p class="text-xs font-medium text-highlighted">{{ i + 1 }}. {{ s.label }}</p>
              <p class="text-xs text-muted text-pretty">{{ s.hint }}</p>
            </div>
          </li>
        </ol>
        <p class="flex items-center gap-1.5 text-xs text-muted">
          <UIcon name="i-lucide-info" class="size-3.5 shrink-0" />
          Un PDF escaneado (sin texto) se envía entero a la IA, con IBAN y DNI, y necesita un modelo que lea PDF.
        </p>

        <UFormField label="Modelo de IA" :description="modelHint">
          <ModelSelect v-model="model" class="w-full" />
        </UFormField>
      </div>

      <!-- Reading -->
      <div v-else class="space-y-4">
        <div class="space-y-2">
          <div class="flex flex-wrap items-center justify-between gap-2">
            <p class="text-sm font-medium text-highlighted" role="status">
              <template v-if="busy">
                {{ finished }} de {{ jobs.length }} PDF listos
              </template>
              <template v-else>
                {{ plural(slips.length, 'nómina leída', 'nóminas leídas') }} de {{ plural(jobs.length, 'PDF', 'PDF') }}
              </template>
            </p>
            <div class="flex flex-wrap gap-1.5">
              <UBadge v-if="counts.ok" color="success" variant="soft" icon="i-lucide-check" :label="`${counts.ok} cuadra${counts.ok === 1 ? '' : 'n'}`" />
              <UBadge v-if="counts.review" color="warning" variant="soft" icon="i-lucide-triangle-alert" :label="`${counts.review} para revisar`" />
              <UBadge v-if="counts.skipped" color="neutral" variant="soft" icon="i-lucide-circle-minus" :label="`${counts.skipped} ya estaba${counts.skipped === 1 ? '' : 'n'}`" />
              <UBadge v-if="counts.failed" color="error" variant="soft" icon="i-lucide-circle-x" :label="`${counts.failed} con error`" />
            </div>
          </div>
          <UProgress :model-value="finished" :max="jobs.length" size="sm" />
        </div>

        <ul class="max-h-[26rem] space-y-2 overflow-y-auto pr-1">
          <li
            v-for="(j, n) in jobs"
            :key="n"
            class="rounded-lg border p-3 transition-colors"
            :class="j.state === 'error' ? 'border-error/40 bg-error/5' : j.state === 'working' ? 'border-primary/40' : 'border-default'"
          >
            <div class="flex items-center gap-3">
              <UIcon :name="ICONS[j.state]" class="size-5 shrink-0" :class="TINT[j.state]" />
              <div class="min-w-0 flex-1">
                <p class="truncate text-sm font-medium text-highlighted" :title="j.file.name">
                  {{ j.file.name }}
                </p>
                <p class="truncate text-xs text-muted tabular-nums">
                  {{ meta(j) }}
                </p>
              </div>
            </div>

            <!-- Where it is (or where it stopped) -->
            <div v-if="j.state === 'working' || j.state === 'error'" class="mt-3">
              <ol class="grid grid-cols-4 gap-1.5" :aria-label="`Paso ${stageIndex(j) + 1} de ${STAGES.length}`">
                <li v-for="(s, i) in STAGES" :key="s.stage" class="min-w-0 space-y-1">
                  <div
                    class="h-1.5 rounded-full"
                    :class="i < stageIndex(j) ? 'bg-primary' : i > stageIndex(j) ? 'bg-accented' : j.state === 'error' ? 'bg-error' : 'bg-primary/50 animate-pulse'"
                  />
                  <p
                    class="truncate text-xs"
                    :class="i < stageIndex(j) ? 'text-muted' : i > stageIndex(j) ? 'text-dimmed' : j.state === 'error' ? 'font-medium text-error' : 'font-medium text-highlighted'"
                    :aria-current="i === stageIndex(j) ? 'step' : undefined"
                  >
                    {{ s.label }}
                  </p>
                </li>
              </ol>
              <div v-if="j.state === 'working'" class="mt-2 flex items-start gap-2 text-sm">
                <UIcon :name="STAGES[stageIndex(j)]!.icon" class="mt-0.5 size-4 shrink-0 text-primary" />
                <div class="min-w-0">
                  <UChatShimmer :text="activity(j)" />
                  <p v-if="j.progress.retry?.length" class="private mt-0.5 text-xs text-muted">
                    {{ j.progress.retry[0] }}
                  </p>
                </div>
              </div>
            </div>

            <!-- Read -->
            <div v-if="j.state === 'done'" class="mt-2.5 space-y-1.5">
              <div class="flex flex-wrap gap-1.5">
                <UButton
                  v-for="p in j.payslips"
                  :key="p.id"
                  :to="`/nominas?id=${p.id}`"
                  size="xs"
                  variant="soft"
                  :color="p.status === 'ok' ? 'success' : 'warning'"
                  :icon="p.status === 'ok' ? 'i-lucide-check' : 'i-lucide-triangle-alert'"
                  :label="`${periodLabel(p)}${p.kind && p.kind !== 'Ordinaria' ? ` · ${p.kind}` : ''} · ${p.status === 'ok' ? 'cuadra' : 'revisar'}`"
                  @click="open = false"
                />
              </div>
              <p v-if="j.payslips!.some(p => p.status !== 'ok')" class="text-xs text-muted">
                Ábrela para ver qué no cuadra, o reléela desde allí con otro modelo.
              </p>
            </div>

            <!-- Already stored -->
            <p v-else-if="j.state === 'skipped'" class="mt-2 text-sm text-muted">
              {{ j.error!.message }}. Para cambiar su PDF, abre la nómina y usa «PDF › Reemplazar».
            </p>

            <!-- Failed -->
            <div v-else-if="j.state === 'error'" class="mt-3 space-y-2.5">
              <div>
                <!-- With problems, the message is "…válida (the first problem)": the list says them all. -->
                <p class="text-sm font-medium text-error text-pretty">
                  {{ j.error!.problems?.length ? 'La IA no devolvió una nómina válida' : j.error!.message }}
                </p>
                <ul v-if="j.error!.problems?.length" class="private mt-1 list-disc space-y-0.5 pl-4 text-sm text-default">
                  <li v-for="(x, k) in j.error!.problems" :key="k">
                    {{ x }}
                  </li>
                </ul>
                <p class="mt-1 text-sm text-muted text-pretty">
                  {{ hint(j.error!) }}
                </p>
              </div>
              <details v-if="j.error!.answer" class="group rounded-md bg-default/60 text-xs ring ring-default">
                <summary class="flex cursor-pointer select-none list-none items-center gap-1.5 px-2.5 py-2 font-medium text-toned [&::-webkit-details-marker]:hidden">
                  <UIcon name="i-lucide-chevron-right" class="size-3.5 transition-transform group-open:rotate-90" />
                  Ver la respuesta de la IA
                </summary>
                <div class="private space-y-2 px-2.5 pb-2.5">
                  <pre class="max-h-40 overflow-auto whitespace-pre-wrap break-words rounded bg-muted p-2 font-mono text-xs text-muted">{{ j.error!.answer }}</pre>
                  <p class="text-dimmed">
                    Modelo: {{ j.model || 'por defecto' }}
                    <template v-if="j.error!.status">
                      · Código {{ j.error!.status }}
                    </template>
                  </p>
                </div>
              </details>
              <div class="flex flex-wrap items-center gap-2">
                <UFieldGroup size="sm">
                  <UButton icon="i-lucide-rotate-ccw" label="Reintentar" color="neutral" variant="outline" @click="retry(j)" />
                  <UDropdownMenu
                    v-if="models.length > 1"
                    :items="[{ type: 'label', label: 'Reintentar con…' }, ...models.map(m => ({ label: m, icon: m === j.model ? 'i-lucide-check' : undefined, onSelect: () => retry(j, m) }))]"
                    :content="{ align: 'start' }"
                  >
                    <UButton icon="i-lucide-chevron-down" color="neutral" variant="outline" aria-label="Reintentar con otro modelo" />
                  </UDropdownMenu>
                </UFieldGroup>
                <UButton v-if="toSettings(j.error!)" to="/ajustes" size="sm" color="neutral" variant="ghost" icon="i-lucide-settings" label="Ajustes" @click="open = false" />
              </div>
            </div>
          </li>
        </ul>
        <MemoryQuestions v-if="!busy" />
      </div>
    </template>

    <template #footer>
      <template v-if="view === 'json'">
        <UButton color="neutral" variant="ghost" icon="i-lucide-arrow-left" label="Volver" @click="view = 'pdf'" />
        <UButton icon="i-lucide-import" label="Importar" :loading="importing" :disabled="!json" @click="importJson" />
      </template>
      <template v-else-if="!jobs.length">
        <UButton color="neutral" variant="ghost" icon="i-lucide-braces" label="Importar copia JSON" @click="view = 'json'" />
        <UButton icon="i-lucide-sparkles" :label="pdfs.length ? `Leer ${plural(pdfs.length, 'PDF', 'PDF')}` : 'Leer PDF'" :disabled="!pdfs.length || noAi" @click="process" />
      </template>
      <template v-else-if="busy">
        <p class="flex min-w-0 items-center gap-1.5 text-xs text-muted">
          <UIcon name="i-lucide-info" class="size-3.5 shrink-0" />
          Puedes cerrar: sigue en segundo plano.
        </p>
        <UButton color="neutral" variant="outline" label="Cerrar" @click="open = false" />
      </template>
      <template v-else>
        <UButton color="neutral" variant="ghost" icon="i-lucide-plus" label="Subir más" @click="jobs = []" />
        <div class="flex gap-2">
          <UButton v-if="counts.failed > 1" color="neutral" variant="outline" icon="i-lucide-rotate-ccw" :label="`Reintentar ${counts.failed}`" @click="retryFailed" />
          <UButton label="Hecho" @click="open = false" />
        </div>
      </template>
    </template>
  </AppSheet>
</template>
