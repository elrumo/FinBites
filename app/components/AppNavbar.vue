<script setup lang="ts">
// Every page's top bar: its title, a line on what it's for (larger screens), its own actions (default slot),
// privacy mode and the year being looked at. Phones navigate with the tab bar (layouts/default.vue), so no menu button.
withDefaults(defineProps<{ title: string, description?: string, years?: boolean }>(), { years: true })
const { t } = useI18n()
const { years: list, year } = usePayslips()
const uploading = useState('upload', () => false)
// Privacy mode: a cookie, so the server renders the page blurred too. Every page with amounts has this navbar.
const privacy = useCookie<boolean>('privacy', { default: () => false, maxAge: 60 * 60 * 24 * 365 })
useHead({ bodyAttrs: { class: computed(() => privacy.value ? 'privacy' : '') } })
</script>

<template>
  <UDashboardNavbar :toggle="false" :ui="{ left: 'min-w-0', right: 'gap-1 sm:gap-1.5' }">
    <template #left>
      <UDashboardSidebarCollapse class="hit max-lg:hidden -ms-1.5" />
      <div class="min-w-0">
        <h1 class="truncate text-[1.0625rem] font-semibold tracking-tight text-highlighted lg:text-base">
          {{ title }}
        </h1>
        <p v-if="description" class="truncate text-xs text-muted max-lg:hidden">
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
      <!-- Phones: the sidebar's «Subir nóminas», always at hand. -->
      <UButton
        icon="i-lucide-plus"
        :aria-label="t('Subir nóminas')"
        class="hit rounded-full lg:hidden"
        @click="uploading = true"
      />
    </template>
  </UDashboardNavbar>
</template>
