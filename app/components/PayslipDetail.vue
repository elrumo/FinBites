<script setup lang="ts">
import type { DropdownMenuItem } from '@nuxt/ui'
import type { PayMatch } from '../../shared/utils/analysis'
import { fmtMoney } from '../../shared/utils/money'

const props = defineProps<{ p: Payslip }>()
const { data, refresh } = usePayslips()
const api = usePayslipApi()
const models = useModels('payslips')
const toast = useToast()
const { t, period, shortMonth, shortDate } = useI18n()
const { lite } = useRuntimeConfig().public

const ordered = computed(() => [...data.value].sort(byPeriod))
const idx = computed(() => ordered.value.findIndex(x => x.id === props.p.id))
const go = (d: number) => { const n = ordered.value[idx.value + d]; if (n) navigateTo({ query: { id: n.id } }, { replace: true }) }

// The payslip read as a sum: what you earned, minus what was taken, is what reached your account.
const earnings = computed(() => props.p.items.filter(i => i[1]).map(i => [i[0], i[1]] as const))
const deductions = computed(() => props.p.items.filter(i => i[2]).map(i => [i[0], i[2]] as const))
// A deduction shown as taken (−); a negative one (a refund) as given back (+).
const less = (v: number) => v < 0 ? `+${eur(-v)}` : `−${eur(v)}`
const month = (d: number) => { const n = ordered.value[idx.value + d]; return n ? period(n) : '' }
const facts = computed(() => [
  [t('Base de cotización'), props.p.ssbase],
  [t('Cotización acumulada'), props.p.ssacc],
  [t('Base IRPF acumulada'), props.p.taxbaseacc],
  [t('Retención IRPF acumulada'), props.p.taxacc],
  [t('Plan de pensiones (empresa)'), props.p.pensionMonthly]
] as const)

// The deposit that paid it, found by the server or picked by hand (GET/PUT /api/payslips/:id/deposit). Not in lite: no bank there.
type Deposit = { match: PayMatch | null, manual: boolean, candidates: NonNullable<PayMatch['txn']>[] }
const deposit = ref<Deposit | null>(null)
watch(() => props.p.id, async (id) => {
  deposit.value = lite ? null : await $fetch<Deposit>(`/api/payslips/${id}/deposit`).catch(() => null)
}, { immediate: true })
const PAY = { ok: { label: t('Cuadra'), color: 'success' }, diff: { label: t('Diferencia'), color: 'warning' }, missing: { label: t('Sin ingreso'), color: 'error' }, waiting: { label: t('Por llegar'), color: 'neutral' } } as const
const picking = ref(false)
const search = ref('')
const candidates = computed(() => (deposit.value?.candidates || []).filter(c => c.payee.toLowerCase().includes(search.value.trim().toLowerCase())))
async function pickDeposit(txn: string | null) {
  try {
    deposit.value = await $fetch<Deposit>(`/api/payslips/${props.p.id}/deposit`, { method: 'PUT', body: { txn } })
    picking.value = false
  } catch (e) {
    toast.add({ title: errorMessage(e), color: 'error', icon: 'i-lucide-circle-alert' })
  }
}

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
const reparse = (model: string) => run(() => api.reparse(props.p.id, model), t('Nómina leída de nuevo'))
const remove = () => run(async () => {
  await api.remove(props.p.id)
  await navigateTo({ query: {} }, { replace: true })
}, t('Nómina eliminada'))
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
  run(() => api.replacePdf(props.p.id, file, models.value[0]), props.p.hasPdf ? t('PDF reemplazado') : t('PDF añadido'))
}
// A concept, pressed: what it is (written once by the server's AI and kept: POST /api/payslips/concepts, by sign and
// name), what it came to in every payslip, and a question about it for the Asistente. Lite has no server to ask.
type Notes = { descriptions: Record<string, string>, missing: number }
const { data: notes } = useFetch<Notes>('/api/payslips/concepts', { key: 'payslip-concepts', method: 'POST', body: {}, server: false, immediate: !lite, default: () => ({ descriptions: {}, missing: 0 }) })
const { data: info } = useFetch<{ ai: { server: boolean } }>('/api/native/info', { key: 'server-info', server: false, immediate: !lite })
const canExplain = computed(() => !lite && !!info.value?.ai.server)
const concept = ref<{ name: string, sign: '+' | '-' } | null>(null)
const note = computed(() => concept.value ? notes.value.descriptions[`${concept.value.sign}${concept.value.name}`] : undefined)
const explaining = ref(false)
async function explain() {
  explaining.value = true
  try {
    notes.value = await $fetch<Notes>('/api/payslips/concepts', { method: 'POST', body: { ai: true } })
    if (!note.value) toast.add({ title: t('La IA no ha sabido explicarlo: pregúntaselo al Asistente.'), color: 'warning', icon: 'i-lucide-circle-alert' })
  } catch (e) {
    toast.add({ title: errorMessage(e), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    explaining.value = false
  }
}
// What it came to each month with payslips (with that month's extra pay), oldest first.
const history = computed(() => {
  const c = concept.value
  const months = new Map<string, { x: string, year: number, value: number }>()
  if (c) {
    for (const q of ordered.value) {
      const k = `${q.year}-${q.month}`
      const row = months.get(k) ?? months.set(k, { x: `${shortMonth(q.month)} ${String(q.year).slice(2)}`, year: q.year, value: 0 }).get(k)!
      for (const i of q.items) if (i[0] === c.name) row.value += c.sign === '+' ? i[1] : i[2]
    }
  }
  return [...months.values()]
})
const conceptFacts = computed(() => [
  [t('En {year}', { year: props.p.year }), eur(sum(history.value.filter(h => h.year === props.p.year), h => h.value))],
  [t('En total'), eur(sum(history.value, h => h.value))],
  [t('Meses'), String(history.value.filter(h => h.value).length)]
])
const askAbout = () => navigateTo({ path: '/asistente', query: { q: t('Explícame el concepto «{concept}» de mi nómina: qué es, de dónde sale y cómo ha cambiado.', { concept: concept.value!.name }) } })

const pdfItems = computed<DropdownMenuItem[]>(() => [
  { label: t('Abrir'), icon: 'i-lucide-external-link', to: pdfUrl.value, target: '_blank', external: true },
  { label: t('Descargar'), icon: 'i-lucide-download', onSelect: () => Object.assign(document.createElement('a'), { href: pdfUrl.value, download: props.p.fileName || `nomina-${props.p.year}-${props.p.month}.pdf` }).click() },
  { label: t('Reemplazar…'), icon: 'i-lucide-file-up', onSelect: () => picker.value?.click() }
])
</script>

<template>
  <div class="space-y-6">
    <!-- Move between payslips without closing; the actions on this one. -->
    <div class="flex items-center gap-2">
      <UButton icon="i-lucide-chevron-left" color="neutral" variant="ghost" class="hit" :aria-label="idx > 0 ? t('Anterior: {period}', { period: month(-1) }) : t('Nómina anterior')" :disabled="idx <= 0" @click="go(-1)" />
      <UButton icon="i-lucide-chevron-right" color="neutral" variant="ghost" class="hit" :aria-label="idx < ordered.length - 1 ? t('Siguiente: {period}', { period: month(1) }) : t('Nómina siguiente')" :disabled="idx >= ordered.length - 1" @click="go(1)" />
      <UBadge v-if="p.kind && p.kind !== 'Ordinaria'" :label="t(p.kind)" color="neutral" variant="subtle" />
      <div class="ml-auto flex gap-1.5">
        <input ref="fileInput" type="file" accept="application/pdf" class="hidden" @change="replacePdf">
        <UDropdownMenu v-if="p.hasPdf" :items="pdfItems">
          <UButton icon="i-lucide-file-text" label="PDF" trailing-icon="i-lucide-chevron-down" color="neutral" variant="outline" size="sm" :loading="busy" />
        </UDropdownMenu>
        <UButton v-else icon="i-lucide-file-up" :label="t('Añadir PDF')" color="neutral" variant="outline" size="sm" :loading="busy" @click="picker?.click()" />
        <UDropdownMenu v-if="p.hasPdf" :items="reparseItems">
          <UButton icon="i-lucide-refresh-cw" :label="t('Releer')" color="neutral" variant="outline" size="sm" :loading="busy" />
        </UDropdownMenu>
        <UPopover>
          <UButton icon="i-lucide-trash-2" color="error" variant="ghost" size="sm" class="hit" :aria-label="t('Eliminar nómina')" />
          <template #content>
            <div class="max-w-64 space-y-2 p-3">
              <p class="text-sm">
                {{ t('¿Eliminar la nómina de {period}? No se puede deshacer.', { period: period(p) }) }}
              </p>
              <UButton :label="t('Eliminar')" color="error" size="sm" block :loading="busy" @click="remove" />
            </div>
          </template>
        </UPopover>
      </div>
    </div>

    <UAlert v-if="p.status === 'review'" color="warning" variant="subtle" icon="i-lucide-triangle-alert" :title="t('Revisa esta nómina')" :description="t('{note}. No cuenta como fiable hasta que cuadre: prueba «Releer» con otro modelo.', { note: p.note ?? '' })" />

    <!-- The figure that matters, then how it was reached. -->
    <section :aria-label="t('Resumen de la nómina')">
      <div class="flex items-center gap-2">
        <p class="text-sm text-muted">
          {{ t('Líquido a percibir') }}
        </p>
        <UBadge
          v-if="p.status === 'ok'"
          :label="t('Cuadra')"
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
            {{ t('Bruto') }}
          </dt>
          <dd class="num mt-0.5 font-medium text-highlighted">
            {{ eur(p.gross) }}
          </dd>
        </div>
        <div class="rounded-lg bg-elevated/60 px-3 py-2.5">
          <dt class="text-xs text-muted">
            {{ t('Deducciones') }}
          </dt>
          <dd class="num mt-0.5 font-medium text-highlighted">
            {{ less(p.ded) }}
          </dd>
        </div>
        <div class="rounded-lg bg-elevated/60 px-3 py-2.5">
          <dt class="text-xs text-muted">
            {{ t('Retención IRPF') }}
          </dt>
          <dd class="num mt-0.5 font-medium text-highlighted">
            {{ pct(p.rate) }}
          </dd>
        </div>
      </dl>
    </section>

    <!-- The deposit that paid it: found, or picked by hand. -->
    <section v-if="deposit" class="rounded-xl px-4 py-3 ring ring-default" :aria-label="t('Ingreso en el banco')">
      <div class="flex flex-wrap items-center justify-between gap-2">
        <h3 class="eyebrow">
          {{ t('Ingreso en el banco') }}
        </h3>
        <div class="flex gap-1">
          <UButton v-if="deposit.manual" size="xs" color="neutral" variant="ghost" icon="i-lucide-undo-2" :label="t('Volver a lo automático')" @click="pickDeposit(null)" />
          <UButton size="xs" color="neutral" variant="outline" icon="i-lucide-arrow-left-right" :label="deposit.match?.txn ? t('Cambiar el ingreso') : t('Elegir el ingreso')" @click="picking = true" />
        </div>
      </div>
      <NuxtLink v-if="deposit.match?.txn" :to="`/movimiento/${deposit.match.txn.id}`" class="-mx-2 mt-2 flex items-center gap-3 rounded-lg px-2 py-1.5 hover:bg-elevated/50">
        <div class="min-w-0 flex-1">
          <p class="truncate text-sm font-medium text-highlighted">
            {{ deposit.match.txn.payee }}
          </p>
          <p class="text-xs text-muted">
            {{ t('Ingresado el {date}', { date: shortDate(`${deposit.match.txn.date}T12:00:00`) }) }}<template v-if="deposit.manual">
              · {{ t('Lo elegiste tú') }}
            </template>
          </p>
        </div>
        <span class="num text-sm font-medium text-success">{{ fmtMoney(deposit.match.txn.amount, 'EUR') }}</span>
        <UBadge :label="PAY[deposit.match.status].label" :color="PAY[deposit.match.status].color" variant="subtle" size="sm" />
      </NuxtLink>
      <p v-else class="mt-1 text-sm text-muted">
        {{ deposit.match?.status === 'waiting' ? t('Aún no ha llegado.') : t('No encuentro su ingreso en tus cuentas.') }}
      </p>
    </section>

    <AppSheet v-model:open="picking" nested :title="t('Elegir el ingreso')" :description="t('Lo que te ingresaron desde el mes de la nómina hasta el final del siguiente, lo más parecido a su líquido primero.')">
      <template #body>
        <UInput v-model="search" icon="i-lucide-search" :placeholder="t('Buscar')" class="mb-3 w-full" />
        <ul v-if="candidates.length" class="divide-y divide-default">
          <li v-for="c in candidates" :key="c.id">
            <button type="button" class="flex w-full items-center gap-3 rounded-md px-1 py-2.5 text-left hover:bg-elevated/50" @click="pickDeposit(c.id)">
              <span class="min-w-0 flex-1">
                <span class="block truncate text-sm text-highlighted">{{ c.payee }}</span>
                <span class="block text-xs text-muted">{{ shortDate(`${c.date}T12:00:00`) }}</span>
              </span>
              <span class="num text-sm font-medium text-success">{{ fmtMoney(c.amount, 'EUR') }}</span>
              <UIcon v-if="c.id === deposit?.match?.txn?.id" name="i-lucide-check" class="size-4 text-primary" />
            </button>
          </li>
        </ul>
        <p v-else class="py-6 text-center text-sm text-muted">
          {{ t('Ningún ingreso de esas fechas') }}
        </p>
      </template>
    </AppSheet>

    <!-- The concepts, as the sum the payslip is: devengos − deducciones = líquido. -->
    <section class="overflow-hidden rounded-xl ring ring-default" :aria-label="t('Conceptos')">
      <h3 class="eyebrow flex justify-between bg-elevated/50 px-4 py-2">
        <span>{{ t('Devengos') }}</span><span class="num">{{ eur(p.gross) }}</span>
      </h3>
      <ul class="px-4">
        <li v-for="([label, v], i) in earnings" :key="`e${i}`" class="border-b border-default last:border-0">
          <button type="button" class="pressable -mx-2 flex w-[calc(100%+1rem)] items-center justify-between gap-3 rounded-lg px-2 py-2.5 text-start text-sm hover:bg-elevated/50" @click="concept = { name: label, sign: '+' }">
            <span class="min-w-0 text-default">{{ label }}</span><span class="num text-highlighted">{{ eur(v) }}</span>
          </button>
        </li>
      </ul>
      <h3 class="eyebrow flex justify-between border-t border-default bg-elevated/50 px-4 py-2">
        <span>{{ t('Deducciones') }}</span><span class="num">{{ less(p.ded) }}</span>
      </h3>
      <ul class="px-4">
        <li v-for="([label, v], i) in deductions" :key="`d${i}`" class="border-b border-default last:border-0">
          <button type="button" class="pressable -mx-2 flex w-[calc(100%+1rem)] items-center justify-between gap-3 rounded-lg px-2 py-2.5 text-start text-sm hover:bg-elevated/50" @click="concept = { name: label, sign: '-' }">
            <span class="min-w-0 text-default">{{ label }}</span><span class="num text-muted">{{ less(v) }}</span>
          </button>
        </li>
      </ul>
      <p class="flex items-center justify-between gap-3 border-t border-default bg-success/8 px-4 py-3 text-sm font-semibold text-highlighted">
        <span>{{ t('Líquido') }}</span><span class="num text-success">{{ eur(p.net) }}</span>
      </p>
    </section>

    <div class="grid gap-6 sm:grid-cols-2">
      <section>
        <h3 class="eyebrow mb-1">
          {{ t('Acumulados y bases') }}
        </h3>
        <div v-for="[label, v] in facts" :key="label" class="row-line">
          <span class="text-muted">{{ label }}</span><span class="num">{{ eur(v) }}</span>
        </div>
      </section>
      <section v-if="p.employer.length">
        <h3 class="eyebrow mb-1">
          {{ t('Cotiza la empresa') }} · <span class="num">{{ eur(sum(p.employer, x => x[1])) }}</span>
        </h3>
        <p class="mb-1 text-xs text-muted">
          {{ t('Lo paga tu empresa aparte: no sale de tu sueldo.') }}
        </p>
        <div v-for="[label, v] in p.employer" :key="label" class="row-line">
          <span class="truncate text-muted">{{ label.replace(/\s*\(Informativo\)/i, '') }}</span><span class="num">{{ eur(v) }}</span>
        </div>
      </section>
    </div>

    <AppSheet :open="!!concept" nested :title="concept?.name" :description="concept?.sign === '+' ? t('Devengo') : t('Deducción')" @update:open="v => { if (!v) concept = null }">
      <template #body>
        <div v-if="concept" class="space-y-5">
          <div class="flex items-start gap-3 rounded-xl bg-elevated/50 px-4 py-3 text-sm">
            <UIcon name="i-lucide-sparkles" class="mt-0.5 size-4 shrink-0 text-primary" aria-hidden="true" />
            <p v-if="note" class="text-default">
              {{ note }}
            </p>
            <div v-else class="min-w-0 flex-1 space-y-2">
              <p class="text-muted">
                {{ canExplain ? t('Aún no hay una explicación de este concepto.') : t('Pregunta al Asistente qué es y por qué cambia.') }}
              </p>
              <UButton v-if="canExplain" :label="t('Explicar con IA')" icon="i-lucide-sparkles" size="sm" variant="soft" :loading="explaining" @click="explain" />
            </div>
          </div>
          <dl class="grid grid-cols-3 gap-2 text-sm">
            <div v-for="[label, v] in conceptFacts" :key="label" class="rounded-lg bg-elevated/60 px-3 py-2.5">
              <dt class="text-xs text-muted">
                {{ label }}
              </dt>
              <dd class="num mt-0.5 font-medium text-highlighted">
                {{ v }}
              </dd>
            </div>
          </dl>
          <div>
            <h3 class="eyebrow">
              {{ t('En cada nómina') }}
            </h3>
            <UChart
              type="bar"
              :data="history"
              index="x"
              :categories="[{ key: 'value', label: concept.name, color: concept.sign === '+' ? 'var(--chart-1)' : 'var(--chart-2)' }]"
              :legend="false"
              :format="eur0"
              :height="200"
              :aria-label="`${concept.name}: ${t('Mes a mes')}`"
              class="mt-2"
            />
          </div>
        </div>
      </template>
      <template #footer>
        <UButton :label="t('Cerrar')" color="neutral" variant="ghost" @click="concept = null" />
        <UButton :label="t('Preguntar a la IA')" icon="i-lucide-message-circle" @click="askAbout" />
      </template>
    </AppSheet>
  </div>
</template>
