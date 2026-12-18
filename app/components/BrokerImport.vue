<script setup lang="ts">
import { fmtMoney, type Incoming } from '../../shared/utils/money'
import { worth } from '../../shared/utils/investments'

// Inversiones › Importar PDF del bróker: N26 gives no CSV for its stocks and ETFs, only PDFs (each order's confirmation,
// the quarterly statement of the securities account, dividend notices), and stock plans (EquatePlus, Morgan Stanley)
// only their statements. The server's AI reads them, without account numbers, says whose they are and checks what it
// read; the preview shows it all (what's vested, what isn't yet, what it cost) before anything is saved.
const props = defineProps<{ portfolios: { id: string, name: string, provider: string }[] }>()
const open = defineModel<boolean>('open', { default: false })
const emit = defineEmits<{ done: [] }>()
const { t, shortDate } = useI18n()
const toast = useToast()

type Position = { isin: string, name: string, quantity: number, price?: number, value?: number, avgCost?: number, currency: string, vests?: string }
type Preview = { broker?: string, statementDate?: string, totalValue?: number, positions: Position[], transactions: Incoming[], problems: string[], duplicates: number, token: string }
const files = ref<File[]>([])
const target = ref('new')
const name = ref('')
const preview = ref<Preview | null>(null)
const busy = ref(false)

const { files: handed } = useAdd()
watch(open, (o) => {
  if (!o) return
  files.value = []
  preview.value = null
  name.value = ''
  target.value = 'new'
  if (handed.value.length) take(handed.value) // dropped on the app, sorted by DropSort
  handed.value = []
})
// The portfolio the documents are for: the one named as their broker and plan, else like their broker, else N26's for
// N26's, else a new one named after it.
watch(preview, (p) => {
  if (!p) return
  const broker = (p.broker || 'N26').split('·')[0]!.trim().toLowerCase()
  target.value = props.portfolios.find(x => x.name.toLowerCase() === p.broker?.toLowerCase())?.id
    ?? props.portfolios.find(x => x.name.toLowerCase().includes(broker))?.id
    ?? (/\bn26\b/.test(broker) ? props.portfolios.find(x => x.provider === 'n26')?.id : undefined) ?? 'new'
  name.value ||= p.broker ?? ''
})
const targets = computed(() => [...props.portfolios.map(p => ({ value: p.id, label: p.name })), { value: 'new', label: t('Una cartera nueva') }])

async function read() {
  if (!files.value.length) return
  busy.value = true
  preview.value = null
  try {
    const body = new FormData()
    for (const f of files.value) body.append('file', f)
    preview.value = await $fetch<Preview>('/api/investments/import/preview', { method: 'POST', body, timeout: 600_000 })
  } catch (e) {
    toast.add({ title: errorText(e, t('No se pudieron leer los PDF')), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    busy.value = false
  }
}
function take(chosen: File[]) {
  const pdfs = chosen.filter(f => f.type === 'application/pdf' || /\.pdf$/i.test(f.name))
  if (pdfs.length < chosen.length) toast.add({ title: t('{n} archivos ignorados', { n: chosen.length - pdfs.length }), description: t('Solo PDF.'), color: 'warning', icon: 'i-lucide-file-x' })
  if (!pdfs.length) return
  files.value = pdfs
  read()
}
const pick = (e: Event) => take([...(e.target as HTMLInputElement).files ?? []])
const { over, zone } = useFileDrop(take)

const fresh = computed(() => (preview.value?.transactions.length || 0) - (preview.value?.duplicates || 0))
async function save() {
  busy.value = true
  try {
    // The PDFs again, so they're kept (Documentos opens them).
    const body = new FormData()
    for (const [k, v] of Object.entries({ token: preview.value!.token, account: target.value, name: name.value })) body.append(k, v)
    for (const f of files.value) body.append('file', f)
    const r = await $fetch<{ inserted: number, holdings: number }>('/api/investments/import/commit', { method: 'POST', body, timeout: 600_000 })
    toast.add({ title: t('{n} operaciones importadas', { n: r.inserted }), description: t('{n} posiciones en la cartera', { n: r.holdings }), color: 'success', icon: 'i-lucide-check' })
    emit('done')
    open.value = false
  } catch (e) {
    toast.add({ title: errorText(e, t('No se pudo importar')), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    busy.value = false
  }
}
const units = (q: number) => q.toLocaleString('es-ES', { maximumFractionDigits: 6 })
const day = (d: string) => shortDate(`${d}T12:00:00`)
</script>

<template>
  <AppSheet v-model:open="open" :title="t('Importar PDF del bróker')" :description="t('Extractos de tu bróker o de tu plan de acciones (N26, EquatePlus, Morgan Stanley…) y confirmaciones de órdenes. Lo que ya estaba no se duplica.')" width="sm:max-w-2xl" :dismissible="!busy">
    <template #body>
      <div class="space-y-5" v-on="zone">
        <label class="flex cursor-pointer items-center gap-3 rounded-xl border border-dashed p-4 hover:bg-elevated/50" :class="over ? 'border-primary bg-primary/5' : 'border-accented'">
          <UIcon name="i-lucide-file-text" class="size-6 shrink-0 text-primary" />
          <span class="min-w-0 flex-1">
            <span class="block truncate font-medium text-highlighted">{{ files.length ? files.map(f => f.name).join(', ') : t('Elige los PDF o suéltalos aquí') }}</span>
            <span class="block text-xs text-muted">{{ t('Hasta 20 PDF con texto, de 10 MB como mucho') }}</span>
          </span>
          <input type="file" accept=".pdf,application/pdf" multiple class="sr-only" @change="pick">
        </label>
        <p class="text-xs text-muted">
          {{ t('Los lee la IA de este servidor, sin tus números de cuenta, y FinBites comprueba cada importe antes de enseñártelo.') }}
        </p>

        <div class="grid gap-3 sm:grid-cols-2">
          <UFormField :label="t('A la cartera')">
            <USelect v-model="target" :items="targets" class="w-full" />
          </UFormField>
          <UFormField v-if="target === 'new'" :label="t('Nombre')">
            <UInput v-model="name" :placeholder="preview?.broker || 'N26 Inversiones'" class="w-full" />
          </UFormField>
        </div>

        <div v-if="busy && !preview" class="flex items-center gap-2 text-sm text-muted">
          <UIcon name="i-lucide-loader-circle" class="size-4 animate-spin" /> {{ t('Leyendo los PDF…') }}
        </div>
        <template v-if="preview">
          <UAlert v-if="preview.problems.length" color="warning" variant="subtle" icon="i-lucide-triangle-alert" :title="t('{n} avisos: revisa lo leído', { n: preview.problems.length })">
            <template #description>
              <ul class="list-disc ps-4">
                <li v-for="p in preview.problems" :key="p">
                  {{ p }}
                </li>
              </ul>
            </template>
          </UAlert>
          <section v-if="preview.positions.length">
            <h3 class="eyebrow">
              <template v-if="preview.broker">
                {{ preview.broker }} ·
              </template>{{ t('Posiciones a {date}', { date: day(preview.statementDate!) }) }}
            </h3>
            <ul class="mt-1 divide-y divide-default rounded-xl ring ring-default">
              <li v-for="p in preview.positions" :key="`${p.isin}|${p.vests}`" class="flex items-center gap-3 px-3 py-2 text-sm">
                <span class="min-w-0 flex-1">
                  <span class="block truncate">{{ p.name }} <span class="text-xs text-muted">{{ p.isin }}</span></span>
                  <span v-if="p.vests" class="block text-xs text-warning">{{ t('Consolidan el {date}', { date: day(p.vests) }) }}</span>
                  <span v-else-if="p.avgCost != null && p.value != null" class="block text-xs" :class="p.value >= worth(p.quantity, p.avgCost) ? 'text-success' : 'text-error'">
                    {{ t('coste {amount}', { amount: fmtMoney(worth(p.quantity, p.avgCost), p.currency) }) }} · {{ fmtMoney(p.value - worth(p.quantity, p.avgCost), p.currency, true) }}
                  </span>
                </span>
                <span class="num shrink-0 text-muted">{{ units(p.quantity) }}</span>
                <span class="num w-24 shrink-0 text-end font-medium" :class="p.vests ? 'text-muted' : 'text-highlighted'">{{ p.value != null ? fmtMoney(p.value, p.currency) : '—' }}</span>
              </li>
            </ul>
          </section>
          <section>
            <h3 class="eyebrow">
              {{ t('{n} operaciones', { n: preview.transactions.length }) }}<template v-if="preview.duplicates">
                · {{ t('{n} ya estaban', { n: preview.duplicates }) }}
              </template>
            </h3>
            <ul v-if="preview.transactions.length" class="mt-1 max-h-72 divide-y divide-default overflow-auto rounded-xl ring ring-default">
              <li v-for="r in preview.transactions" :key="r.externalId" class="flex items-center gap-3 px-3 py-2 text-sm">
                <span class="num w-20 shrink-0 text-xs text-muted">{{ day(r.bookingDate) }}</span>
                <span class="min-w-0 flex-1 truncate">{{ r.description }}<span v-if="r.quantity" class="text-muted"> · {{ units(r.quantity) }}</span></span>
                <span class="num shrink-0 font-medium" :class="r.amount > 0 ? 'text-success' : 'text-highlighted'">{{ fmtMoney(r.amount, r.currency, true) }}</span>
              </li>
            </ul>
          </section>
        </template>
      </div>
    </template>
    <template #footer>
      <UButton :label="t('Cancelar')" color="neutral" variant="ghost" :disabled="busy" @click="open = false" />
      <UButton
        :label="t('Guardar')"
        icon="i-lucide-download"
        :loading="busy && !!preview"
        :disabled="!preview || (!preview.positions.length && fresh <= 0)"
        @click="save"
      />
    </template>
  </AppSheet>
</template>
