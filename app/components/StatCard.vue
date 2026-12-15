<script setup lang="ts">
defineProps<{ label: string, value: string, hint?: string, icon?: string, tone?: 'success' | 'error' }>()
</script>

<template>
  <UCard :ui="{ body: 'p-4 sm:p-4' }">
    <div class="flex items-center justify-between gap-2">
      <span class="eyebrow">{{ label }}</span>
      <UIcon v-if="icon" :name="icon" class="size-4 text-dimmed" aria-hidden="true" />
    </div>
    <p class="stat-value mt-2 whitespace-normal text-balance" :class="{ 'text-success': tone === 'success', 'text-error': tone === 'error' }">{{ value }}</p>
    <p v-if="hint" class="mt-1 text-xs text-muted" :class="{ private: /\d/.test(hint) }">{{ hint }}</p>
  </UCard>
</template>
