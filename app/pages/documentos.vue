<script setup lang="ts">
import { shownName } from '../../shared/utils/money'
import { DOC_KINDS } from '../../shared/utils/workdocs'
import type { DocumentItem, DocumentKind } from '../../shared/utils/documents'

// Documentos: every file the user uploaded (statements, a broker's PDFs, payslips, work documents), newest first, with
// what each brought (its movements in Movimientos, its payslips) and its file. Removing one asks whether what it
// brought goes too. GET /api/documents, DELETE /api/documents/:kind/:id.
const { t, shortDate, period } = useI18n()
useHead({ title: `${t('Documentos')} · FinBites` })
const toast = useToast()
const { byId, refresh: refreshAccounts } = useAccounts()
const { data: docs, status, refresh } = await useFetch<DocumentItem[]>('/api/documents', { default: () => [] })

const KINDS: Record<DocumentKind, { label: string, icon: string }> = {
  statement: { label: 'Extracto', icon: 'i-lucide-file-spreadsheet' },
  broker: { label: 'PDF del bróker', icon: 'i-lucide-chart-candlestick' },
  payslip: { label: 'Nómina', icon: 'i-lucide-receipt-text' },
  workdoc: { label: 'Del trabajo', icon: 'i-lucide-briefcase' }
}
const kind = ref<DocumentKind | '*'>('*')
const kindItems = computed(() => [{ value: '*', label: t('Todos') }, ...Object.entries(KINDS).filter(([k]) => docs.value.some(d => d.kind === k)).map(([value, k]) => ({ value, label: t(k.label), icon: k.icon }))])
const shown = computed(() => kind.value === '*' ? docs.value : docs.value.filter(d => d.kind === kind.value))

const icon = (d: DocumentItem) => d.workKind ? DOC_KINDS[d.workKind]?.icon ?? KINDS.workdoc.icon : KINDS[d.kind].icon
const accountName = (id?: string) => id && byId.value.get(id) ? shownName(byId.value.get(id)!) : undefined
const fileUrl = (d: DocumentItem, n: number) => `/api/documents/${d.kind}/${encodeURIComponent(d.id)}/file?n=${n}`
const movesUrl = (d: DocumentItem) => ({ path: '/movimientos', query: { account: d.account, import: d.id } })
// What it brought, in words: its movements or payslips (an older broker's import: how many it imported then).
const brought = (d: DocumentItem) => d.kind === 'payslip'
  ? d.slips!.map(s => period(s)).join(', ')
  : d.kind === 'workdoc' ? t(DOC_KINDS[d.workKind!]?.label ?? 'Otro documento') : t('{n} movimientos', { n: d.count })

// Removing one: what it brought goes with it, or stays. Nothing to ask when it brought nothing that can be told apart.
const removing = ref<DocumentItem>()
const open = computed({ get: () => !!removing.value, set: (v) => { if (!v) removing.value = undefined } })
const asks = computed(() => !!removing.value && removing.value.linked && removing.value.count > 0)
const busy = ref<'items' | 'keep'>()
async function remove(items: boolean) {
  const d = removing.value
  if (!d) return
  busy.value = items ? 'items' : 'keep'
  try {
    const r = await $fetch<{ removed: number }>(`/api/documents/${d.kind}/${encodeURIComponent(d.id)}`, { method: 'DELETE', query: items ? { items: 1 } : {} })
    toast.add({
      title: !r.removed ? t('Documento eliminado') : d.kind === 'payslip' ? t('Documento y {n} nóminas eliminados', { n: r.removed }) : t('Documento y {n} movimientos eliminados', { n: r.removed }),
      color: 'success', icon: 'i-lucide-check'
    })
    removing.value = undefined
    await Promise.all([refresh(), refreshAccounts(), d.kind === 'payslip' && refreshNuxtData('payslips')])
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    busy.value = undefined
  }
}
</script>

<template>
  <UDashboardPanel id="documents">
    <template #header>
      <AppNavbar :title="t('Documentos')" :description="t('Todo lo que has subido y lo que trajo cada uno')" :years="false" />
    </template>

    <template #body>
      <div v-if="status === 'pending' && !docs.length" class="grid place-items-center py-20">
        <UIcon name="i-lucide-loader-circle" class="size-6 animate-spin text-muted" />
      </div>
      <section v-else-if="!docs.length" class="surface mx-auto max-w-xl px-6 py-10 text-center">
        <UIcon name="i-lucide-folder-open" class="size-8 text-muted" />
        <p class="mt-3 text-sm text-muted">
          {{ t('Aún no has subido ningún documento: extractos de tu banco, PDF de tu bróker, nóminas o documentos del trabajo.') }}
        </p>
      </section>
      <UCard v-else class="mx-auto w-full max-w-3xl">
        <template #header>
          <div class="flex flex-wrap items-center justify-between gap-3">
            <h2 class="card-title">
              {{ t('{n} documentos', { n: shown.length }) }}
            </h2>
            <USelect v-model="kind" :items="kindItems" class="w-44" :aria-label="t('Tipo')" />
          </div>
        </template>
        <ul class="divide-y divide-default">
          <li v-for="d in shown" :key="`${d.kind}:${d.id}`" class="flex flex-wrap items-center gap-x-3 gap-y-2 py-3">
            <span class="grid size-9 shrink-0 place-items-center rounded-xl bg-elevated text-toned">
              <UIcon :name="icon(d)" class="size-4" aria-hidden="true" />
            </span>
            <span class="min-w-0 flex-1">
              <span class="block truncate text-sm font-medium text-highlighted">{{ d.name || t(KINDS[d.kind].label) }}</span>
              <span class="block truncate text-xs text-muted">
                {{ t(KINDS[d.kind].label) }}<template v-if="accountName(d.account)"> · {{ accountName(d.account) }}</template> · {{ brought(d) }}<template v-if="d.at"> · {{ shortDate(d.at) }}</template>
              </span>
            </span>
            <span class="flex shrink-0 items-center gap-1 max-sm:w-full max-sm:justify-end">
              <UButton v-if="d.linked && d.count && d.account" :to="movesUrl(d)" :label="t('Movimientos')" icon="i-lucide-arrow-left-right" color="neutral" variant="ghost" size="sm" />
              <UButton v-if="d.kind === 'payslip' && d.slips?.length" :to="{ path: '/nominas', query: { id: d.slips[0]!.id } }" :label="d.slips.length > 1 ? t('Nóminas') : t('Nómina')" icon="i-lucide-receipt-text" color="neutral" variant="ghost" size="sm" />
              <UTooltip v-for="(f, n) in d.files" :key="n" :text="d.files.length > 1 ? f : t('Abrir el archivo')">
                <UButton :href="fileUrl(d, n)" target="_blank" external icon="i-lucide-file-search" :aria-label="t('Abrir {name}', { name: f })" color="neutral" variant="ghost" size="sm" class="hit" />
              </UTooltip>
              <UTooltip :text="t('Eliminar')">
                <UButton icon="i-lucide-trash-2" color="error" variant="ghost" size="sm" class="hit" :aria-label="t('Eliminar {name}', { name: d.name })" @click="removing = d" />
              </UTooltip>
            </span>
          </li>
        </ul>
        <p v-if="docs.some(d => d.kind !== 'workdoc' && !d.files.length)" class="mt-3 text-xs text-muted">
          {{ t('Los documentos subidos antes de que FinBites los guardara no tienen archivo que abrir.') }}
        </p>
      </UCard>

      <AppSheet v-model:open="open" :title="removing ? t('¿Eliminar «{name}»?', { name: removing.name || t(KINDS[removing.kind].label) }) : ''" :description="removing && asks ? (removing.kind === 'payslip' ? t('Se leyeron {n} nóminas de este PDF. ¿Las eliminas también, o las dejas sin el PDF?', { n: removing.count }) : t('Trajo {n} movimientos que siguen aquí. ¿Los eliminas también, o los dejas?', { n: removing.count })) : t('El archivo se borra y no se puede recuperar.')" :dismissible="!busy">
        <template #footer>
          <template v-if="removing && asks">
            <UButton :label="removing.kind === 'payslip' ? t('Eliminar también las nóminas') : t('Eliminar también los movimientos')" color="error" :loading="busy === 'items'" :disabled="!!busy" @click="remove(true)" />
            <UButton :label="removing.kind === 'payslip' ? t('Dejar las nóminas') : t('Dejar los movimientos')" color="neutral" variant="outline" :loading="busy === 'keep'" :disabled="!!busy" @click="remove(false)" />
          </template>
          <UButton v-else :label="t('Eliminar')" color="error" :loading="!!busy" @click="remove(false)" />
          <UButton :label="t('Cancelar')" color="neutral" variant="ghost" :disabled="!!busy" @click="removing = undefined" />
        </template>
      </AppSheet>
    </template>
  </UDashboardPanel>
</template>
