<script setup lang="ts">
import { shownName } from '../../shared/utils/money'

// A card's statement stored the wrong way round, purchases as money in (a file imported before card files were read
// right; api/imports/backwards finds them): one notice per import, to turn it all round at once (transactions/flip).
// Then the page reads everything again, and the card's payment pairs with the bank's charge for it.
type Backwards = { importId: string, account: string, ids: string[], from: string, to: string }
const { t, shortMonth } = useI18n()
const toast = useToast()
const { byId } = useAccounts()
const { data } = useFetch<Backwards[]>('/api/imports/backwards', { default: () => [], server: false, lazy: true })
const busy = ref('')
const day = (d: string) => `${Number(d.slice(8))} ${shortMonth(Number(d.slice(5, 7)))} ${d.slice(0, 4)}`
const name = (b: Backwards) => byId.value.get(b.account) ? shownName(byId.value.get(b.account)!) : ''

async function turn(b: Backwards) {
  busy.value = b.importId
  try {
    for (let i = 0; i < b.ids.length; i += 500) await $fetch('/api/transactions/flip', { method: 'POST', body: { ids: b.ids.slice(i, i + 500) } })
    toast.add({ title: t('{n} movimientos con el signo cambiado', { n: b.ids.length }), color: 'success', icon: 'i-lucide-check' })
    await refreshNuxtData()
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    busy.value = ''
  }
}
</script>

<template>
  <UAlert
    v-for="b in data"
    :key="b.importId"
    color="warning"
    variant="subtle"
    icon="i-lucide-arrow-up-down"
    class="shrink-0"
    :title="t('{n} movimientos de {account} tienen el signo al revés', { n: b.ids.length, account: name(b) })"
    :description="t('Los del {from} al {to} se importaron con las compras como entradas. Al darles la vuelta cuentan como gastos, y el pago de la tarjeta deja de contar dos veces.', { from: day(b.from), to: day(b.to) })"
    :actions="[{ label: t('Darles la vuelta'), color: 'warning', loading: busy === b.importId, onClick: () => turn(b) }]"
  />
</template>
