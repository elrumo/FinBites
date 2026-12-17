<script setup lang="ts">
// Every page's top bar: its title, a line on what it's for (larger screens), its own actions (default slot),
// privacy mode and the year being looked at. Phones navigate with the tab bar (layouts/default.vue), so no menu button.
// `section`: the tabs of a section with pages under it (Sueldo: Resumen, Nóminas, Desglose; Asistente: Chat, Tableros).
const props = withDefaults(defineProps<{ title: string, description?: string, years?: boolean, section?: 'sueldo' | 'ia' }>(), { years: true })
const { t } = useI18n()
const { years: list, year } = usePayslips()
const { sectionTabs } = useNav()
const tabs = computed(() => props.section ? sectionTabs[props.section] : [])
const { items: addItems, uploading } = useAdd()
// Privacy mode: a cookie, so the server renders the page blurred too. Every page with amounts has this navbar.
const privacy = useCookie<boolean>('privacy', { default: () => false, maxAge: 60 * 60 * 24 * 365 })
useHead({ bodyAttrs: { class: computed(() => privacy.value ? 'privacy' : '') } })
</script>

<template>
  <UDashboardNavbar :toggle="false" :ui="{ left: 'min-w-0', right: 'gap-1 sm:gap-1.5' }">
    <template #left>
      <UDashboardSidebarCollapse class="hit max-lg:hidden -ms-1.5" />
      <slot name="leading" />
      <div class="min-w-0">
        <h1 class="page-title truncate text-[1.0625rem] font-semibold tracking-tight text-highlighted lg:text-base">
          {{ title }}
        </h1>
        <p v-if="description" class="page-description truncate text-xs text-muted max-lg:hidden">
          {{ description }}
        </p>
      </div>
    </template>
    <template #right>
      <slot />
      <UTooltip :text="privacy ? t('Mostrar cifras') : t('Ocultar cifras')">
        <UButton
          :icon="privacy ? 'i-lucide-eye-off' : 'i-lucide-eye'"
          color="neutral"
          :variant="privacy ? 'soft' : 'ghost'"
          :aria-label="t('Ocultar cifras')"
          :aria-pressed="privacy"
          class="hit"
          @click="privacy = !privacy"
        />
      </UTooltip>
      <USelect
        v-if="years && list.length"
        v-model="year"
        :items="list"
        :aria-label="t('Ejercicio')"
        color="neutral"
        variant="soft"
        :ui="{ base: 'rounded-full ps-3.5 font-semibold tabular-nums', trailingIcon: 'text-muted' }"
        class="w-[5.75rem]"
      />
      <!-- Phones: the sidebar's «Añadir», always at hand. -->
      <UDropdownMenu v-if="addItems.length > 1" :items="addItems" :content="{ align: 'end' }" :ui="{ content: 'w-80' }">
        <UButton icon="i-lucide-plus" :aria-label="t('Añadir')" class="hit rounded-full lg:hidden" />
      </UDropdownMenu>
      <UButton
        v-else
        icon="i-lucide-plus"
        :aria-label="t('Subir nóminas')"
        class="hit rounded-full lg:hidden"
        @click="uploading = true"
      />
    </template>
  </UDashboardNavbar>
  <UDashboardToolbar v-if="tabs.length" class="bg-(--app-canvas)/85 backdrop-blur-xl px-4 sm:px-6 lg:px-8 overflow-x-auto">
    <UNavigationMenu :items="tabs" highlight class="-mx-1 flex-1" :ui="{ link: 'text-[0.9375rem]' }" />
  </UDashboardToolbar>
</template>
