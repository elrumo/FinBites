<script setup lang="ts">
import type { DropdownMenuItem, TableColumn } from '@nuxt/ui'

const { t, month, shortMonth, period } = useI18n()
useHead({ title: `${t('Nóminas')} · FinBites` })
const UBadge = resolveComponent('UBadge')
const UIcon = resolveComponent('UIcon')
const { data, list, year } = usePayslips()
const route = useRoute()
// Lite keeps payslips in the browser only: no server for work documents.
const { lite } = useRuntimeConfig().public

const selected = computed(() => data.value.find(p => p.id === route.query.id))
const open = computed({ get: () => !!selected.value, set: v => { if (!v) navigateTo({ query: {} }, { replace: true }) } })
watch(selected, (p) => { if (p) year.value = p.year }, { immediate: true })

const columns: TableColumn<Payslip>[] = [
  {
    id: 'period', header: t('Periodo'), footer: () => t('Total {year}', { year: year.value ?? '' }),
    cell: ({ row: { original: p } }) => h('div', { class: 'flex items-center gap-3' }, [
      h('span', { class: 'grid size-9 shrink-0 place-items-center rounded-lg bg-elevated text-[0.6875rem] font-semibold uppercase tracking-wide text-toned' }, shortMonth(p.month)),
      h('div', [
        h('p', { class: 'font-medium text-highlighted' }, month(p.month)),
        p.kind && p.kind !== 'Ordinaria' ? h('p', { class: 'text-xs text-muted' }, t(p.kind)) : null
      ])
    ])
  },
  money<Payslip>('gross', t('Bruto'), undefined, () => sum(list.value, p => p.gross)),
  money<Payslip>('ded', t('Deducciones'), undefined, () => sum(list.value, p => p.ded)),
  money<Payslip>('net', t('Líquido'), undefined, () => sum(list.value, p => p.net)),
  { id: 'rate', header: t('IRPF'), meta: { class: { th: 'text-right', td: 'text-right num' } }, cell: ({ row }) => pct(row.original.rate) },
  {
    id: 'status', header: t('Estado'),
    cell: ({ row: { original: p } }) => h(UBadge, p.status === 'ok'
      ? { label: t('Cuadra'), color: 'success', variant: 'subtle', icon: 'i-lucide-check' }
      : { label: t('Revisar'), color: 'warning', variant: 'subtle', icon: 'i-lucide-triangle-alert' })
  },
  { id: 'pdf', header: '', cell: ({ row }) => row.original.hasPdf ? h(UIcon, { name: 'i-lucide-paperclip', class: 'size-4 text-dimmed', 'aria-label': t('Con PDF') }) : null }
]

// The year at a glance, above the list.
const totals = computed(() => ({
  gross: sum(list.value, p => p.gross),
  net: sum(list.value, p => p.net),
  review: list.value.filter(p => p.status !== 'ok').length
}))
const openSlip = (id: string) => navigateTo({ query: { id } })

const csvNum = (v: number) => v.toFixed(2).replace('.', ',')
function exportCsv() {
  const head = [t('Año'), t('Mes'), t('Tipo'), t('Bruto'), t('Deducciones'), t('Líquido'), t('IRPF %'), t('Estado')]
  const lines = [...data.value].sort(byPeriod).map(p => [p.year, p.month, p.kind, csvNum(p.gross), csvNum(p.ded), csvNum(p.net), csvNum(p.rate), p.status].join(';'))
  download('nominas.csv', '﻿' + [head.join(';'), ...lines].join('\n'), 'text/csv')
}
const exportItems: DropdownMenuItem[] = [
  { label: t('CSV (Excel)'), icon: 'i-lucide-sheet', onSelect: exportCsv },
  { label: t('JSON (copia completa)'), icon: 'i-lucide-braces', onSelect: () => download('nominas.json', JSON.stringify(data.value, null, 1)) }
]
</script>

<template>
  <UDashboardPanel id="payslips">
    <template #header>
      <AppNavbar section="sueldo" :title="t('Nóminas')" :description="data.length ? t('Tus nóminas de {year}. Abre una para ver sus conceptos.', { year: year ?? '' }) : undefined">
        <UDropdownMenu v-if="data.length" :items="exportItems">
          <UButton icon="i-lucide-download" :label="t('Exportar')" color="neutral" variant="ghost" class="hit" :ui="{ label: 'max-sm:sr-only' }" />
        </UDropdownMenu>
      </AppNavbar>
    </template>

    <template #body>
      <NoData v-if="!data.length" />
      <template v-else>
        <!-- The year in three figures. -->
        <dl class="grid shrink-0 grid-cols-3 gap-2 sm:gap-3">
          <div class="surface rise px-4 py-3 sm:px-5 sm:py-4">
            <dt class="text-xs text-muted sm:text-sm">
              {{ t('Nóminas') }}
            </dt>
            <dd class="num display mt-0.5 text-lg text-highlighted sm:text-2xl">
              {{ list.length }}
            </dd>
          </div>
          <div class="surface rise px-4 py-3 sm:px-5 sm:py-4" style="--i: 1">
            <dt class="text-xs text-muted sm:text-sm">
              {{ t('Bruto') }}
            </dt>
            <dd class="num display mt-0.5 text-lg text-highlighted sm:text-2xl">
              <span class="sm:hidden">{{ eur0(totals.gross) }}</span><span class="max-sm:hidden">{{ eur(totals.gross) }}</span>
            </dd>
          </div>
          <div class="surface rise px-4 py-3 sm:px-5 sm:py-4" style="--i: 2">
            <dt class="text-xs text-muted sm:text-sm">
              {{ t('Líquido') }}
            </dt>
            <dd class="num display mt-0.5 text-lg text-success sm:text-2xl">
              <span class="sm:hidden">{{ eur0(totals.net) }}</span><span class="max-sm:hidden">{{ eur(totals.net) }}</span>
            </dd>
          </div>
        </dl>
        <UAlert
          v-if="totals.review"
          color="warning"
          variant="subtle"
          icon="i-lucide-triangle-alert"
          :title="t('{n} nóminas no cuadran', { n: totals.review })"
          :description="t('Ábrela para ver qué falla y léela de nuevo con otro modelo.')"
          class="shrink-0"
        />

        <!-- Phones: one tappable row per payslip, the net in front. -->
        <ul class="surface shrink-0 divide-y divide-default overflow-hidden sm:hidden" :aria-label="t('Nóminas')">
          <li v-for="p in list" :key="p.id">
            <button type="button" class="pressable flex w-full items-center gap-3 px-4 py-3 text-start active:bg-elevated/60" @click="openSlip(p.id)">
              <span class="grid size-10 shrink-0 place-items-center rounded-xl bg-elevated text-[0.6875rem] font-semibold uppercase tracking-wide text-toned">{{ shortMonth(p.month) }}</span>
              <span class="min-w-0 flex-1">
                <span class="flex items-center gap-1.5 font-medium text-highlighted">
                  {{ month(p.month) }}
                  <UIcon v-if="p.status !== 'ok'" name="i-lucide-triangle-alert" class="size-3.5 text-warning" :aria-label="t('Revisar')" />
                </span>
                <span class="block truncate text-xs text-muted">{{ p.kind && p.kind !== 'Ordinaria' ? `${t(p.kind)} · ` : '' }}{{ t('IRPF') }} <span class="num">{{ pct(p.rate) }}</span></span>
              </span>
              <span class="text-right">
                <span class="num block font-semibold text-highlighted">{{ eur(p.net) }}</span>
                <span class="block text-xs text-muted"><I18nText k="de {gross}"><template #gross><span class="num">{{ eur0(p.gross) }}</span></template></I18nText></span>
              </span>
              <UIcon name="i-lucide-chevron-right" class="size-4 shrink-0 text-dimmed" aria-hidden="true" />
            </button>
          </li>
        </ul>
        <UCard class="max-sm:hidden" :ui="{ body: 'p-0 sm:p-0' }">
          <UTable :data="list" :columns="columns" class="text-sm" :ui="{ tr: 'cursor-pointer' }" @select="(_e: Event, row: any) => openSlip(row.original.id)" />
        </UCard>
      </template>
      <WorkDocs v-if="!lite" class="shrink-0" />

      <AppSheet v-model:open="open" side :title="selected ? t('Nómina de {period}', { period: period(selected) }) : ''" width="sm:max-w-xl">
        <template #body>
          <PayslipDetail v-if="selected" :p="selected" />
        </template>
      </AppSheet>
    </template>
  </UDashboardPanel>
</template>
