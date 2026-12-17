<script setup lang="ts">
// Files dropped on the app with no dialog open (layouts/default.vue → `sorting`): payslips, a bank's statement or a
// broker's PDFs? The extension says for a CSV, a Norma 43 or a JSON backup; a PDF goes to the server's AI
// (api/imports/classify) and, once it answers, to its import. The user can pick first and not wait.
// ponytail: one kind per drop, the first file's; a mixed drop goes where that one goes (each import skips what isn't its).
type Kind = 'payslip' | 'statement' | 'broker'
const files = useState<File[]>('sorting', () => [])
const open = computed({ get: () => files.value.length > 0, set: (v) => { if (!v) files.value = [] } })
const { add, files: handed, uploading } = useAdd()
const dropped = useState<File[]>('dropped', () => [])
const { t } = useI18n()
const toast = useToast()

const OPTIONS = computed(() => [
  { kind: 'payslip' as const, label: t('Nóminas'), description: t('Los PDF de tu empresa'), icon: 'i-lucide-receipt-text' },
  { kind: 'statement' as const, label: t('Extracto del banco'), description: t('CSV, Norma 43 o PDF de tu banco'), icon: 'i-lucide-file-down' },
  { kind: 'broker' as const, label: t('Bróker o plan de acciones'), description: t('Extractos, órdenes y dividendos'), icon: 'i-lucide-chart-line' }
])

function send(kind: Kind) {
  abort?.abort()
  const chosen = files.value
  files.value = []
  if (kind === 'payslip') {
    dropped.value = chosen
    uploading.value = true
  } else {
    handed.value = chosen
    add.value = kind === 'statement' ? 'import' : 'broker'
  }
}

const guessing = ref(false)
const unsure = ref(false)
let abort: AbortController | undefined
watch(files, async (chosen) => {
  abort?.abort()
  const [first] = chosen
  if (!first) return
  unsure.value = false
  if (/\.json$/i.test(first.name)) return send('payslip') // the payslips' backup
  if (/\.(csv|txt|n43|q43|aeb|dat)$/i.test(first.name)) return send('statement')
  if (!(first.type === 'application/pdf' || /\.pdf$/i.test(first.name))) {
    files.value = []
    toast.add({ title: t('No se puede importar {name}', { name: first.name }), description: t('Nóminas en PDF, extractos en CSV, Norma 43 o PDF.'), color: 'warning', icon: 'i-lucide-file-x' })
    return
  }
  guessing.value = true
  const mine = (abort = new AbortController())
  try {
    const body = new FormData()
    body.append('file', first)
    const { kind } = await $fetch<{ kind: Kind | null }>('/api/imports/classify', { method: 'POST', body, signal: mine.signal })
    if (mine.signal.aborted) return
    if (kind) send(kind)
    else unsure.value = true
  } catch {
    if (!mine.signal.aborted) unsure.value = true
  } finally {
    if (abort === mine) guessing.value = false
  }
})
// The sheet closed by hand: no answer goes anywhere.
watch(open, (o) => { if (!o) abort?.abort() })

// Dropped again on this sheet: these instead.
const { over, zone } = useFileDrop((again) => { files.value = again })
</script>

<template>
  <AppSheet
    v-model:open="open"
    :title="files.length > 1 ? t('¿Qué son estos archivos?') : t('¿Qué es este archivo?')"
    :description="files.map(f => f.name).join(', ')"
    width="sm:max-w-md"
  >
    <template #body>
      <div class="space-y-3 rounded-xl" :class="{ 'ring-2 ring-primary': over }" v-on="zone">
        <p class="flex items-center gap-2 text-sm text-muted" aria-live="polite">
          <UIcon v-if="guessing" name="i-lucide-loader-circle" class="size-4 shrink-0 animate-spin text-primary" />
          <UIcon v-else-if="unsure" name="i-lucide-circle-help" class="size-4 shrink-0" />
          {{ guessing ? t('La IA lo está mirando… o elígelo tú:') : t('La IA no sabe qué es. Elígelo tú:') }}
        </p>
        <UButton
          v-for="o in OPTIONS"
          :key="o.kind"
          color="neutral"
          variant="outline"
          size="lg"
          block
          class="justify-start gap-3 p-3 text-start"
          @click="send(o.kind)"
        >
          <span class="grid size-9 shrink-0 place-items-center rounded-lg bg-primary/10">
            <UIcon :name="o.icon" class="size-5 text-primary" />
          </span>
          <span class="min-w-0">
            <span class="block font-medium text-highlighted">{{ o.label }}</span>
            <span class="block text-xs font-normal text-muted">{{ o.description }}</span>
          </span>
        </UButton>
      </div>
    </template>
  </AppSheet>
</template>
