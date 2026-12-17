<script setup lang="ts">
import type { DropdownMenuItem } from '@nuxt/ui'
import { useIntervalFn } from '@vueuse/core'
import { ACCOUNT_TYPES, accountInEuros, balancesOf, fmtMoney, nextCharge, shownName, type Account, type AccountType } from '../../shared/utils/money'
import type { Connection } from '~/composables/useAccounts'

const { t, lang, shortMonth, shortDate } = useI18n()
useHead({ title: `${t('Cuentas')} · FinBites` })
const { data, accounts, refresh } = useAccounts()
const toast = useToast()

const editing = ref<Account | undefined>()
const formOpen = ref(false)
const importOpen = ref(false)
const importInto = ref<string | undefined>()
const showArchived = ref(false)

const ORDER: AccountType[] = ['checking', 'savings', 'wallet', 'cash', 'brokerage', 'card', 'loan']
const groups = computed(() => ORDER.map(type => ({
  type, ...ACCOUNT_TYPES[type],
  list: accounts.value.filter(a => a.type === type && (showArchived.value || !a.archived))
})).filter(g => g.list.length))
const archived = computed(() => accounts.value.filter(a => a.archived).length)

const nw = computed(() => data.value.netWorth)
/**
 * An account's balance as shown: its own currency, with "≈ euros" at today's rate under one in another currency; a
 * multi-currency one (PayPal) shows "≈ euros" for all of it, and each currency's balance under its name (`each`).
 */
function shownBalance(a: Account) {
  const list = balancesOf(a)
  const { eur, missing } = accountInEuros(a, data.value.rates)
  const each = list.map(b => fmtMoney(b.amount, b.currency)).join(' · ')
  if (!list.length) return { main: '—', negative: false }
  if (list.length === 1 && list[0]!.currency === 'EUR') return { main: each, negative: eur < 0 }
  const about = missing.length < list.length ? `≈ ${fmtMoney(eur)}` : undefined
  return list.length === 1
    ? { main: each, sub: about, negative: eur < 0 }
    : { main: about || '—', each, negative: eur < 0 }
}

// Each card's next charge (money.ts nextCharge): on the card, and on the account it'll come out of.
const charges = computed(() => {
  const today = new Date().toLocaleDateString('sv-SE')
  return accounts.value.flatMap((a) => {
    const c = nextCharge(a, today)
    return c ? [{ card: a, ...c }] : []
  })
})
const chargeOf = (a: Account) => charges.value.find(c => c.card.id === a.id)
const chargesFrom = (a: Account) => charges.value.filter(c => c.from === a.id)
const nameOf = (id: string) => {
  const a = accounts.value.find(x => x.id === id)
  return a ? shownName(a) : t('otra cuenta')
}
// "16 dic", with the app's own month names.
const dayMonth = (d: string) => {
  const date = new Date(`${d}T12:00:00`)
  const m = shortMonth(date.getMonth() + 1)
  return `${date.getDate()} ${lang.value === 'en' ? m : m.toLowerCase()}`
}

function add() { editing.value = undefined; formOpen.value = true }
const addItems = computed<DropdownMenuItem[]>(() => [
  ...(data.value.banking ? [{ label: t('Conectar banco'), icon: 'i-lucide-landmark', onSelect: () => { connectOpen.value = true } }] : []),
  { label: t('Importar extracto'), icon: 'i-lucide-file-down', onSelect: () => importTo() },
  { label: t('Añadir cuenta'), icon: 'i-lucide-plus', onSelect: add }
])
function edit(a: Account) { editing.value = a; formOpen.value = true }
function importTo(id?: string) { importInto.value = id; importOpen.value = true }

// --- Banks ---
const connectOpen = ref(false)
const connections = computed(() => data.value.connections)
const route = useRoute()
// Back from the bank: say how it went, then keep the URL clean.
onMounted(() => {
  const { bank, why } = route.query
  if (bank === 'connected') toast.add({ title: t('Banco conectado'), description: t('Leyendo saldos y movimientos…'), color: 'success', icon: 'i-lucide-check' })
  if (bank === 'error') toast.add({ title: t('No se pudo conectar el banco'), description: serverText(String(why || ''), t), color: 'error', icon: 'i-lucide-circle-alert' })
  if (bank) navigateTo({ query: {} }, { replace: true })
})
// A connection's first read runs on the server after the bank sends you back: look again until it's done.
let polls = 0
const reading = computed(() => connections.value.some(c => c.status === 'active' && !c.lastSyncAt))
useIntervalFn(() => { if (reading.value && polls++ < 30) refresh() }, 4000)

const DAY = 86_400_000
const daysLeft = (c: Connection) => c.validUntil ? Math.floor((Date.parse(c.validUntil) - Date.now()) / DAY) : Infinity
const health = (c: Connection) =>
  c.status === 'expired' ? { color: 'error' as const, label: t('Permiso caducado') }
    : c.status === 'error' ? { color: 'warning' as const, label: t('Error al leer') }
      : !c.lastSyncAt ? { color: 'info' as const, label: t('Leyendo…') }
        : daysLeft(c) <= 7 ? { color: 'warning' as const, label: t('Caduca en {n} d', { n: Math.max(daysLeft(c), 0) }) }
          : { color: 'success' as const, label: t('Al día') }
const lastRead = (iso?: string) => {
  if (!iso) return t('Leído nunca')
  const min = Math.round((Date.now() - Date.parse(iso)) / 60_000)
  return min < 1 ? t('Leído ahora') : min < 60 ? t('Leído hace {n} min', { n: min }) : min < 1440 ? t('Leído hace {n} h', { n: Math.round(min / 60) }) : t('Leído el {date}', { date: shortDate(iso) })
}

const busy = ref('')
async function bankAction(c: Connection, what: 'refresh' | 'reauth') {
  busy.value = c.id
  try {
    if (what === 'reauth' && c.provider === 'traderepublic') {
      await navigateTo('/inversiones?login=traderepublic') // its login is a phone, a PIN and TR's app: Inversiones has it
      return
    }
    if (what === 'reauth') {
      window.location.href = (await $fetch<{ url: string }>(`/api/banking/connections/${c.id}/reauth`, { method: 'POST' })).url
      return
    }
    const run = await $fetch<{ ok: boolean, inserted: number, error?: string }>(`/api/banking/connections/${c.id}/refresh`, { method: 'POST' })
    await refresh()
    toast.add(run.ok
      ? { title: run.inserted ? t('{n} movimientos nuevos', { n: run.inserted }) : t('Al día'), color: 'success', icon: 'i-lucide-check' }
      : { title: t('No se pudo leer todo'), description: run.error, color: 'warning', icon: 'i-lucide-triangle-alert' })
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  }
  busy.value = ''
}
const disconnecting = ref<Connection | null>(null)
const keepData = ref(true)
async function disconnect() {
  const c = disconnecting.value!
  busy.value = c.id
  try {
    const { revoked } = await $fetch<{ revoked: boolean }>(`/api/banking/connections/${c.id}`, { method: 'DELETE', query: keepData.value ? { keep: 1 } : {} })
    disconnecting.value = null
    await refresh()
    toast.add(revoked
      ? { title: t('{name} desconectado', { name: c.institution.name }), color: 'success', icon: 'i-lucide-check' }
      : { title: t('{name} desconectado aquí', { name: c.institution.name }), description: t('El banco no confirmó que retirara el permiso: puedes retirarlo también desde su app.'), color: 'warning', icon: 'i-lucide-triangle-alert' })
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  }
  busy.value = ''
}
const bankMenu = (c: Connection): DropdownMenuItem[][] => [
  [
    { label: t('Actualizar ahora'), icon: 'i-lucide-refresh-cw', disabled: c.status === 'expired', onSelect: () => bankAction(c, 'refresh') },
    { label: t('Renovar permiso'), icon: 'i-lucide-key-round', onSelect: () => bankAction(c, 'reauth') }
  ],
  [{ label: t('Desconectar'), icon: 'i-lucide-unplug', color: 'error' as const, onSelect: () => { keepData.value = true; disconnecting.value = c } }]
]

async function change(a: Account, patch: Partial<Account>, done: string) {
  try {
    await $fetch(`/api/accounts/${a.id}`, { method: 'PUT', body: patch })
    await refresh()
    toast.add({ title: done, color: 'success', icon: 'i-lucide-check' })
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  }
}
const confirming = ref<Account | null>(null)
async function remove() {
  const a = confirming.value!
  try {
    await $fetch(`/api/accounts/${a.id}`, { method: 'DELETE' })
    confirming.value = null
    await refresh()
    toast.add({ title: t('{name} eliminada', { name: shownName(a) }), color: 'success', icon: 'i-lucide-check' })
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  }
}

const menu = (a: Account): DropdownMenuItem[][] => [
  [
    { label: t('Ver movimientos'), icon: 'i-lucide-arrow-left-right', to: `/movimientos?account=${a.id}` },
    { label: t('Importar extracto'), icon: 'i-lucide-file-down', onSelect: () => importTo(a.id) },
    { label: t('Editar'), icon: 'i-lucide-pencil', onSelect: () => edit(a) }
  ],
  [
    a.inNetWorth
      ? { label: t('No contar en el patrimonio'), icon: 'i-lucide-circle-minus', onSelect: () => change(a, { inNetWorth: false }, t('Ya no cuenta en el patrimonio')) }
      : { label: t('Contar en el patrimonio'), icon: 'i-lucide-circle-plus', onSelect: () => change(a, { inNetWorth: true }, t('Cuenta en el patrimonio')) },
    a.hidden
      ? { label: t('Mostrar en movimientos'), icon: 'i-lucide-eye', onSelect: () => change(a, { hidden: false }, t('Sus movimientos se ven')) }
      : { label: t('Ocultar en movimientos'), icon: 'i-lucide-eye-off', onSelect: () => change(a, { hidden: true }, t('Sus movimientos se ocultan')) },
    a.archived
      ? { label: t('Desarchivar'), icon: 'i-lucide-archive-restore', onSelect: () => change(a, { archived: false }, t('Desarchivada')) }
      : { label: t('Archivar'), icon: 'i-lucide-archive', onSelect: () => change(a, { archived: true }, t('Archivada: se guarda, pero no cuenta')) }
  ],
  ...(a.connection ? [] : [[{ label: t('Eliminar'), icon: 'i-lucide-trash-2', color: 'error' as const, onSelect: () => { confirming.value = a } }]])
]
</script>

<template>
  <UDashboardPanel id="accounts">
    <template #header>
      <AppNavbar :title="t('Cuentas')" :description="t('Tus bancos, tarjetas, efectivo e inversiones, y lo que suman.')" :years="false">
        <div class="flex gap-2 max-lg:hidden">
          <UButton v-if="accounts.length" icon="i-lucide-file-down" :label="t('Importar extracto')" color="neutral" variant="ghost" @click="importTo()" />
          <UButton v-if="data.banking && accounts.length" icon="i-lucide-landmark" :label="t('Conectar banco')" color="neutral" variant="outline" @click="connectOpen = true" />
          <UButton icon="i-lucide-plus" :label="t('Añadir cuenta')" @click="add" />
        </div>
        <!-- Phones: the bar already has the upload "+", so the three ways in share one menu. -->
        <UDropdownMenu :items="addItems" :content="{ align: 'end' }" class="lg:hidden">
          <UButton icon="i-lucide-wallet" color="neutral" variant="outline" class="hit lg:hidden" :aria-label="t('Añadir o conectar cuentas')" />
        </UDropdownMenu>
      </AppNavbar>
    </template>

    <template #body>
      <!-- First visit: what this page is for, and the two ways in. -->
      <div v-if="!accounts.length" class="surface mx-auto mt-6 max-w-xl space-y-4 p-6 text-center sm:p-8">
        <span class="mx-auto grid size-12 place-items-center rounded-2xl bg-primary/10 text-primary">
          <UIcon name="i-lucide-wallet" class="size-6" />
        </span>
        <div class="space-y-1.5">
          <h2 class="display text-xl text-highlighted">
            {{ t('Todo tu dinero, en un sitio') }}
          </h2>
          <p class="text-sm text-muted">
            {{ data.banking ? t('Conecta tus bancos (solo lectura), importa extractos (CSV o Norma 43) o añade cuentas a mano para ver en qué se va el dinero.') : t('Añade tus cuentas, tarjetas y efectivo, e importa los extractos de tu banco (CSV o Norma 43) para ver en qué se va el dinero.') }}
          </p>
        </div>
        <div class="flex flex-wrap justify-center gap-2">
          <UButton v-if="data.banking" icon="i-lucide-landmark" :label="t('Conectar un banco')" @click="connectOpen = true" />
          <UButton icon="i-lucide-file-down" :label="t('Importar un extracto')" :color="data.banking ? 'neutral' : 'primary'" :variant="data.banking ? 'outline' : 'solid'" @click="importTo()" />
          <UButton icon="i-lucide-plus" :label="t('Añadir una cuenta')" color="neutral" variant="outline" @click="add" />
        </div>
      </div>

      <template v-else>
        <dl class="grid shrink-0 grid-cols-3 gap-2 sm:gap-3">
          <div class="surface rise px-4 py-3 sm:px-5 sm:py-4" style="view-transition-name: card-networth; view-transition-class: card">
            <dt class="text-xs text-muted sm:text-sm">
              {{ t('Patrimonio') }}
            </dt>
            <dd class="num display mt-0.5 text-lg text-highlighted sm:text-2xl">
              {{ fmtMoney(nw.total) }}
            </dd>
          </div>
          <div class="surface rise px-4 py-3 sm:px-5 sm:py-4" style="--i: 1">
            <dt class="text-xs text-muted sm:text-sm">
              {{ t('Tienes') }}
            </dt>
            <dd class="num display mt-0.5 text-lg text-success sm:text-2xl">
              {{ fmtMoney(nw.assets) }}
            </dd>
          </div>
          <div class="surface rise px-4 py-3 sm:px-5 sm:py-4" style="--i: 2">
            <dt class="text-xs text-muted sm:text-sm">
              {{ t('Debes') }}
            </dt>
            <dd class="num display mt-0.5 text-lg sm:text-2xl" :class="nw.debts ? 'text-error' : 'text-highlighted'">
              {{ fmtMoney(nw.debts) }}
            </dd>
          </div>
        </dl>
        <UAlert
          v-if="nw.missing.length"
          color="warning"
          variant="subtle"
          icon="i-lucide-triangle-alert"
          :title="t('Sin cambio a euros para {list}', { list: nw.missing.join(', ') })"
          :description="t('Esas cuentas no suman en el patrimonio hasta que haya cambio.')"
          class="shrink-0"
        />

        <section v-if="connections.length" class="shrink-0 space-y-2">
          <h2 class="eyebrow px-1">
            {{ t('Bancos conectados') }}
          </h2>
          <ul class="surface divide-y divide-default overflow-hidden">
            <li v-for="c in connections" :key="c.id" class="flex items-center gap-3 py-3 ps-4 pe-2">
              <img v-if="c.institution.logo" :src="c.institution.logo" alt="" class="size-10 shrink-0 rounded-xl bg-white object-contain p-1 ring ring-default">
              <span v-else class="grid size-10 shrink-0 place-items-center rounded-xl bg-elevated text-toned"><UIcon name="i-lucide-landmark" class="size-5" /></span>
              <span class="min-w-0 flex-1">
                <span class="flex items-center gap-2 font-medium text-highlighted">
                  <span class="truncate">{{ c.institution.name }}</span>
                  <UBadge :label="health(c).label" :color="health(c).color" variant="subtle" size="sm" />
                </span>
                <span class="block truncate text-xs text-muted" :title="c.lastError">
                  {{ lastRead(c.lastSyncAt) }}<template v-if="c.status !== 'active' && c.lastError"> · {{ c.lastError }}</template>
                </span>
              </span>
              <UButton v-if="c.status === 'expired' || daysLeft(c) <= 7" :label="t('Renovar')" size="sm" :loading="busy === c.id" @click="bankAction(c, 'reauth')" />
              <UDropdownMenu :items="bankMenu(c)" :content="{ align: 'end' }">
                <UButton :icon="busy === c.id ? 'i-lucide-loader-circle' : 'i-lucide-ellipsis'" color="neutral" variant="ghost" class="hit" :ui="{ leadingIcon: busy === c.id ? 'animate-spin' : '' }" :aria-label="t('Opciones de {name}', { name: c.institution.name })" />
              </UDropdownMenu>
            </li>
          </ul>
        </section>

        <section v-for="g in groups" :key="g.type" class="shrink-0 space-y-2">
          <h2 class="eyebrow px-1">
            {{ t(g.label) }}
          </h2>
          <ul class="surface divide-y divide-default overflow-hidden">
            <li v-for="a in g.list" :key="a.id" class="flex items-center gap-1 pe-2" :class="{ 'opacity-60': a.archived }">
              <NuxtLink :to="`/movimientos?account=${a.id}`" class="pressable flex min-w-0 flex-1 items-center gap-3 px-4 py-3 active:bg-elevated/60">
                <img v-if="a.institution?.logo" :src="a.institution.logo" alt="" class="size-10 shrink-0 rounded-xl bg-white object-contain p-1 ring ring-default">
                <span v-else class="grid size-10 shrink-0 place-items-center rounded-xl bg-elevated text-toned">
                  <UIcon :name="ACCOUNT_TYPES[a.type].icon" class="size-5" />
                </span>
                <span class="min-w-0 flex-1">
                  <span class="flex items-center gap-1.5 font-medium text-highlighted">
                    <span class="truncate">{{ shownName(a) }}</span>
                    <span v-if="a.mask" class="num shrink-0 text-xs font-normal text-muted">·{{ a.mask }}</span>
                    <UIcon v-if="!a.inNetWorth" name="i-lucide-circle-minus" class="size-3.5 shrink-0 text-dimmed" :aria-label="t('No cuenta en el patrimonio')" />
                    <UIcon v-if="a.hidden" name="i-lucide-eye-off" class="size-3.5 shrink-0 text-dimmed" :aria-label="t('Oculta en movimientos')" />
                  </span>
                  <span class="block truncate text-xs text-muted">
                    {{ a.institution?.name || (a.provider === 'manual' ? t('Manual') : a.provider) }}
                    <template v-if="a.balanceAt"> · {{ t('saldo a {date}', { date: shortDate(a.balanceAt) }) }}</template>
                    <template v-if="a.archived"> · {{ t('archivada') }}</template>
                  </span>
                  <span v-if="shownBalance(a).each" class="num block text-xs text-muted">{{ shownBalance(a).each }}</span>
                  <span v-if="chargeOf(a)" class="block truncate text-xs text-muted">
                    <I18nText k="Próximo cargo ≈ {amount} hacia el {date} en {account}">
                      <template #amount><span class="num">{{ fmtMoney(chargeOf(a)!.amount, chargeOf(a)!.currency) }}</span></template>
                      <template #date>{{ dayMonth(chargeOf(a)!.date) }}</template>
                      <template #account>{{ nameOf(chargeOf(a)!.from) }}</template>
                    </I18nText>
                  </span>
                  <span v-for="c in chargesFrom(a)" :key="c.card.id" class="block truncate text-xs text-muted">
                    <I18nText k="Cargo previsto de {card} ≈ {amount} hacia el {date}">
                      <template #card>{{ shownName(c.card) }}</template>
                      <template #amount><span class="num">{{ fmtMoney(-c.amount, c.currency) }}</span></template>
                      <template #date>{{ dayMonth(c.date) }}</template>
                    </I18nText>
                  </span>
                </span>
                <span class="num shrink-0 text-right font-semibold" :class="shownBalance(a).negative ? 'text-error' : 'text-highlighted'">
                  {{ shownBalance(a).main }}
                  <span v-if="shownBalance(a).sub" class="block text-xs font-normal text-muted">{{ shownBalance(a).sub }}</span>
                </span>
              </NuxtLink>
              <UDropdownMenu :items="menu(a)" :content="{ align: 'end' }">
                <UButton icon="i-lucide-ellipsis" color="neutral" variant="ghost" class="hit" :aria-label="t('Opciones de {name}', { name: shownName(a) })" />
              </UDropdownMenu>
            </li>
          </ul>
        </section>
        <UButton v-if="archived" :label="showArchived ? t('Ocultar archivadas') : t('Ver archivadas ({n})', { n: archived })" color="neutral" variant="link" class="self-start" @click="showArchived = !showArchived" />
      </template>

      <BankConnect v-if="data.banking" v-model:open="connectOpen" />
      <AppSheet :open="!!disconnecting" :title="t('¿Desconectar {name}?', { name: disconnecting?.institution.name || '' })" :description="t('Retiramos el permiso en el banco y dejamos de leer sus cuentas.')" @update:open="v => { if (!v) disconnecting = null }">
        <template #body>
          <URadioGroup
            v-model="keepData"
            :items="[
              { value: true, label: t('Guardar sus cuentas y movimientos'), description: t('Quedan como cuentas manuales. Si lo vuelves a conectar, se enlazan de nuevo.') },
              { value: false, label: t('Borrar sus cuentas y movimientos'), description: t('No se puede deshacer.') }
            ]"
          />
        </template>
        <template #footer>
          <UButton :label="t('Cancelar')" color="neutral" variant="ghost" @click="disconnecting = null" />
          <UButton :label="t('Desconectar')" :color="keepData ? 'primary' : 'error'" icon="i-lucide-unplug" :loading="!!disconnecting && busy === disconnecting.id" @click="disconnect" />
        </template>
      </AppSheet>
      <AccountForm v-model:open="formOpen" :account="editing" @saved="refresh()" />
      <StatementImport v-model:open="importOpen" :accounts="accounts" :account="importInto" @done="refresh()" />
      <AppSheet :open="!!confirming" :title="t('¿Eliminar {name}?', { name: confirming ? shownName(confirming) : '' })" :description="t('Se borran la cuenta, sus movimientos y su historial de saldos. No se puede deshacer.')" @update:open="v => { if (!v) confirming = null }">
        <template #footer>
          <UButton :label="t('Cancelar')" color="neutral" variant="ghost" @click="confirming = null" />
          <UButton :label="t('Eliminar')" color="error" icon="i-lucide-trash-2" @click="remove" />
        </template>
      </AppSheet>
    </template>
  </UDashboardPanel>
</template>
