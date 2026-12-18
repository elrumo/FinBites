<script setup lang="ts">
// Renta › Lo que dicen tus cuentas: the year's sales with their gains (the oldest shares first, the payslips' ESPP and
// RSU at what they cost), dividends and interest from the accounts, and what the AI finds in the bank movements
// (a stock plan's sale, unemployment benefit, rent, donations…), each added to the estimate once checked. Below, the
// payslips' share lots and the security each is, guessed or linked by hand (shared/utils/taxable.ts,
// server/utils/renta.ts rentaMovesFor and rentaScan).
const props = defineProps<{ year: number }>()
const { t, shortDate, shortMonth, period } = useI18n()
const toast = useToast()
const { profiles, save, keep } = useRenta()
const models = useModels()
const model = ref<string>()
watchEffect(() => { model.value ??= models.value[0] })
const { data: m, refresh } = useFetch<TaxMoves>('/api/renta/moves', { query: { year: toRef(props, 'year') } })

const profile = (year: number) => profiles.value.find(p => p.year === year) ?? emptyProfile(year)
const p = computed(() => profile(props.year))
async function change(...next: TaxProfile[]) {
  try {
    for (const x of next) await save(x)
    await refresh()
  } catch (e) {
    toast.add({ title: errorMessage(e), color: 'error', icon: 'i-lucide-circle-alert' })
  }
}

// ---- What goes into the estimate ----
const r2 = (v: number) => Math.round(v * 100) / 100
const gainsItem = computed<RentaItem | undefined>(() => {
  const g = m.value?.gains
  if (!g || !m.value!.sales.length) return
  const notes = [t('{n} ventas, primero las acciones más antiguas (FIFO, art. 37.2 LIRPF): ganancias {won}, pérdidas {lost}', { n: m.value!.sales.length, won: eur(g.won), lost: eur(-g.lost) })]
  if (g.deferred) notes.push(t('{amount} de pérdidas aplazadas por recompra (art. 33.5.f LIRPF)', { amount: eur(g.deferred) }))
  if (g.unknown) notes.push(t('{n} sin coste conocido, no sumadas', { n: g.unknown }))
  return { kind: 'savings', label: t('Ventas de acciones y fondos {year}', { year: props.year }), amount: g.net, note: notes.join('; ') }
})
const incomeItem = computed<RentaItem | undefined>(() => {
  const i = m.value?.income
  return i && { kind: 'savings', label: t('Dividendos e intereses {year}', { year: props.year }), amount: r2(i.dividends + i.interest), note: t('Cobrados en tus cuentas. Si te los pagaron netos, el bruto está en el certificado de tu banco o bróker.') }
})
// ponytail: capped at the savings scale's first 19 %, not the real average rate (art. 80 LIRPF).
const abroadItem = computed<RentaItem | undefined>(() => {
  const i = m.value?.income
  return i && { kind: 'extraDed', label: t('Doble imposición internacional {year}', { year: props.year }), amount: r2(Math.min(i.withheld, 0.19 * i.dividends)), note: t('Impuestos retenidos en el extranjero sobre tus dividendos, hasta el 19 % de lo cobrado (art. 80 LIRPF).') }
})
const foundItems = computed(() => (m.value?.found ?? []).filter(f => !f.sale))
const items = computed(() => [gainsItem.value, incomeItem.value, abroadItem.value, ...foundItems.value].filter((x): x is RentaItem => !!x && Math.abs(x.amount) >= 0.01))
/** new: not in the estimate; changed: there, with another amount; in: as it is. */
function state(x: RentaItem) {
  const had = p.value.items.find(i => i.label.toLowerCase() === x.label.toLowerCase())
  return !had ? 'new' : Math.abs(had.amount - x.amount) < 0.01 ? 'in' : 'changed'
}
const pending = computed(() => items.value.filter(x => state(x) !== 'in'))
const add = (...xs: RentaItem[]) => change(mergeProfile(p.value, [], xs.map(({ kind, label, amount, note }) => ({ kind, label, amount, note }))))

// ---- AI ----
const busy = ref(false)
const error = ref('')
async function scan() {
  busy.value = true
  error.value = ''
  try {
    keep(await $fetch<TaxProfile>('/api/renta/scan', { method: 'POST', body: { year: props.year, model: model.value } }))
    await refresh()
  } catch (e) {
    error.value = errorMessage(e)
  } finally {
    busy.value = false
  }
}
/** A find the user says doesn't count: out of the list, and its movements out of the next search. */
const drop = (ids: string[]) => change({ ...p.value, found: p.value.found?.filter(f => f.ids[0] !== ids[0]), skipped: [...p.value.skipped ?? [], ...ids] })

// ---- Linking shares ----
const AUTO = 'auto'
const choices = computed(() => (m.value?.securities ?? []).map(s => ({ label: s.name === s.id ? s.id : `${s.name} · ${s.id}`, value: s.id })))
const company = computed(() => m.value?.company && (m.value.securities.find(s => s.id === m.value!.company)?.name ?? m.value.company))
const lotChoices = computed(() => [{ label: company.value ? t('Automático: {name}', { name: company.value }) : t('Automático'), value: AUTO }, ...choices.value])
const linkProfile = (year: number, keys: string[], sec: string) => {
  const links = { ...profile(year).links }
  for (const k of keys) {
    if (sec === AUTO) delete links[k]
    else links[k] = sec
  }
  return { ...profile(year), links }
}
const linkLot = (key: string, sec: string) => change(linkProfile(Number(key.slice(0, 4)), [key], sec))
const linkAll = (sec: string) => {
  const keys = (m.value?.lots ?? []).map(l => l.key)
  change(...[...new Set(keys.map(k => Number(k.slice(0, 4))))].map(y => linkProfile(y, keys.filter(k => k.startsWith(`${y}-`)), sec)))
}
const linkSale = (s: TaxSale, sec: string) => change({ ...p.value, found: p.value.found?.map(f => f.ids[0] === s.id ? { ...f, security: sec } : f) })
const allLinked = ref<string>()

// ---- Words ----
const units = (n: number) => n.toLocaleString('es-ES', { maximumFractionDigits: 4 })
const signed = (v: number) => `${v > 0 ? '+' : ''}${eur(v)}`
const FROM: Record<TaxSale['from'][number]['kind'], string> = { buy: 'compra del {date}', espp: 'ESPP de la nómina, {date}', rsu: 'RSU de la nómina, {date}', avg: 'al precio medio de tu bróker' }
const fromText = (f: TaxSale['from'][number]) => `${units(f.units)} × ${t(FROM[f.kind], { date: shortDate(f.date) })} (${eur(f.cost)})`
const WARN: Record<SaleWarning, string> = {
  noSecurity: '¿De qué acciones era esta venta? Elígelo para calcular lo que ganaste.',
  noPrice: 'No hay cotización de ese día para saber cuántas acciones eran.',
  noCost: 'No sé lo que costaron: añade sus compras (importa el extracto del bróker) o súmalo a mano.',
  avgCost: 'Parte de las acciones son de antes de lo que tiene la app: cuestan lo que dice el precio medio de tu bróker.',
  noRate: 'Falta el cambio de divisa de ese día.'
}
const lotWhen = (l: TaxMoves['lots'][number]) => {
  const [a, b] = [l.months[0]!, l.months.at(-1)!].map(x => ({ year: Number(x.slice(0, 4)), month: Number(x.slice(5, 7)) }))
  return a!.year === b!.year && a!.month === b!.month ? period(b!) : `${shortMonth(a!.month)}${a!.year === b!.year ? '' : ` ${a!.year}`} – ${period(b!)}`
}
const empty = computed(() => m.value && !m.value.sales.length && !items.value.length && !m.value.found.length)
</script>

<template>
  <UCard v-if="m">
    <template #header>
      <div class="flex flex-wrap items-start justify-between gap-3">
        <div class="flex min-w-0 gap-3">
          <span class="grid size-9 shrink-0 place-items-center rounded-lg bg-primary/10 text-primary" aria-hidden="true">
            <UIcon name="i-lucide-receipt-text" class="size-4.5" />
          </span>
          <div class="min-w-0">
            <h2 class="card-title">{{ t('Lo que dicen tus cuentas') }}</h2>
            <p class="card-hint max-w-prose">
              {{ t('Ventas, dividendos e intereses de {year} en tus cuentas, y lo que la IA encuentra en tus movimientos. Revísalo y súmalo a la estimación.', { year }) }}
            </p>
          </div>
        </div>
        <div class="flex gap-2 max-sm:w-full">
          <ModelSelect v-model="model" size="sm" class="w-44 max-sm:flex-1" />
          <UButton icon="i-lucide-sparkles" :label="t('Buscar con la IA')" size="sm" :loading="busy" @click="scan" />
        </div>
      </div>
    </template>

    <div class="space-y-6">
      <p v-if="busy" class="flex items-center gap-2 text-sm text-muted" aria-live="polite">
        <UIcon name="i-lucide-loader-circle" class="size-4 animate-spin" /> {{ t('Leyendo tus movimientos de {year}…', { year }) }}
      </p>
      <UAlert v-if="error" color="error" variant="subtle" icon="i-lucide-circle-alert" :title="error" />
      <p v-if="empty" class="text-sm text-muted">
        {{ t('No hay ventas, dividendos ni intereses de {year} en tus cuentas. Busca con la IA otros ingresos y deducciones en tus movimientos.', { year }) }}
      </p>

      <!-- Sales -->
      <section v-if="m.sales.length" class="space-y-2" aria-labelledby="moves-sales">
        <div class="flex flex-wrap items-center justify-between gap-2">
          <h3 id="moves-sales" class="eyebrow">{{ t('Ventas de {year}', { year }) }}</h3>
          <UButton v-if="gainsItem" :label="state(gainsItem) === 'in' ? t('Sumado') : state(gainsItem) === 'changed' ? t('Actualizar cifra') : t('Sumar {amount}', { amount: signed(gainsItem.amount) })" :icon="state(gainsItem) === 'in' ? 'i-lucide-check' : 'i-lucide-plus'" :disabled="state(gainsItem) === 'in'" color="neutral" variant="outline" size="xs" @click="add(gainsItem)" />
        </div>
        <ul class="divide-y divide-default text-sm">
          <li v-for="s in m.sales" :key="s.id" class="flex items-start gap-3 py-2.5">
            <div class="min-w-0 flex-1 space-y-0.5">
              <p class="font-medium text-highlighted">
                {{ s.name }} <span class="font-normal text-muted">· {{ shortDate(s.date) }}</span>
                <UBadge v-if="s.estimated" :label="t('Cobrada en el banco')" color="neutral" variant="subtle" size="sm" class="ml-1" />
              </p>
              <p class="text-xs text-muted private">
                <template v-if="Number.isFinite(s.units)">{{ t('{units} acciones', { units: units(s.units) }) }} · </template>{{ t('vendidas por {proceeds}', { proceeds: eur(s.proceeds) }) }}<template v-if="Number.isFinite(s.cost)">, {{ t('costaron {cost}', { cost: eur(s.cost) }) }}</template>
              </p>
              <p v-if="s.from.length" class="text-xs text-muted private">{{ s.from.map(fromText).join(' · ') }}</p>
              <p v-if="s.deferred" class="text-xs text-warning">
                {{ t('Compraste más en los dos meses de antes o de después: {amount} de la pérdida se aplaza hasta que vendas esas (art. 33.5.f LIRPF).', { amount: eur(s.deferred) }) }}
              </p>
              <p v-for="w in s.warn" :key="w" class="text-xs text-warning">{{ t(WARN[w]) }}</p>
              <div v-if="s.ids" class="flex flex-wrap items-center gap-2 pt-1">
                <USelect :model-value="s.security" :items="choices" :placeholder="t('¿Qué acciones vendiste?')" :aria-label="t('Acciones vendidas')" size="xs" class="w-60" @update:model-value="v => linkSale(s, String(v))" />
                <UButton :to="`/movimiento/${s.id}`" :label="t('Ver movimiento')" color="neutral" variant="link" size="xs" class="px-0" />
                <UButton icon="i-lucide-x" :label="t('No cuenta')" color="neutral" variant="ghost" size="xs" @click="drop(s.ids)" />
              </div>
            </div>
            <span v-if="Number.isFinite(s.gain)" class="num font-medium" :class="s.gain >= 0 ? 'text-success' : 'text-error'">{{ signed(s.gain) }}</span>
          </li>
        </ul>
      </section>

      <!-- Dividends and interest -->
      <section v-if="incomeItem?.amount || abroadItem?.amount" class="space-y-2" aria-labelledby="moves-income">
        <h3 id="moves-income" class="eyebrow">{{ t('Dividendos e intereses') }}</h3>
        <ul class="divide-y divide-default text-sm">
          <li v-for="x in [incomeItem, abroadItem].filter(x => x && x.amount >= 0.01)" :key="x!.label" class="flex items-start gap-3 py-2">
            <div class="min-w-0 flex-1">
              <p class="font-medium">{{ x!.label }} <UBadge :label="t(RENTA_KINDS[x!.kind])" color="neutral" variant="subtle" size="sm" /></p>
              <p class="text-xs text-muted">{{ x!.note }}</p>
            </div>
            <span class="num">{{ eur(x!.amount) }}</span>
            <UButton :icon="state(x!) === 'in' ? 'i-lucide-check' : 'i-lucide-plus'" :label="state(x!) === 'in' ? t('Sumado') : state(x!) === 'changed' ? t('Actualizar cifra') : t('Sumar')" :disabled="state(x!) === 'in'" color="neutral" variant="outline" size="xs" @click="add(x!)" />
          </li>
        </ul>
        <UCollapsible>
          <UButton :label="t('Movimientos ({n})', { n: m.income.txns.length })" color="neutral" variant="link" size="xs" trailing-icon="i-lucide-chevron-down" class="px-0" />
          <template #content>
            <ul class="mt-1 text-xs">
              <li v-for="x in m.income.txns" :key="x.id">
                <NuxtLink :to="`/movimiento/${x.id}`" class="flex justify-between gap-3 rounded px-1 py-1 hover:bg-elevated/50">
                  <span class="truncate">{{ shortDate(x.date) }} · {{ x.payee }}</span><span class="num private">{{ eur(x.amount) }}</span>
                </NuxtLink>
              </li>
            </ul>
          </template>
        </UCollapsible>
      </section>

      <!-- What the AI found -->
      <section v-if="foundItems.length" class="space-y-2" aria-labelledby="moves-found">
        <h3 id="moves-found" class="eyebrow">{{ t('Encontrado por la IA en tus movimientos') }}</h3>
        <ul class="divide-y divide-default text-sm">
          <li v-for="f in foundItems" :key="f.ids[0]" class="py-2">
            <div class="flex items-start gap-3">
              <div class="min-w-0 flex-1">
                <p class="font-medium">{{ f.label }} <UBadge :label="t(RENTA_KINDS[f.kind])" color="neutral" variant="subtle" size="sm" /></p>
                <p v-if="f.note" class="text-xs text-muted private">{{ f.note }}</p>
              </div>
              <span class="num">{{ eur(f.amount) }}</span>
            </div>
            <div class="mt-1 flex flex-wrap items-center gap-2">
              <UButton :icon="state(f) === 'in' ? 'i-lucide-check' : 'i-lucide-plus'" :label="state(f) === 'in' ? t('Sumado') : state(f) === 'changed' ? t('Actualizar cifra') : t('Sumar')" :disabled="state(f) === 'in'" color="neutral" variant="outline" size="xs" @click="add(f)" />
              <UButton icon="i-lucide-x" :label="t('No cuenta')" color="neutral" variant="ghost" size="xs" @click="drop(f.ids)" />
              <UCollapsible>
                <UButton :label="t('Movimientos ({n})', { n: f.txns.length })" color="neutral" variant="link" size="xs" trailing-icon="i-lucide-chevron-down" class="px-0" />
                <template #content>
                  <ul class="mt-1 text-xs">
                    <li v-for="x in f.txns" :key="x.id">
                      <NuxtLink :to="`/movimiento/${x.id}`" class="flex justify-between gap-3 rounded px-1 py-1 hover:bg-elevated/50">
                        <span class="truncate">{{ shortDate(x.date) }} · {{ x.payee }}</span><span class="num private">{{ eur(x.amount) }}</span>
                      </NuxtLink>
                    </li>
                  </ul>
                </template>
              </UCollapsible>
            </div>
          </li>
        </ul>
      </section>

      <div v-if="pending.length > 1" class="flex justify-end">
        <UButton icon="i-lucide-plus" :label="t('Sumar todo a la estimación')" @click="add(...pending)" />
      </div>

      <!-- The payslips' shares -->
      <UCollapsible v-if="m.lots.length" class="border-t border-default pt-4">
        <UButton :label="t('Acciones de tus nóminas ({n} lotes)', { n: m.lots.length })" icon="i-lucide-chart-candlestick" color="neutral" variant="link" size="sm" trailing-icon="i-lucide-chevron-down" class="px-0" />
        <template #content>
          <div class="mt-2 space-y-3">
            <p class="text-xs text-muted">
              {{ t('Lo que compraste (ESPP) o recibiste (RSU) con tus nóminas. Cuestan lo que pagaste más lo que la nómina ya tributó como retribución en especie, así ese descuento no tributa dos veces al vender. Vincula cada lote a las acciones de tu cuenta de inversión: una compra suya de esas fechas es el mismo lote.') }}
            </p>
            <div class="flex flex-wrap items-center gap-2">
              <USelect v-model="allLinked" :items="lotChoices" :placeholder="t('Vincular todos a…')" :aria-label="t('Vincular todos los lotes')" size="xs" class="w-64" />
              <UButton :label="t('Aplicar')" color="neutral" variant="outline" size="xs" :disabled="!allLinked" @click="linkAll(allLinked!)" />
            </div>
            <ul class="divide-y divide-default text-sm">
              <li v-for="l in m.lots" :key="l.key" class="flex flex-wrap items-start gap-x-3 gap-y-1 py-2">
                <div class="min-w-0 flex-1">
                  <p class="font-medium">
                    <UBadge :label="l.kind.toUpperCase()" color="neutral" variant="subtle" size="sm" /> {{ lotWhen(l) }}
                  </p>
                  <p class="text-xs text-muted private">
                    <template v-if="l.paid">{{ t('Pagaste {paid}', { paid: eur(l.paid) }) }} · </template>{{ l.inKind ? t('tributó en especie {amount}', { amount: eur(l.inKind) }) : t('sin especie en la nómina') }} · {{ t('coste {cost}', { cost: eur(l.cost) }) }}<template v-if="Number.isFinite(l.units)"> · {{ t('{units} acciones', { units: units(l.units) }) }}</template>
                  </p>
                  <p v-if="l.buy" class="text-xs text-muted">{{ t('Es la compra de tu cuenta de inversión de esas fechas.') }}</p>
                  <p v-else-if="!l.security" class="text-xs text-warning">{{ t('Elige qué acciones son, o pon el ticker de tu empresa en Resumen › Tus acciones.') }}</p>
                  <p v-else-if="!Number.isFinite(l.units)" class="text-xs text-warning">{{ t('No hay cotización de ese mes: no cuenta en las ventas.') }}</p>
                </div>
                <USelect :model-value="l.linked ? l.security : AUTO" :items="lotChoices" :aria-label="t('Acciones de este lote')" size="xs" class="w-56" @update:model-value="v => linkLot(l.key, String(v))" />
              </li>
            </ul>
          </div>
        </template>
      </UCollapsible>
    </div>
  </UCard>
</template>
