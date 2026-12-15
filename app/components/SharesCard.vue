<script setup lang="ts">
import type { TableColumn } from '@nuxt/ui'

// Resumen › Tus acciones: what the ESPP and RSU in the payslips cost, and what they are worth at today's price and exchange rate.
const { ticker, quote: q, error, status, lots } = useShares()
const draft = ref(ticker.value)
const save = () => { draft.value = ticker.value = draft.value.trim().toUpperCase() }

type Row = Holding & { year: number }
const rows = computed<Row[]>(() => holdingsByYear(lots.value))
const all = computed(() => holding(lots.value))
const money2 = (v: number, currency: string) => v.toLocaleString('es-ES', { style: 'currency', currency })
const signed = (v: number) => `${v >= 0 ? '+' : ''}${eur(v)}`
const tone = (v: number) => v >= 0 ? 'text-success' : 'text-error'
const gainCell = (r: Holding) => h('span', { class: ['num', tone(r.gain)] }, `${signed(r.gain)} · ${r.pct >= 0 ? '+' : ''}${pct(r.pct)}`)
const right = { class: { th: 'text-right', td: 'text-right num' } }
const columns = computed<TableColumn<Row>[]>(() => [
  { accessorKey: 'year', header: 'Año', footer: 'Total' },
  money<Row>('espp', 'ESPP aportado', undefined, () => all.value.espp),
  money<Row>('rsu', 'RSU recibidas', undefined, () => all.value.rsu),
  ...(q.value
    ? [
        { id: 'shares', header: 'Acciones', meta: right, cell: ({ row }) => row.original.shares.toLocaleString('es-ES', { maximumFractionDigits: 2 }), footer: () => h('span', { class: 'num' }, all.value.shares.toLocaleString('es-ES', { maximumFractionDigits: 2 })) },
        { id: 'avg', header: 'Precio medio', meta: right, cell: ({ row }) => money2(row.original.avg, q.value!.currency) },
        money<Row>('value', 'Valor hoy', undefined, () => all.value.value),
        { id: 'gain', header: 'Ganancia', meta: right, cell: ({ row }) => gainCell(row.original), footer: () => gainCell(all.value) }
      ] satisfies TableColumn<Row>[]
    : [])
])
</script>

<template>
  <UCard v-if="lots.length" :ui="{ body: 'p-0 sm:p-0' }">
    <template #header>
      <div class="flex flex-wrap items-start justify-between gap-3">
        <div>
          <h2 class="card-title">Tus acciones</h2>
          <p class="text-xs text-muted">
            ESPP comprado con la nómina y RSU recibidas (en bruto), al cierre del mes de cada nómina y en euros al cambio de ese día.
          </p>
          <p v-if="q" class="mt-1 text-xs text-muted">
            {{ q.name }} · <span class="num">{{ money2(q.price, q.currency) }}</span>
            <template v-if="q.currency !== 'EUR'"> = <span class="num">{{ eur(q.eur) }}</span> · 1 {{ q.currency }} = <span class="num">{{ q.rate.toLocaleString('es-ES', { maximumFractionDigits: 4 }) }} €</span></template>
            · {{ new Date(q.time).toLocaleString('es-ES', { dateStyle: 'short', timeStyle: 'short' }) }}
          </p>
          <p v-else-if="error" class="mt-1 text-xs text-error">{{ error.statusMessage || 'No se pudo consultar la cotización' }}</p>
          <p v-else class="mt-1 text-xs text-muted">Escribe el ticker de tu empresa para ver cuánto valen hoy.</p>
        </div>
        <form class="flex gap-2" @submit.prevent="save">
          <UInput v-model="draft" placeholder="Ticker, p. ej. IBM" aria-label="Ticker de tu empresa" size="sm" class="w-36" :loading="status === 'pending'" />
          <UButton type="submit" label="Ver" size="sm" color="neutral" variant="outline" />
        </form>
      </div>
      <div v-if="q" class="mt-4 grid grid-cols-2 gap-3 md:grid-cols-4">
        <div>
          <p class="eyebrow">ESPP aportado</p>
          <p class="stat-value">{{ eur(all.espp) }}</p>
        </div>
        <div>
          <p class="eyebrow">RSU recibidas</p>
          <p class="stat-value">{{ eur(all.rsu) }}</p>
        </div>
        <div>
          <p class="eyebrow">Valen hoy</p>
          <p class="stat-value">{{ eur(all.value) }}</p>
        </div>
        <div>
          <p class="eyebrow">Ganancia</p>
          <p class="stat-value" :class="tone(all.gain)">{{ signed(all.gain) }}</p>
          <p class="text-xs text-muted private">{{ all.pct >= 0 ? '+' : '' }}{{ pct(all.pct) }} · {{ all.shares.toLocaleString('es-ES', { maximumFractionDigits: 2 }) }} acciones</p>
        </div>
      </div>
    </template>
    <UTable :data="rows" :columns="columns" class="text-sm" />
  </UCard>
</template>
