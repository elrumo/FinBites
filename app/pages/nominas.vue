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

const columns: TableColumn<Payslip>[] = [
  {
    id: 'period', header: 'Periodo', footer: () => `Total ${year.value}`,
    cell: ({ row: { original: p } }) => h('div', { class: 'flex items-center gap-3' }, [
      h('span', { class: 'grid size-9 shrink-0 place-items-center rounded-lg bg-elevated text-[0.6875rem] font-semibold uppercase tracking-wide text-toned' }, MONTHS[p.month - 1]!.slice(0, 3)),
      h('div', [
        h('p', { class: 'font-medium text-highlighted' }, MONTHS[p.month - 1]),
        p.kind && p.kind !== 'Ordinaria' ? h('p', { class: 'text-xs text-muted' }, p.kind) : null
      ])
    ])
  },
  money<Payslip>('gross', 'Bruto', undefined, () => sum(list.value, p => p.gross)),
  money<Payslip>('ded', 'Deducciones', undefined, () => sum(list.value, p => p.ded)),
  money<Payslip>('net', 'Líquido', undefined, () => sum(list.value, p => p.net)),
  { id: 'rate', header: 'IRPF', meta: { class: { th: 'text-right', td: 'text-right num' } }, cell: ({ row }) => pct(row.original.rate) },
  {
    id: 'status', header: 'Estado',
    cell: ({ row: { original: p } }) => h(UBadge, p.status === 'ok'
      ? { label: 'Cuadra', color: 'success', variant: 'subtle', icon: 'i-lucide-check' }
      : { label: 'Revisar', color: 'warning', variant: 'subtle', icon: 'i-lucide-triangle-alert' })
  },
  { id: 'pdf', header: '', cell: ({ row }) => row.original.hasPdf ? h(UIcon, { name: 'i-lucide-paperclip', class: 'size-4 text-dimmed', 'aria-label': 'Con PDF' }) : null }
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
      <AppNavbar title="Nóminas" :description="data.length ? `Tus nóminas de ${year}. Abre una para ver sus conceptos.` : undefined">
        <UDropdownMenu v-if="data.length" :items="exportItems">
          <UButton icon="i-lucide-download" label="Exportar" color="neutral" variant="ghost" class="hit" :ui="{ label: 'max-sm:sr-only' }" />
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
              Nóminas
            </dt>
            <dd class="num display mt-0.5 text-lg text-highlighted sm:text-2xl">
              {{ list.length }}
            </dd>
          </div>
          <div class="surface rise px-4 py-3 sm:px-5 sm:py-4" style="--i: 1">
            <dt class="text-xs text-muted sm:text-sm">
              Bruto
            </dt>
            <dd class="num display mt-0.5 text-lg text-highlighted sm:text-2xl">
              <span class="sm:hidden">{{ eur0(totals.gross) }}</span><span class="max-sm:hidden">{{ eur(totals.gross) }}</span>
            </dd>
          </div>
          <div class="surface rise px-4 py-3 sm:px-5 sm:py-4" style="--i: 2">
            <dt class="text-xs text-muted sm:text-sm">
              Líquido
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
          :title="totals.review === 1 ? 'Una nómina no cuadra' : `${totals.review} nóminas no cuadran`"
          description="Ábrela para ver qué falla y léela de nuevo con otro modelo."
          class="shrink-0"
        />

        <!-- Phones: one tappable row per payslip, the net in front. -->
        <ul class="surface shrink-0 divide-y divide-default overflow-hidden sm:hidden" aria-label="Nóminas">
          <li v-for="p in list" :key="p.id">
            <button type="button" class="pressable flex w-full items-center gap-3 px-4 py-3 text-start active:bg-elevated/60" @click="openSlip(p.id)">
              <span class="grid size-10 shrink-0 place-items-center rounded-xl bg-elevated text-[0.6875rem] font-semibold uppercase tracking-wide text-toned">{{ MONTHS[p.month - 1]!.slice(0, 3) }}</span>
              <span class="min-w-0 flex-1">
                <span class="flex items-center gap-1.5 font-medium text-highlighted">
                  {{ MONTHS[p.month - 1] }}
                  <UIcon v-if="p.status !== 'ok'" name="i-lucide-triangle-alert" class="size-3.5 text-warning" aria-label="Revisar" />
                </span>
                <span class="block truncate text-xs text-muted">{{ p.kind && p.kind !== 'Ordinaria' ? `${p.kind} · ` : '' }}IRPF <span class="num">{{ pct(p.rate) }}</span></span>
              </span>
              <span class="text-right">
                <span class="num block font-semibold text-highlighted">{{ eur(p.net) }}</span>
                <span class="block text-xs text-muted">de <span class="num">{{ eur0(p.gross) }}</span></span>
              </span>
              <UIcon name="i-lucide-chevron-right" class="size-4 shrink-0 text-dimmed" aria-hidden="true" />
            </button>
          </li>
        </ul>
        <UCard class="max-sm:hidden" :ui="{ body: 'p-0 sm:p-0' }">
          <UTable :data="list" :columns="columns" class="text-sm" :ui="{ tr: 'cursor-pointer' }" @select="(_e: Event, row: any) => openSlip(row.original.id)" />
        </UCard>
      </template>

      <AppSheet v-model:open="open" side :title="selected ? `Nómina de ${periodLabel(selected)}` : ''" width="sm:max-w-xl">
        <template #body>
          <PayslipDetail v-if="selected" :p="selected" />
        </template>
      </AppSheet>
    </template>
  </UDashboardPanel>
</template>
