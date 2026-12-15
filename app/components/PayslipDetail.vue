<script setup lang="ts">
import type { DropdownMenuItem } from '@nuxt/ui'

const props = defineProps<{ p: Payslip }>()
const { data, refresh } = usePayslips()
const api = usePayslipApi()
const models = useModels('payslips')
const toast = useToast()

const ordered = computed(() => [...data.value].sort(byPeriod))
const idx = computed(() => ordered.value.findIndex(x => x.id === props.p.id))
const go = (d: number) => { const n = ordered.value[idx.value + d]; if (n) navigateTo({ query: { id: n.id } }, { replace: true }) }

// The payslip read as a sum: what you earned, minus what was taken, is what reached your account.
const earnings = computed(() => props.p.items.filter(i => i[1]).map(i => [i[0], i[1]] as const))
const deductions = computed(() => props.p.items.filter(i => i[2]).map(i => [i[0], i[2]] as const))
// A deduction shown as taken (−); a negative one (a refund) as given back (+).
const less = (v: number) => v < 0 ? `+${eur(-v)}` : `−${eur(v)}`
const month = (d: number) => { const n = ordered.value[idx.value + d]; return n ? periodLabel(n) : '' }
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
  <div class="space-y-6">
    <!-- Move between payslips without closing; the actions on this one. -->
    <div class="flex items-center gap-2">
      <UButton icon="i-lucide-chevron-left" color="neutral" variant="ghost" class="hit" :aria-label="idx > 0 ? `Anterior: ${month(-1)}` : 'Nómina anterior'" :disabled="idx <= 0" @click="go(-1)" />
      <UButton icon="i-lucide-chevron-right" color="neutral" variant="ghost" class="hit" :aria-label="idx < ordered.length - 1 ? `Siguiente: ${month(1)}` : 'Nómina siguiente'" :disabled="idx >= ordered.length - 1" @click="go(1)" />
      <UBadge v-if="p.kind && p.kind !== 'Ordinaria'" :label="p.kind" color="neutral" variant="subtle" />
      <div class="ml-auto flex gap-1.5">
        <input ref="fileInput" type="file" accept="application/pdf" class="hidden" @change="replacePdf">
        <UDropdownMenu v-if="p.hasPdf" :items="pdfItems">
          <UButton icon="i-lucide-file-text" label="PDF" trailing-icon="i-lucide-chevron-down" color="neutral" variant="outline" size="sm" :loading="busy" />
        </UDropdownMenu>
        <UButton v-else icon="i-lucide-file-up" label="Añadir PDF" color="neutral" variant="outline" size="sm" :loading="busy" @click="picker?.click()" />
        <UDropdownMenu v-if="p.hasPdf" :items="reparseItems">
          <UButton icon="i-lucide-refresh-cw" label="Releer" color="neutral" variant="outline" size="sm" :loading="busy" />
        </UDropdownMenu>
        <UPopover>
          <UButton icon="i-lucide-trash-2" color="error" variant="ghost" size="sm" class="hit" aria-label="Eliminar nómina" />
          <template #content>
            <div class="max-w-64 space-y-2 p-3">
              <p class="text-sm">
                ¿Eliminar la nómina de {{ periodLabel(p) }}? No se puede deshacer.
              </p>
              <UButton label="Eliminar" color="error" size="sm" block :loading="busy" @click="remove" />
            </div>
          </template>
        </UPopover>
      </div>
    </div>

    <UAlert v-if="p.status === 'review'" color="warning" variant="subtle" icon="i-lucide-triangle-alert" title="Revisa esta nómina" :description="`${p.note}. No cuenta como fiable hasta que cuadre: prueba «Releer» con otro modelo.`" />

    <!-- The figure that matters, then how it was reached. -->
    <section aria-label="Resumen de la nómina">
      <div class="flex items-center gap-2">
        <p class="text-sm text-muted">
          Líquido a percibir
        </p>
        <UBadge
          v-if="p.status === 'ok'"
          label="Cuadra"
          icon="i-lucide-check"
          color="success"
          variant="subtle"
          size="sm"
        />
      </div>
      <p class="num display mt-1 text-[2.25rem] leading-none text-highlighted">
        {{ eur(p.net) }}
      </p>
      <dl class="mt-4 grid grid-cols-3 gap-2 text-sm">
        <div class="rounded-lg bg-elevated/60 px-3 py-2.5">
          <dt class="text-xs text-muted">
            Bruto
          </dt>
          <dd class="num mt-0.5 font-medium text-highlighted">
            {{ eur(p.gross) }}
          </dd>
        </div>
        <div class="rounded-lg bg-elevated/60 px-3 py-2.5">
          <dt class="text-xs text-muted">
            Deducciones
          </dt>
          <dd class="num mt-0.5 font-medium text-highlighted">
            {{ less(p.ded) }}
          </dd>
        </div>
        <div class="rounded-lg bg-elevated/60 px-3 py-2.5">
          <dt class="text-xs text-muted">
            Retención IRPF
          </dt>
          <dd class="num mt-0.5 font-medium text-highlighted">
            {{ pct(p.rate) }}
          </dd>
        </div>
      </dl>
    </section>

    <!-- The concepts, as the sum the payslip is: devengos − deducciones = líquido. -->
    <section class="overflow-hidden rounded-xl ring ring-default" aria-label="Conceptos">
      <h3 class="eyebrow flex justify-between bg-elevated/50 px-4 py-2">
        <span>Devengos</span><span class="num">{{ eur(p.gross) }}</span>
      </h3>
      <ul class="px-4">
        <li v-for="([label, v], i) in earnings" :key="`e${i}`" class="row-line">
          <span class="min-w-0 text-default">{{ label }}</span><span class="num text-highlighted">{{ eur(v) }}</span>
        </li>
      </ul>
      <h3 class="eyebrow flex justify-between border-t border-default bg-elevated/50 px-4 py-2">
        <span>Deducciones</span><span class="num">{{ less(p.ded) }}</span>
      </h3>
      <ul class="px-4">
        <li v-for="([label, v], i) in deductions" :key="`d${i}`" class="row-line">
          <span class="min-w-0 text-default">{{ label }}</span><span class="num text-muted">{{ less(v) }}</span>
        </li>
      </ul>
      <p class="flex items-center justify-between gap-3 border-t border-default bg-success/8 px-4 py-3 text-sm font-semibold text-highlighted">
        <span>Líquido</span><span class="num text-success">{{ eur(p.net) }}</span>
      </p>
    </section>

    <div class="grid gap-6 sm:grid-cols-2">
      <section>
        <h3 class="eyebrow mb-1">
          Acumulados y bases
        </h3>
        <div v-for="[label, v] in facts" :key="label" class="row-line">
          <span class="text-muted">{{ label }}</span><span class="num">{{ eur(v) }}</span>
        </div>
      </section>
      <section v-if="p.employer.length">
        <h3 class="eyebrow mb-1">
          Cotiza la empresa · <span class="num">{{ eur(sum(p.employer, x => x[1])) }}</span>
        </h3>
        <p class="mb-1 text-xs text-muted">
          Lo paga tu empresa aparte: no sale de tu sueldo.
        </p>
        <div v-for="[label, v] in p.employer" :key="label" class="row-line">
          <span class="truncate text-muted">{{ label.replace(/\s*\(Informativo\)/i, '') }}</span><span class="num">{{ eur(v) }}</span>
        </div>
      </section>
    </div>
  </div>
</template>
