<script setup lang="ts">
withDefaults(defineProps<{ title: string, years?: boolean }>(), { years: true })
const { years: list, year } = usePayslips()
</script>

<template>
  <UDashboardNavbar :title="title">
    <template #leading>
      <UDashboardSidebarCollapse />
    </template>
    <template #right>
      <slot />
      <USelect v-if="years && list.length" v-model="year" :items="list" icon="i-lucide-calendar" aria-label="Ejercicio" class="w-28" />
    </template>
  </UDashboardNavbar>
</template>
