<script setup lang="ts">
withDefaults(defineProps<{ title: string, years?: boolean }>(), { years: true })
const { years: list, year } = usePayslips()
// Privacy mode: a cookie, so the server renders the page blurred too. Every page with amounts has this navbar.
const privacy = useCookie<boolean>('privacy', { default: () => false, maxAge: 60 * 60 * 24 * 365 })
useHead({ bodyAttrs: { class: computed(() => privacy.value ? 'privacy' : '') } })
</script>

<template>
  <UDashboardNavbar :title="title">
    <template #leading>
      <UDashboardSidebarCollapse />
    </template>
    <template #right>
      <slot />
      <UTooltip :text="privacy ? 'Mostrar cifras' : 'Ocultar cifras'">
        <UButton
          :icon="privacy ? 'i-lucide-eye-off' : 'i-lucide-eye'"
          color="neutral"
          variant="ghost"
          aria-label="Ocultar cifras"
          :aria-pressed="privacy"
          @click="privacy = !privacy"
        />
      </UTooltip>
      <USelect v-if="years && list.length" v-model="year" :items="list" icon="i-lucide-calendar" aria-label="Ejercicio" class="w-28" />
    </template>
  </UDashboardNavbar>
</template>
