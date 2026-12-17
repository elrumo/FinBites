<script setup lang="ts">
import { fmtMoney, fromMinor, shownName, type Txn, type TxnEdit } from '../../shared/utils/money'
import type { PayeeHistory } from '../../shared/utils/analysis'

// Everything with one payee (a shop, a company, a person): what went to them and came from them, month by month (and
// week by week when they're frequent), how often and what comes next, and their movements from every account, to
// select and change at once (TxnBulkBar: `changed`). On a movement's page (`current`: that one, `limit` rows and a
// link to the payee's page) and on the payee's own page (comercio/[key].vue).
const props = defineProps<{ payee: PayeeHistory, txns: Txn[], current?: string, limit?: number }>()
const emit = defineEmits<{ changed: [ids: string[], edit: TxnEdit] }>()
const { t, shortMonth, shortDate } = useI18n()
const { byId } = useAccounts()
const cats = useCategories()

const p = computed(() => props.payee)
const money = (minor: number) => fmtMoney(minor, p.value.currency)
// Chart values in the payee's currency, whole units.
const whole = (v: number) => v.toLocaleString('es-ES', { style: 'currency', currency: p.value.currency, maximumFractionDigits: 0 })
const day = (d: string) => shortDate(`${d}T12:00:00`)
const out = computed(() => p.value.dir === 'out')

const EVERY = { week: t('Semanal'), month: t('Mensual'), quarter: t('Trimestral'), year: t('Anual') }
const rhythm = computed(() => p.value.every ? EVERY[p.value.every] : undefined)

// Month by month (up to three years), or week by week (the last 26) when they're frequent.
const by = ref<'month' | 'week'>('month')
const BY = [{ label: t('Meses'), value: 'month' }, { label: t('Semanas'), value: 'week' }]
const rows = computed(() => by.value === 'week' && p.value.weeks
  ? p.value.weeks.map(w => ({ x: `${Number(w.week.slice(8, 10))} ${shortMonth(Number(w.week.slice(5, 7)))}`, out: fromMinor(w.out, p.value.currency), in: fromMinor(w.in, p.value.currency) }))
  : p.value.months.map(m => ({ x: `${shortMonth(Number(m.month.slice(5, 7)))} ${m.month.slice(2, 4)}`, out: fromMinor(m.out, p.value.currency), in: fromMinor(m.in, p.value.currency) })))
const series = computed(() => [
  ...(p.value.out ? [{ key: 'out' as const, label: t('Pagado'), color: 'var(--chart-2)' }] : []),
  ...(p.value.in ? [{ key: 'in' as const, label: t('Recibido'), color: 'var(--chart-1)' }] : [])
])

const list = computed(() => props.limit ? props.txns.slice(0, props.limit) : props.txns)
const accountName = (id: string) => byId.value.get(id) ? shownName(byId.value.get(id)!) : ''

// Selected ones by id, so a selection outlives the page reading them again.
const selected = ref(new Set<string>())
const chosen = computed(() => list.value.filter(x => selected.value.has(x.id)))
const toggle = (id: string) => { const s = new Set(selected.value); if (!s.delete(id)) s.add(id); selected.value = s }
const everyOne = computed(() => list.value.length > 0 && chosen.value.length === list.value.length)
const toggleAll = () => { selected.value = everyOne.value ? new Set() : new Set(list.value.map(x => x.id)) }
</script>

<template>
  <div class="space-y-5">
    <dl class="grid grid-cols-2 gap-2 text-sm" :class="p.out && p.in ? 'sm:grid-cols-4' : 'sm:grid-cols-3'">
      <div v-if="p.out" class="rounded-lg bg-elevated/60 px-3 py-2.5">
        <dt class="text-xs text-muted">
          {{ t('Pagado') }}
        </dt>
        <dd class="num mt-0.5 font-medium text-highlighted">
          {{ money(p.out) }}
        </dd>
      </div>
      <div v-if="p.in" class="rounded-lg bg-elevated/60 px-3 py-2.5">
        <dt class="text-xs text-muted">
          {{ t('Recibido') }}
        </dt>
        <dd class="num mt-0.5 font-medium text-success">
          {{ money(p.in) }}
        </dd>
      </div>
      <div class="rounded-lg bg-elevated/60 px-3 py-2.5">
        <dt class="text-xs text-muted">
          {{ out ? t('Media por pago') : t('Media por cobro') }}
        </dt>
        <dd class="num mt-0.5 font-medium text-highlighted">
          {{ money(p.average) }}
        </dd>
      </div>
      <div class="rounded-lg bg-elevated/60 px-3 py-2.5">
        <dt class="text-xs text-muted">
          {{ t('Este año') }}
        </dt>
        <dd class="num mt-0.5 font-medium text-highlighted">
          {{ money(p.thisYear) }}
        </dd>
      </div>
    </dl>
    <p class="-mt-2 text-xs text-muted">
      {{ t('{n} movimientos', { n: p.count }) }} · {{ p.first === p.last ? day(p.first) : t('del {first} al {last}', { first: day(p.first), last: day(p.last) }) }}
    </p>

    <div class="flex items-start gap-3 rounded-xl bg-elevated/50 px-4 py-3 text-sm">
      <UIcon :name="p.next ? 'i-lucide-calendar-clock' : 'i-lucide-repeat'" class="mt-0.5 size-4 shrink-0 text-muted" aria-hidden="true" />
      <div class="min-w-0">
        <p class="font-medium text-highlighted">
          {{ rhythm || t('Sin un ritmo fijo') }}
        </p>
        <p v-if="p.next" class="private text-muted">
          {{ out ? t('Próximo cargo: {amount} hacia el {date}', { amount: money(p.next.amount), date: day(p.next.date) }) : t('Próximo cobro: {amount} hacia el {date}', { amount: money(p.next.amount), date: day(p.next.date) }) }}<template v-if="p.yearly">
            · {{ t('{amount} al año', { amount: money(p.yearly) }) }}
          </template>
        </p>
        <p v-else-if="rhythm && !p.active" class="text-muted">
          {{ t('Ya no parece activo: el último fue el {date}.', { date: day(p.last) }) }}
        </p>
      </div>
    </div>

    <div>
      <div class="flex flex-wrap items-center justify-between gap-2">
        <h3 class="eyebrow">
          {{ by === 'week' ? t('Semana a semana') : t('Mes a mes') }}
        </h3>
        <UTabs v-if="p.weeks" v-model="by" :items="BY" :content="false" size="xs" :aria-label="t('Periodo')" />
      </div>
      <UChart :key="by" type="bar" :data="rows" index="x" :categories="series" :legend="series.length > 1" :format="whole" :height="200" :aria-label="`${p.payee}: ${by === 'week' ? t('Semana a semana') : t('Mes a mes')}`" class="mt-2" />
    </div>

    <div>
      <div class="mb-1 flex items-center gap-2">
        <UCheckbox :model-value="everyOne ? true : chosen.length ? 'indeterminate' : false" :aria-label="t('Seleccionar todos')" @update:model-value="toggleAll" />
        <h3 class="eyebrow">
          {{ t('Movimientos') }}
        </h3>
      </div>
      <TxnBulkBar :txns="chosen" class="mb-2" @changed="(ids, e) => emit('changed', ids, e)" @clear="selected = new Set()" />
      <ul class="divide-y divide-default">
        <li v-for="m in list" :key="m.id" class="flex items-center gap-2">
          <UCheckbox :model-value="selected.has(m.id)" :aria-label="t('Seleccionar {name}', { name: m.description })" @update:model-value="toggle(m.id)" />
          <NuxtLink
            :to="`/movimiento/${m.id}`"
            :aria-current="m.id === current ? 'page' : undefined"
            class="pressable -me-2 flex min-w-0 flex-1 items-center gap-3 rounded-lg px-2 py-2.5 text-sm hover:bg-elevated/50"
            :class="{ 'bg-elevated/60': m.id === current }"
          >
            <span class="w-24 shrink-0 whitespace-nowrap text-muted">{{ day(m.bookingDate) }}</span>
            <span class="min-w-0 flex-1">
              <span class="block truncate text-toned">{{ m.description }}</span>
              <span class="block truncate text-xs text-muted">{{ accountName(m.account) }} · {{ cats.line(m) }}</span>
            </span>
            <span class="num shrink-0 font-medium" :class="m.amount > 0 ? 'text-success' : 'text-highlighted'">{{ fmtMoney(m.amount, m.currency, true) }}</span>
          </NuxtLink>
        </li>
      </ul>
      <p v-if="!limit && p.count > txns.length" class="mt-2 text-xs text-muted">
        {{ t('Los {n} más recientes.', { n: txns.length }) }}
      </p>
    </div>
  </div>
</template>
