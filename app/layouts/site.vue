<script setup lang="ts">
import type { NavigationMenuItem } from '@nuxt/ui'

// The public pages (welcome.vue, self-hosting.vue): a site header and footer instead of the app's sidebar.
const { t } = useI18n()
const { user } = useAuth()
const route = useRoute()
// In-page anchors are never "active": vue-router would light all three up on /welcome.
const items = computed<NavigationMenuItem[]>(() => [
  { label: t('Funciones'), to: '/welcome#funciones', active: false },
  { label: t('iPhone y Mac'), to: '/welcome#apple', active: false },
  { label: t('Código abierto'), to: '/welcome#codigo-abierto', active: false },
  { label: t('Autoalojar'), to: '/self-hosting', active: route.path === '/self-hosting' }
])
</script>

<template>
  <div class="min-h-dvh bg-(--app-canvas)">
    <UHeader
      :ui="{
        root: 'bg-(--app-canvas)/80 backdrop-blur-xl pt-(--safe-top) h-[calc(var(--ui-header-height)+var(--safe-top))]',
        header: 'pt-(--safe-top) h-[calc(var(--ui-header-height)+var(--safe-top))]'
      }"
    >
      <template #left>
        <AppLogo />
      </template>

      <UNavigationMenu :items="items" variant="link" />

      <template #right>
        <UColorModeButton class="hit" />
        <UButton :to="GITHUB_URL" target="_blank" icon="i-lucide-github" color="neutral" variant="ghost" class="hit" :aria-label="t('Código en GitHub')" />
        <UButton v-if="user" to="/" :label="t('Abrir la app')" color="neutral" variant="outline" class="max-sm:hidden" />
        <UButton v-else to="/login" :label="t('Entrar')" color="neutral" variant="outline" class="max-sm:hidden" />
      </template>

      <template #body>
        <UNavigationMenu :items="items" orientation="vertical" class="-mx-2.5" />
        <UButton
          :to="user ? '/' : '/login'"
          :label="user ? t('Abrir la app') : t('Entrar')"
          color="neutral"
          variant="outline"
          size="lg"
          block
          class="mt-6"
        />
      </template>
    </UHeader>

    <UMain>
      <slot />
    </UMain>

    <UFooter :ui="{ root: 'border-t border-default pb-(--safe-bottom)' }">
      <template #left>
        <p class="text-sm text-muted">
          {{ t('FinBites es de código abierto. Tus nóminas, solo para ti.') }}
        </p>
      </template>
      <template #right>
        <UButton :to="LEGAL.privacy" :label="t('Privacidad')" color="neutral" variant="link" />
        <UButton :to="LEGAL.terms" :label="t('Términos')" color="neutral" variant="link" />
        <UButton to="/self-hosting" :label="t('Autoalojar')" color="neutral" variant="link" />
        <UButton to="https://logo.dev" target="_blank" :label="t('Logos de Logo.dev')" color="neutral" variant="link" />
        <UButton :to="TESTFLIGHT_URL" target="_blank" :label="t('Beta en TestFlight')" icon="i-lucide-apple" color="neutral" variant="link" />
        <UButton :to="GITHUB_URL" target="_blank" :label="t('GitHub')" icon="i-lucide-github" color="neutral" variant="link" />
      </template>
    </UFooter>
  </div>
</template>
