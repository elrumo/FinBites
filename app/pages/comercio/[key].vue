<script setup lang="ts">
import type { Txn } from '../../../shared/utils/money'
import type { PayeeHistory } from '../../../shared/utils/analysis'
import type { PayeeProfile } from '../../../shared/utils/profiles'

// A payee's page (a shop, a company or a person, by payeeKey): totals, month by month, their rhythm and what comes
// next, and every movement with them, with every payee of the same contact or website. GET /api/payees/:key.
const { t } = useI18n()
const route = useRoute()
const router = useRouter()
const cats = useCategories()
const profiles = useProfiles()
const key = computed(() => String(route.params.key))
const { data, status, error, refresh } = await useFetch<{ payee: PayeeHistory, txns: Txn[], keys: string[], profile: PayeeProfile | null }>(() => `/api/payees/${encodeURIComponent(key.value)}`, { deep: true })
const p = computed(() => data.value?.payee)
const profile = computed(() => profiles.of(key.value))
const name = computed(() => profile.value?.name || p.value?.payee || '')
const editing = ref(false)
useHead({ title: () => `${name.value || t('Comercio')} · FinBites` })
const back = () => import.meta.client && window.history.state?.back ? router.back() : navigateTo('/movimientos')
</script>

<template>
  <UDashboardPanel id="payee">
    <template #header>
      <AppNavbar :title="name || t('Comercio')" :description="t('Todo lo que has pagado y recibido, y lo que viene.')" :years="false">
        <template #leading>
          <UTooltip :text="t('Volver')">
            <UButton icon="i-lucide-arrow-left" :aria-label="t('Volver')" color="neutral" variant="ghost" class="hit" @click="back" />
          </UTooltip>
        </template>
      </AppNavbar>
    </template>

    <template #body>
      <div v-if="status === 'pending' && !data" class="grid place-items-center py-20">
        <UIcon name="i-lucide-loader-circle" class="size-6 animate-spin text-muted" />
      </div>
      <section v-else-if="error || !data || !p" class="surface mx-auto max-w-xl px-6 py-10 text-center">
        <UIcon name="i-lucide-search-x" class="size-8 text-muted" />
        <p class="mt-3 text-sm text-muted">
          {{ errorText(error, t('No hay movimientos con ese comercio o persona')) }}
        </p>
        <UButton :label="t('Movimientos')" to="/movimientos" icon="i-lucide-arrow-left-right" class="mt-5" />
      </section>
      <UCard v-else class="mx-auto w-full max-w-4xl">
        <template #header>
          <div class="morph-on flex flex-wrap items-center gap-3">
            <PayeeAvatar :profile="profile" :icon="cats.find(p.category)?.icon || 'i-lucide-store'" large class="morph-avatar" />
            <div class="min-w-0">
              <h2 class="morph-title card-title truncate">
                {{ name }}
              </h2>
              <p class="flex flex-wrap items-center gap-1.5 text-xs text-muted">
                <UBadge :label="cats.label(p.category)" :icon="cats.find(p.category)?.icon || 'i-lucide-circle-dashed'" color="neutral" variant="subtle" size="sm" />
                <span v-if="profile?.contact" class="inline-flex items-center gap-1"><UIcon name="i-lucide-contact" class="size-3.5" aria-hidden="true" />{{ profile.contact }}</span>
                <span v-else-if="profile?.domain">{{ profile.domain }}</span>
                <span v-if="name !== p.payee">{{ t('En el banco: {name}', { name: p.payee }) }}</span>
                <span v-if="data.keys.length > 1">{{ t('{n} nombres en el banco', { n: data.keys.length }) }}</span>
              </p>
            </div>
            <div class="ms-auto flex gap-1">
              <UButton :label="t('Editar')" icon="i-lucide-pencil" color="neutral" variant="ghost" size="sm" @click="editing = true" />
              <UButton :label="t('Buscar en Movimientos')" :to="{ path: '/movimientos', query: { q: p.payee } }" icon="i-lucide-search" color="neutral" variant="ghost" size="sm" />
            </div>
          </div>
        </template>
        <PayeeDetail :payee="p" :txns="data.txns" @changed="refresh()" />
      </UCard>
      <PayeeProfileEditor v-if="p" v-model:open="editing" :payee-key="key" :bank="p.payee" :usual="p.category" @saved="refresh()" />
    </template>
  </UDashboardPanel>
</template>
