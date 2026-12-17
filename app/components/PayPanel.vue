<script setup lang="ts">
// The Sueldo page (/sueldo), and lite's Inicio (`home`): the payslip dashboard with its navbar.
const props = defineProps<{ home?: boolean }>()
const { t } = useI18n()
const title = computed(() => props.home ? t('Inicio') : t('Sueldo'))
useHead({ title: () => `${title.value} · FinBites` })
const { data, current: a } = usePayslips()
const editing = ref(false)
</script>

<template>
  <UDashboardPanel :id="home ? 'home' : 'pay'">
    <template #header>
      <AppNavbar :title="title" :section="home ? undefined : 'sueldo'" :description="a ? t('Tu {year} de un vistazo: lo que cobras, lo que pagas y cómo cambia', { year: a.year }) : t('Tus nóminas, analizadas')">
        <UTooltip v-if="data.length" :text="editing ? t('Terminar') : t('Personalizar tarjetas')">
          <UButton
            :icon="editing ? 'i-lucide-check' : 'i-lucide-sliders-horizontal'"
            color="neutral"
            :variant="editing ? 'soft' : 'ghost'"
            :aria-label="t('Personalizar tarjetas')"
            :aria-pressed="editing"
            class="hit"
            @click="editing = !editing"
          />
        </UTooltip>
      </AppNavbar>
    </template>

    <template #body>
      <PaySummary v-model:editing="editing" />
    </template>
  </UDashboardPanel>
</template>
