<script setup lang="ts">
// Cuentas › Conectar banco: a country, then its banks (from Enable Banking), then the bank's own login. FinBites
// only reads: balances and movements, never payments.
const open = defineModel<boolean>('open', { default: false })
const toast = useToast()
const { t } = useI18n()

const COUNTRIES = { ES: 'España', PT: 'Portugal', FR: 'Francia', DE: 'Alemania', IT: 'Italia', NL: 'Países Bajos', BE: 'Bélgica', IE: 'Irlanda', AT: 'Austria', LU: 'Luxemburgo', FI: 'Finlandia', SE: 'Suecia', DK: 'Dinamarca', NO: 'Noruega', PL: 'Polonia', LT: 'Lituania', LV: 'Letonia', EE: 'Estonia' }
const countries = Object.entries(COUNTRIES).map(([value, label]) => ({ value, label: t(label) }))
const country = ref('ES')
const q = ref('')
type Bank = { name: string, country: string, logo?: string, beta: boolean }
const { data: banks, status, error, execute } = useFetch<Bank[]>('/api/banking/institutions', { query: { country }, immediate: false, server: false, default: () => [] })
watch(open, (o) => { if (o && status.value === 'idle') execute() }, { immediate: true })
const shown = computed(() => {
  const s = q.value.trim().toLowerCase()
  return s ? banks.value.filter(b => b.name.toLowerCase().includes(s)) : banks.value
})

const going = ref('')
async function go(b: Bank) {
  going.value = b.name
  try {
    const { url } = await $fetch<{ url: string }>('/api/banking/connect', { method: 'POST', body: { name: b.name, country: b.country } })
    window.location.href = url
  } catch (e) {
    going.value = ''
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  }
}
</script>

<template>
  <AppSheet v-model:open="open" :title="t('Conectar banco')" :description="t('Entrarás en la web de tu banco para dar permiso. Solo lectura: saldos y movimientos, nunca pagos. Puedes quitarlo cuando quieras.')">
    <template #body>
      <div class="space-y-3">
        <div class="flex gap-2">
          <USelect v-model="country" :items="countries" class="w-40" :aria-label="t('País')" />
          <UInput v-model="q" icon="i-lucide-search" :placeholder="t('Buscar banco')" class="flex-1" autofocus />
        </div>
        <UAlert v-if="error" color="error" variant="subtle" icon="i-lucide-circle-alert" :title="errorText(error, t('No se pudo cargar la lista de bancos'))" />
        <ul class="max-h-[50dvh] divide-y divide-default overflow-y-auto rounded-xl ring ring-default">
          <li v-if="status === 'pending'" class="p-4 text-center text-sm text-muted">
            {{ t('Cargando bancos…') }}
          </li>
          <li v-else-if="!shown.length" class="p-4 text-center text-sm text-muted">
            {{ t('No hay bancos con ese nombre.') }}
          </li>
          <li v-for="b in shown" :key="b.name">
            <button type="button" class="pressable flex w-full items-center gap-3 px-3 py-2.5 text-left hover:bg-elevated/50 disabled:opacity-50" :disabled="!!going" @click="go(b)">
              <img v-if="b.logo" :src="b.logo" alt="" loading="lazy" class="size-8 shrink-0 rounded-lg bg-white object-contain p-0.5 ring ring-default">
              <span v-else class="grid size-8 shrink-0 place-items-center rounded-lg bg-elevated"><UIcon name="i-lucide-landmark" class="size-4" /></span>
              <span class="min-w-0 flex-1 truncate font-medium text-highlighted">{{ b.name }}</span>
              <UBadge v-if="b.beta" label="beta" color="neutral" variant="subtle" size="sm" />
              <UIcon :name="going === b.name ? 'i-lucide-loader-circle' : 'i-lucide-chevron-right'" class="size-4 shrink-0 text-dimmed" :class="{ 'animate-spin': going === b.name }" />
            </button>
          </li>
        </ul>
        <p class="text-xs text-muted">
          {{ t('A través de Enable Banking, proveedor autorizado de información de cuentas (PSD2). El permiso dura hasta 180 días; después te pediremos renovarlo.') }}
          <I18nText k="Cómo tratamos estos datos: {link}.">
            <template #link>
              <ULink :to="LEGAL.privacy" target="_blank" class="underline">{{ t('política de privacidad') }}</ULink>
            </template>
          </I18nText>
        </p>
      </div>
    </template>
  </AppSheet>
</template>
