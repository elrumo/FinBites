<script setup lang="ts">
import type { DropdownMenuItem, TableColumn } from '@nuxt/ui'

useHead({ title: 'Nóminas · financeBites' })
const UBadge = resolveComponent('UBadge')
const UIcon = resolveComponent('UIcon')
const { data, list, year } = usePayslips()
const route = useRoute()

const selected = computed(() => data.value.find(p => p.id === route.query.id))
const open = computed({ get: () => !!selected.value, set: v => { if (!v) navigateTo({ query: {} }, { replace: true }) } })
watch(selected, (p) => { if (p) year.value = p.year }, { immediate: true })

// Phones keep Periodo, Bruto and Líquido; the rest live in the slideover.
const wide = (c: TableColumn<Payslip>): TableColumn<Payslip> => {
  const k = (c.meta?.class ?? {}) as Record<string, string>
  return { ...c, meta: { class: { th: `${k.th ?? ''} max-sm:hidden`, td: `${k.td ?? ''} max-sm:hidden`, tf: `${k.tf ?? ''} max-sm:hidden` } } }
}
const columns: TableColumn<Payslip>[] = [
  {
    id: 'period', header: 'Periodo', footer: () => `Total ${year.value}`, meta: { class: { tf: 'font-semibold' } },
    cell: ({ row: { original: p } }) => h('div', [
      h('p', { class: 'font-medium text-highlighted' }, MONTHS[p.month - 1]),
      p.kind && p.kind !== 'Ordinaria' ? h('p', { class: 'text-xs text-muted' }, p.kind) : null
    ])
  },
  money<Payslip>('gross', 'Bruto', undefined, () => sum(list.value, p => p.gross)),
  wide(money<Payslip>('ded', 'Deducciones', undefined, () => sum(list.value, p => p.ded))),
  money<Payslip>('net', 'Líquido', undefined, () => sum(list.value, p => p.net)),
  wide({ id: 'rate', header: 'IRPF', meta: { class: { th: 'text-right', td: 'text-right num' } }, cell: ({ row }) => pct(row.original.rate) }),
  wide({
    id: 'status', header: 'Estado',
    cell: ({ row: { original: p } }) => h(UBadge, p.status === 'ok'
      ? { label: 'Cuadra', color: 'success', variant: 'subtle', icon: 'i-lucide-check' }
      : { label: 'Revisar', color: 'warning', variant: 'subtle', icon: 'i-lucide-triangle-alert' })
  }),
  { id: 'pdf', header: '', cell: ({ row }) => row.original.hasPdf ? h(UIcon, { name: 'i-lucide-paperclip', class: 'size-4 text-dimmed', 'aria-label': 'Con PDF' }) : null }
]

const csvNum = (v: number) => v.toFixed(2).replace('.', ',')
function exportCsv() {
  const head = ['Año', 'Mes', 'Tipo', 'Bruto', 'Deducciones', 'Líquido', 'IRPF %', 'Estado']
  const lines = [...data.value].sort(byPeriod).map(p => [p.year, p.month, p.kind, csvNum(p.gross), csvNum(p.ded), csvNum(p.net), csvNum(p.rate), p.status].join(';'))
  download('nominas.csv', '﻿' + [head.join(';'), ...lines].join('\n'), 'text/csv')
}
const exportItems: DropdownMenuItem[] = [
  { label: 'CSV (Excel)', icon: 'i-lucide-sheet', onSelect: exportCsv },
  { label: 'JSON (copia completa)', icon: 'i-lucide-braces', onSelect: () => download('nominas.json', JSON.stringify(data.value, null, 1)) }
]
</script>

<template>
  <UDashboardPanel id="payslips">
    <template #header>
      <AppNavbar title="Nóminas">
        <UDropdownMenu v-if="data.length" :items="exportItems">
          <UButton icon="i-lucide-download" label="Exportar" color="neutral" variant="outline" class="max-sm:hidden" />
        </UDropdownMenu>
      </AppNavbar>
    </template>

    <template #body>
      <NoData v-if="!data.length" />
      <UCard v-else :ui="{ body: 'p-0 sm:p-0' }">
        <UTable :data="list" :columns="columns" class="text-sm" :ui="{ tr: 'cursor-pointer' }" @select="(_e: Event, row: any) => navigateTo({ query: { id: row.original.id } })" />
      </UCard>

      <USlideover v-model:open="open" :title="selected ? `Nómina de ${periodLabel(selected)}` : ''" :ui="{ content: 'sm:max-w-2xl' }">
        <template #body>
          <PayslipDetail v-if="selected" :p="selected" />
        </template>
      </USlideover>
    </template>
  </UDashboardPanel>
</template>
