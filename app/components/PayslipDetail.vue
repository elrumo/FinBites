<script setup lang="ts">
import type { DropdownMenuItem, TableColumn } from '@nuxt/ui'

const props = defineProps<{ p: Payslip }>()
const { data, refresh } = usePayslips()
const api = usePayslipApi()
const models = useModels('payslips')
const toast = useToast()

const ordered = computed(() => [...data.value].sort(byPeriod))
const idx = computed(() => ordered.value.findIndex(x => x.id === props.p.id))
const go = (d: number) => { const n = ordered.value[idx.value + d]; if (n) navigateTo({ query: { id: n.id } }, { replace: true }) }

const dash = (v: number) => v ? eur(v) : '—'
const right = { class: { th: 'text-right', td: 'text-right num' } }
const columns: TableColumn<Item>[] = [
  { id: 'concept', header: 'Concepto', cell: ({ row }) => row.original[0], footer: 'Total', meta: { class: { td: 'whitespace-normal' } } },
  { id: 'earning', header: 'Devengo', cell: ({ row }) => dash(row.original[1]), footer: () => totalCell(props.p.gross), meta: right },
  { id: 'deduction', header: 'Deducción', cell: ({ row }) => dash(row.original[2]), footer: () => totalCell(props.p.ded), meta: right }
]
const facts = computed(() => [
  ['Base de cotización', props.p.ssbase],
  ['Cotización acumulada', props.p.ssacc],
  ['Base IRPF acumulada', props.p.taxbaseacc],
  ['Retención IRPF acumulada', props.p.taxacc],
  ['Plan de pensiones (empresa)', props.p.pensionMonthly]
] as const)

const busy = ref(false)
async function run(fn: () => Promise<unknown>, done: string) {
  busy.value = true
  try {
    await fn()
    await refresh()
    toast.add({ title: done, color: 'success', icon: 'i-lucide-check' })
  } catch (e) {
    toast.add({ title: errorMessage(e), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    busy.value = false
  }
}
const reparse = (model: string) => run(() => api.reparse(props.p.id, model), 'Nómina leída de nuevo')
const remove = () => run(async () => {
  await api.remove(props.p.id)
  await navigateTo({ query: {} }, { replace: true })
}, 'Nómina eliminada')
const reparseItems = computed<DropdownMenuItem[]>(() => models.value.map(m => ({ label: m, icon: 'i-lucide-cpu', onSelect: () => reparse(m) })))

// A server path, or (lite) a blob: URL for the PDF in IndexedDB, made again when the payslip changes.
const pdfUrl = ref('')
const revoke = () => { if (pdfUrl.value.startsWith('blob:')) URL.revokeObjectURL(pdfUrl.value) }
watch(() => props.p, async (p) => {
  const url = p.hasPdf ? await api.pdfUrl(p.id) : ''
  revoke()
  pdfUrl.value = url
}, { immediate: true })
onScopeDispose(revoke)
const picker = useTemplateRef<HTMLInputElement>('fileInput')
function replacePdf(e: Event) {
  const input = e.target as HTMLInputElement
  const file = input.files?.[0]
  input.value = ''
  if (!file) return
  run(() => api.replacePdf(props.p.id, file, models.value[0]), props.p.hasPdf ? 'PDF reemplazado' : 'PDF añadido')
}
const pdfItems = computed<DropdownMenuItem[]>(() => [
  { label: 'Abrir', icon: 'i-lucide-external-link', to: pdfUrl.value, target: '_blank', external: true },
  { label: 'Descargar', icon: 'i-lucide-download', onSelect: () => Object.assign(document.createElement('a'), { href: pdfUrl.value, download: props.p.fileName || `nomina-${props.p.year}-${props.p.month}.pdf` }).click() },
  { label: 'Reemplazar…', icon: 'i-lucide-file-up', onSelect: () => picker.value?.click() }
])
</script>

<template>
  <div class="space-y-5">
    <div class="flex flex-wrap items-center gap-2">
      <UButton icon="i-lucide-chevron-left" color="neutral" variant="outline" aria-label="Nómina anterior" :disabled="idx <= 0" @click="go(-1)" />
      <UButton icon="i-lucide-chevron-right" color="neutral" variant="outline" aria-label="Nómina siguiente" :disabled="idx >= ordered.length - 1" @click="go(1)" />
      <UBadge v-if="p.kind && p.kind !== 'Ordinaria'" :label="p.kind" color="neutral" variant="subtle" />
      <div class="ml-auto flex gap-2">
        <input ref="fileInput" type="file" accept="application/pdf" class="hidden" @change="replacePdf">
        <UDropdownMenu v-if="p.hasPdf" :items="pdfItems">
          <UButton icon="i-lucide-file-text" label="PDF" trailing-icon="i-lucide-chevron-down" color="neutral" variant="outline" :loading="busy" />
        </UDropdownMenu>
        <UButton v-else icon="i-lucide-file-up" label="Añadir PDF" color="neutral" variant="outline" :loading="busy" @click="picker?.click()" />
        <UDropdownMenu v-if="p.hasPdf" :items="reparseItems">
          <UButton icon="i-lucide-refresh-cw" label="Releer" color="neutral" variant="outline" :loading="busy" />
        </UDropdownMenu>
        <UPopover>
          <UButton icon="i-lucide-trash-2" color="error" variant="soft" aria-label="Eliminar nómina" />
          <template #content>
            <div class="p-3 space-y-2 max-w-60">
              <p class="text-sm">¿Eliminar la nómina de {{ periodLabel(p) }}?</p>
              <UButton label="Eliminar" color="error" size="sm" block :loading="busy" @click="remove" />
            </div>
          </template>
        </UPopover>
      </div>
    </div>

    <UAlert v-if="p.status === 'review'" color="warning" variant="subtle" icon="i-lucide-triangle-alert" title="Revisa esta nómina" :description="`${p.note}. No cuenta como fiable hasta que cuadre: prueba «Releer» con otro modelo.`" />

    <div class="grid grid-cols-2 gap-3">
      <StatCard label="Bruto" :value="eur(p.gross)" />
      <StatCard label="Líquido" :value="eur(p.net)" tone="success" />
      <StatCard label="Deducciones" :value="eur(p.ded)" />
      <StatCard label="Retención IRPF" :value="pct(p.rate)" />
    </div>

    <UTable :data="p.items" :columns="columns" :ui="{ td: 'py-2', th: 'py-2', tf: 'py-2' }" class="text-sm border border-default rounded-lg" />

    <div class="grid gap-4 sm:grid-cols-2">
      <section>
        <h3 class="eyebrow mb-1">Acumulados y bases</h3>
        <div v-for="[label, v] in facts" :key="label" class="row-line"><span class="text-muted">{{ label }}</span><span class="num">{{ eur(v) }}</span></div>
      </section>
      <section v-if="p.employer.length">
        <h3 class="eyebrow mb-1">Cotiza la empresa · <span class="num">{{ eur(sum(p.employer, x => x[1])) }}</span></h3>
        <div v-for="[label, v] in p.employer" :key="label" class="row-line"><span class="text-muted truncate">{{ label.replace(/\s*\(Informativo\)/i, '') }}</span><span class="num">{{ eur(v) }}</span></div>
      </section>
    </div>
  </div>
</template>
