<script setup lang="ts">
import type { TableColumn } from '@nuxt/ui'

const { t } = useI18n()
useHead({ title: `${t('Resumen')} · FinBites` })
const { data, list, current: a, all, year } = usePayslips()
const mobile = useIsMobile()

const view = ref<'cats' | 'net'>('cats')
const views = [{ label: t('Reparto'), value: 'cats' }, { label: t('Bruto y líquido'), value: 'net' }]
const rows = computed(() => {
  // Short month names in the language («Ene 2»: a month's second payslip).
  const labels = monthLabels(list.value).map(l => l.replace(/^\S+/, m => t(m)))
  return list.value.map((ps, i) => ({ id: ps.id, mes: labels[i], ...cats(ps), bruto: ps.gross, liquido: ps.net }))
})
// The chart's points are long-format ({ x: label, category, value }): map the label back to its payslip.
const openMonth = (pt: { datum: { x: string } } | null) => {
  const id = pt && rows.value.find(r => r.mes === pt.datum.x)?.id
  if (id) navigateTo({ path: '/nominas', query: { id } })
}
const series = computed(() => view.value === 'cats'
  ? CATEGORIES.map(c => ({ key: c.key, label: t(c.label), color: c.color }))
  : [{ key: 'bruto', label: t('Bruto'), color: 'var(--chart-2)' }, { key: 'liquido', label: t('Líquido'), color: 'var(--chart-1)' }])

// The hero: what was kept of the gross, and where the rest went.
const breakdown = computed(() => {
  if (!a.value) return []
  const total = sum(Object.values(a.value.cats), v => v)
  return CATEGORIES.map(c => ({ ...c, label: t(c.label), value: a.value!.cats[c.key], pct: a.value!.cats[c.key] / total * 100 })).filter(c => c.value > 0.5)
})
const kept = computed(() => a.value?.gross ? a.value.net / a.value.gross * 100 : 0)
// The year's shares (Tus acciones): what the payslips put into ESPP and RSU, and what they're worth today.
const { quote, lots, discount } = useShares()
const stock = computed(() => holding(lots.value.filter(l => l.year === a.value?.year)))
const invested = computed(() => stock.value.espp + stock.value.rsu)

// The top cards (useCards): formulas worked out on the year being looked at. In edit mode each can be changed
// (by hand or by the AI, CardEditor), moved or removed, and new ones added.
const { cards, save } = useCards()
const { profiles } = useRenta()
const cardInput = computed(() => cardData(data.value, profiles.value, a.value?.year ?? 0, discount.value, quote.value))
// A default card's label and hint are dictionary keys, translated before they're filled; anyone else's stay as written.
const shown = computed(() => cards.value.map(card => ({ card, ...showCard({ ...card, label: t(card.label), hint: t(card.hint) }, cardInput.value) })))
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
  if (confirm(t('¿Volver a las tarjetas de siempre? Se borran las que has creado o cambiado.'))) change(null)
}
const columns: TableColumn<Annual>[] = [
  { accessorKey: 'year', header: t('Año'), meta: { class: { td: 'font-semibold text-highlighted' } } },
  { accessorKey: 'count', header: t('Nóminas'), meta: { class: { th: 'text-right', td: 'text-right num' } } },
  money<Annual>('salary', t('Bruto salarial')),
  money<Annual>('earned', t('Atribuido al año')),
  money<Annual>('net', t('Líquido')),
  money<Annual>('withheld', t('IRPF retenido')),
  money<Annual>('ss', t('Seg. Social')),
  money<Annual>('espp', 'ESPP'),
  money<Annual>('refund', t('Renta estimada'), r => r.estimate.refund)
]
const years = computed(() => [...all.value].reverse())
const pick = (y: number) => { year.value = y }
</script>

<template>
  <UDashboardPanel id="home">
    <template #header>
      <AppNavbar :title="t('Resumen')" :description="a ? t('Tu {year} de un vistazo: lo que cobras, lo que pagas y cómo cambia', { year: a.year }) : t('Tus nóminas, analizadas')">
        <UTooltip v-if="data.length" :text="editing ? t('Terminar') : t('Personalizar tarjetas')">
          <UButton
            :icon="editing ? 'i-lucide-check' : 'i-lucide-sliders-horizontal'"
            color="neutral"
            :variant="editing ? 'soft' : 'ghost'"
            :aria-label="t('Personalizar tarjetas')"
            :aria-pressed="editing"
            class="hit"
            @click="editing = !editing"
          />
        </UTooltip>
      </AppNavbar>
    </template>

    <template #body>
      <NoData v-if="!data.length" />
      <template v-else-if="a">
        <MemoryQuestions />
        <!-- The year in one figure: what reached the account, and where the rest of the gross went. -->
        <section class="surface rise relative shrink-0 overflow-hidden p-5 sm:p-7" aria-labelledby="hero-title">
          <div aria-hidden="true" class="pointer-events-none absolute -top-32 -left-20 size-80 rounded-full bg-primary/8 blur-3xl" />
          <div class="relative grid gap-7 lg:grid-cols-[minmax(0,1fr)_minmax(0,21rem)] lg:gap-12">
            <div class="min-w-0">
              <p class="eyebrow">
                {{ a.year }} · {{ t('{n} nóminas', { n: a.count }) }}
              </p>
              <h2 id="hero-title" class="mt-3 text-sm font-medium text-muted">
                {{ t('Has cobrado') }}
              </h2>
              <p class="num display mt-1 text-[2.6rem] leading-none text-highlighted sm:text-[3.5rem]">
                {{ eur(a.net) }}
              </p>
              <p class="mt-3 text-sm text-muted">
                <I18nText k="netos, de {gross} brutos. Te quedas el {pct}.">
                  <template #gross>
                    <span class="num font-medium text-default">{{ eur(a.gross) }}</span>
                  </template>
                  <template #pct>
                    <span class="num font-semibold text-success">{{ pct(kept) }}</span>
                  </template>
                </I18nText>
              </p>
              <dl v-if="invested >= 0.5" class="mt-5 flex flex-wrap gap-x-10 gap-y-3">
                <div>
                  <dt class="text-sm text-muted">
                    {{ t('Invertido en acciones') }}
                  </dt>
                  <dd class="num mt-0.5 text-2xl font-semibold text-highlighted">
                    {{ eur(invested) }}
                  </dd>
                </div>
                <div>
                  <dt class="text-sm text-muted">
                    {{ t('Valen hoy') }}
                  </dt>
                  <dd v-if="quote && stock.shares" class="mt-0.5 flex items-baseline gap-2">
                    <span class="num text-2xl font-semibold text-highlighted">{{ eur(stock.value) }}</span>
                    <span class="num text-sm font-medium" :class="stock.gain >= 0 ? 'text-success' : 'text-error'">{{ stock.pct >= 0 ? '+' : '' }}{{ pct(stock.pct) }}</span>
                  </dd>
                  <dd v-else class="mt-1.5 text-sm text-muted">
                    {{ t('Escribe el ticker de tu empresa en Tus acciones.') }}
                  </dd>
                </div>
              </dl>

              <div class="mt-6 flex h-3.5 gap-0.5" role="img" :aria-label="t('A dónde va tu bruto: {list}', { list: breakdown.map(c => `${c.label} ${pct(c.pct)}`).join(', ') })">
                <UTooltip v-for="c in breakdown" :key="c.key" :text="`${c.label}: ${eur(c.value)} · ${pct(c.pct)}`" :ui="{ text: 'private' }">
                  <span class="h-full min-w-1 transition-opacity first:rounded-s-full last:rounded-e-full hover:opacity-80" :style="{ width: `${c.pct}%`, background: c.color }" />
                </UTooltip>
              </div>
              <p class="mt-2 text-xs text-muted">
                {{ t('Tu bruto, repartido: lo verde llega a tu cuenta.') }}
              </p>
            </div>

            <ul class="self-center" :aria-label="t('A dónde va tu bruto')">
              <li v-for="c in breakdown" :key="c.key" class="row-line">
                <span class="flex min-w-0 items-center gap-2.5"><i class="dot" :style="{ background: c.color }" />
                  <span class="min-w-0">
                    <span class="block truncate">{{ c.label }}</span>
                    <!-- What the payslips paid bought more at the plan's discount (Memoria): the shares' market price then. -->
                    <span v-if="c.key === 'espp' && stock.esppMarket - stock.espp >= 0.5" class="block truncate text-xs text-muted">
                      <I18nText k="A precio de mercado {amount}"><template #amount><span class="num">{{ eur(stock.esppMarket) }}</span></template></I18nText>
                    </span>
                  </span>
                </span>
                <span class="num"><span class="mr-2 text-xs text-muted">{{ pct(c.pct) }}</span><span class="font-medium text-highlighted">{{ eur(c.value) }}</span></span>
              </li>
            </ul>
          </div>
        </section>

        <!-- The cards: a row to swipe on phones, a grid elsewhere and while editing. -->
        <section :aria-label="t('Tus cifras')" class="shrink-0">
          <div v-if="editing" class="mb-3 flex flex-wrap items-center justify-between gap-2 rounded-xl bg-primary/8 px-4 py-3 ring ring-primary/15">
            <p class="flex items-center gap-2 text-sm text-default">
              <UIcon name="i-lucide-sliders-horizontal" class="size-4 shrink-0 text-primary" />{{ t('Cambia, ordena o quita las tarjetas, o crea una nueva con la IA.') }}
            </p>
            <div class="flex gap-2">
              <UButton :label="t('Restablecer')" icon="i-lucide-rotate-ccw" color="neutral" variant="ghost" size="sm" @click="reset" />
              <UButton :label="t('Listo')" size="sm" @click="editing = false" />
            </div>
          </div>
          <div
            :class="editing
              ? 'grid grid-cols-2 gap-3 md:grid-cols-3 xl:grid-cols-5'
              : 'max-sm:snap-row max-sm:-mx-4 max-sm:scroll-px-4 max-sm:px-4 max-sm:pb-1 sm:grid sm:grid-cols-3 sm:gap-3 xl:grid-cols-5'"
          >
            <div
              v-for="(c, i) in shown"
              :key="c.card.id"
              class="rise flex flex-col gap-1"
              :class="{ 'max-sm:w-[clamp(10.5rem,46vw,13rem)]': !editing }"
              :style="{ '--i': i + 1 }"
            >
              <StatCard :label="c.label" :value="c.value" :hint="c.hint" :tone="c.tone" :icon="c.card.icon" class="flex-1" />
              <div v-if="editing" class="flex justify-end">
                <UButton icon="i-lucide-chevron-left" color="neutral" variant="ghost" size="xs" :disabled="!i" :aria-label="t('Mover {name} antes', { name: c.label })" @click="move(i, -1)" />
                <UButton icon="i-lucide-chevron-right" color="neutral" variant="ghost" size="xs" :disabled="i === shown.length - 1" :aria-label="t('Mover {name} después', { name: c.label })" @click="move(i, 1)" />
                <UButton icon="i-lucide-pencil" color="neutral" variant="ghost" size="xs" :aria-label="t('Editar {name}', { name: c.label })" @click="edit(c.card)" />
                <UButton icon="i-lucide-trash-2" color="error" variant="ghost" size="xs" :aria-label="t('Quitar {name}', { name: c.label })" @click="change(cards.filter(x => x !== c.card))" />
              </div>
            </div>
            <button
              v-if="editing"
              type="button"
              class="flex min-h-32 flex-col items-center justify-center gap-1.5 rounded-xl border border-dashed border-accented text-sm text-muted transition-colors hover:bg-default hover:text-highlighted focus-visible:outline-2 focus-visible:outline-primary"
              @click="edit()"
            >
              <UIcon name="i-lucide-plus" class="size-5" aria-hidden="true" />
              {{ t('Añadir tarjeta') }}
            </button>
          </div>
        </section>
        <CardEditor v-model:open="editor.open" :card="editor.card" :data="cardInput" :year="a.year" @save="put" />

        <UCard>
          <template #header>
            <div class="flex flex-wrap items-center justify-between gap-3">
              <div>
                <h2 class="card-title">
                  {{ t('Mes a mes') }}
                </h2>
                <p class="card-hint">
                  {{ view === 'cats' ? t('A dónde fue el bruto de cada nómina.') : t('Lo que ganaste y lo que llegó a tu cuenta.') }} {{ t('Pulsa un mes para abrir su nómina.') }}
                </p>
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
            :height="mobile ? 240 : 300"
            :aria-label="t('Nóminas de {year}, mes a mes', { year: a.year })"
            class="cursor-pointer"
            @select="openMonth"
          />
        </UCard>

        <SharesCard />

        <MemoriesCard />

        <TrendChart />

        <UCard :ui="{ body: 'p-0 sm:p-0' }">
          <template #header>
            <h2 class="card-title">
              {{ t('Año a año') }}
            </h2>
            <p class="card-hint">
              {{ t('«Atribuido al año» cuenta los incentivos cobrados al año siguiente. Pulsa un año para verlo.') }}
            </p>
          </template>
          <!-- Phones: one row per year, the figures that matter; the full table on larger screens. -->
          <ul class="divide-y divide-default sm:hidden">
            <li v-for="y in years" :key="y.year">
              <button
                type="button"
                class="pressable flex w-full items-center justify-between gap-3 px-5 py-3.5 text-start active:bg-elevated/60"
                :aria-current="y.year === a.year ? 'true' : undefined"
                @click="pick(y.year)"
              >
                <div class="min-w-0">
                  <p class="display flex items-center gap-2 text-lg text-highlighted">
                    {{ y.year }}<span v-if="y.year === a.year" class="size-1.5 rounded-full bg-primary" />
                  </p>
                  <p class="text-xs text-muted">
                    {{ t('{n} nóminas', { n: y.count }) }} · {{ t('IRPF') }} <span class="num">{{ eur0(y.withheld) }}</span>
                  </p>
                </div>
                <div class="text-right">
                  <p class="num font-semibold text-highlighted">
                    {{ eur(y.net) }}
                  </p>
                  <p class="text-xs text-muted">
                    <I18nText k="líquido de {gross}"><template #gross><span class="num">{{ eur0(y.gross) }}</span></template></I18nText>
                  </p>
                </div>
              </button>
            </li>
          </ul>
          <UTable
            :data="years"
            :columns="columns"
            class="text-sm max-sm:hidden"
            :ui="{ tr: 'cursor-pointer' }"
            @select="(_e: Event, row: any) => pick(row.original.year)"
          />
        </UCard>
      </template>
    </template>
  </UDashboardPanel>
</template>
