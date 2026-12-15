<script setup lang="ts">
import type { TableColumn } from '@nuxt/ui'

useHead({ title: 'Resumen · financeBites' })
const { data, list, current: a, all } = usePayslips()

const view = ref<'cats' | 'net'>('cats')
const views = [{ label: 'Reparto', value: 'cats' }, { label: 'Bruto y líquido', value: 'net' }]
const rows = computed(() => {
  const labels = monthLabels(list.value)
  return list.value.map((ps, i) => ({ id: ps.id, mes: labels[i], ...cats(ps), bruto: ps.gross, liquido: ps.net }))
})
// The chart's points are long-format ({ x: label, category, value }): map the label back to its payslip.
const openMonth = (pt: { datum: { x: string } } | null) => {
  const id = pt && rows.value.find(r => r.mes === pt.datum.x)?.id
  if (id) navigateTo({ path: '/nominas', query: { id } })
}
const series = computed(() => view.value === 'cats'
  ? CATEGORIES.map(c => ({ key: c.key, label: c.label, color: c.color }))
  : [{ key: 'bruto', label: 'Bruto', color: 'var(--chart-2)' }, { key: 'liquido', label: 'Líquido', color: 'var(--chart-1)' }])

const breakdown = computed(() => {
  if (!a.value) return []
  const total = sum(Object.values(a.value.cats), v => v)
  return CATEGORIES.map(c => ({ ...c, value: a.value!.cats[c.key], pct: a.value!.cats[c.key] / total * 100 })).filter(c => c.value > 0.5)
})

// The top cards (useCards): formulas worked out on the year being looked at. In edit mode each can be changed
// (by hand or by the AI, CardEditor), moved or removed, and new ones added.
const { cards, save } = useCards()
const { profiles } = useRenta()
const cardInput = computed(() => cardData(data.value, profiles.value, a.value?.year ?? 0))
const shown = computed(() => cards.value.map(card => ({ card, ...showCard(card, cardInput.value) })))
const editing = ref(false)
const editor = reactive<{ open: boolean, card?: Card }>({ open: false })
const edit = (card?: Card) => Object.assign(editor, { open: true, card })
const toast = useToast()
const change = (next: Card[] | null) => save(next).catch(e => toast.add({ title: errorMessage(e), color: 'error', icon: 'i-lucide-circle-alert' }))
const move = (i: number, by: number) => {
  const next = [...cards.value]
  next.splice(i + by, 0, ...next.splice(i, 1))
  change(next)
}
const put = (card: Card) => change(cards.value.some(c => c.id === card.id)
  ? cards.value.map(c => c.id === card.id ? card : c)
  : [...cards.value, card])
function reset() {
  if (confirm('¿Volver a las tarjetas de siempre? Se borran las que has creado o cambiado.')) change(null)
}
const columns: TableColumn<Annual>[] = [
  { accessorKey: 'year', header: 'Año' },
  { accessorKey: 'count', header: 'Nóminas', meta: { class: { th: 'text-right', td: 'text-right num' } } },
  money<Annual>('salary', 'Bruto salarial'),
  money<Annual>('earned', 'Atribuido al año'),
  money<Annual>('net', 'Líquido'),
  money<Annual>('withheld', 'IRPF retenido'),
  money<Annual>('ss', 'Seg. Social'),
  money<Annual>('espp', 'ESPP'),
  money<Annual>('refund', 'Renta estimada', r => r.estimate.refund)
]
</script>

<template>
  <UDashboardPanel id="home">
    <template #header>
      <AppNavbar title="Resumen">
        <UTooltip v-if="data.length" :text="editing ? 'Terminar' : 'Personalizar tarjetas'">
          <UButton
            :icon="editing ? 'i-lucide-check' : 'i-lucide-layout-dashboard'"
            color="neutral"
            :variant="editing ? 'soft' : 'ghost'"
            aria-label="Personalizar tarjetas"
            :aria-pressed="editing"
            @click="editing = !editing"
          />
        </UTooltip>
      </AppNavbar>
    </template>

    <template #body>
      <NoData v-if="!data.length" />
      <template v-else-if="a">
        <div v-if="editing" class="flex flex-wrap items-center justify-between gap-2">
          <p class="text-sm text-muted">Cambia, ordena o quita las tarjetas, o crea una nueva con la IA.</p>
          <div class="flex gap-2">
            <UButton label="Restablecer" icon="i-lucide-rotate-ccw" color="neutral" variant="ghost" size="sm" @click="reset" />
            <UButton label="Listo" size="sm" @click="editing = false" />
          </div>
        </div>
        <div class="grid gap-3 grid-cols-2 md:grid-cols-3 xl:grid-cols-5">
          <div v-for="(c, i) in shown" :key="c.card.id" class="flex flex-col gap-1">
            <StatCard :label="c.label" :value="c.value" :hint="c.hint" :tone="c.tone" :icon="c.card.icon" class="flex-1" />
            <div v-if="editing" class="flex justify-end">
              <UButton icon="i-lucide-chevron-left" color="neutral" variant="ghost" size="xs" :disabled="!i" :aria-label="`Mover ${c.label} antes`" @click="move(i, -1)" />
              <UButton icon="i-lucide-chevron-right" color="neutral" variant="ghost" size="xs" :disabled="i === shown.length - 1" :aria-label="`Mover ${c.label} después`" @click="move(i, 1)" />
              <UButton icon="i-lucide-pencil" color="neutral" variant="ghost" size="xs" :aria-label="`Editar ${c.label}`" @click="edit(c.card)" />
              <UButton icon="i-lucide-trash-2" color="error" variant="ghost" size="xs" :aria-label="`Quitar ${c.label}`" @click="change(cards.filter(x => x !== c.card))" />
            </div>
          </div>
          <button
            v-if="editing"
            type="button"
            class="flex min-h-28 flex-col items-center justify-center gap-1 rounded-lg border border-dashed border-accented text-sm text-muted transition-colors hover:bg-elevated/50 hover:text-highlighted focus-visible:outline-2 focus-visible:outline-primary"
            @click="edit()"
          >
            <UIcon name="i-lucide-plus" class="size-5" aria-hidden="true" />
            Añadir tarjeta
          </button>
        </div>
        <CardEditor v-model:open="editor.open" :card="editor.card" :data="cardInput" :year="a.year" @save="put" />

        <div class="grid gap-4 lg:grid-cols-5">
          <UCard class="lg:col-span-3">
            <template #header>
              <div class="flex flex-wrap items-center justify-between gap-2">
                <div>
                  <h2 class="card-title">Mes a mes</h2>
                  <p class="text-xs text-muted">Pulsa un mes para abrir la nómina.</p>
                </div>
                <UTabs v-model="view" :items="views" :content="false" size="xs" />
              </div>
            </template>
            <UChart
              :key="view"
              type="bar"
              :data="rows"
              index="mes"
              :categories="series"
              :stacked="view === 'cats'"
              :format="eur0"
              :height="300"
              :aria-label="`Nóminas de ${a.year}, mes a mes`"
              class="cursor-pointer"
              @select="openMonth"
            />
          </UCard>
          <UCard class="lg:col-span-2">
            <template #header>
              <h2 class="card-title">A dónde va tu bruto</h2>
              <p class="text-xs text-muted">{{ a.year }} · <span class="num">{{ eur(a.gross) }}</span></p>
            </template>
            <div class="flex h-3 overflow-hidden rounded-full" role="img" :aria-label="breakdown.map(c => `${c.label} ${pct(c.pct)}`).join(', ')">
              <UTooltip v-for="c in breakdown" :key="c.key" :text="`${c.label}: ${eur(c.value)} · ${pct(c.pct)}`" :ui="{ text: 'private' }">
                <span class="h-full transition-opacity hover:opacity-80" :style="{ width: `${c.pct}%`, background: c.color }" />
              </UTooltip>
            </div>
            <ul class="mt-4">
              <li v-for="c in breakdown" :key="c.key" class="row-line">
                <span class="flex items-center gap-2"><i class="dot" :style="{ background: c.color }" />{{ c.label }}</span>
                <span class="num"><span class="text-muted text-xs mr-2">{{ pct(c.pct) }}</span>{{ eur(c.value) }}</span>
              </li>
            </ul>
          </UCard>
        </div>

        <SharesCard />

        <TrendChart />

        <UCard :ui="{ body: 'p-0 sm:p-0' }">
          <template #header>
            <h2 class="card-title">Comparativa anual</h2>
            <p class="text-xs text-muted">«Atribuido al año» cuenta los incentivos cobrados al año siguiente.</p>
          </template>
          <UTable :data="[...all].reverse()" :columns="columns" class="text-sm" />
        </UCard>
      </template>
    </template>
  </UDashboardPanel>
</template>
