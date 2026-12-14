<script setup lang="ts">
defineProps<{ collapsed?: boolean }>()
</script>

<template>
  <NuxtLink to="/" class="flex items-center gap-2 font-semibold text-highlighted" aria-label="financeBites, inicio">
    <span class="grid place-items-center size-7 rounded-md bg-primary text-inverted shrink-0"><UIcon name="i-lucide-wallet-cards" class="size-4" /></span>
    <span v-if="!collapsed">finance<span class="text-primary">Bites</span></span>
  </NuxtLink>
</template>
