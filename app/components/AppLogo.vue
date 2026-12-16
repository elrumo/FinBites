<script setup lang="ts">
defineProps<{ collapsed?: boolean }>()
// The mark: a coin with a bite out of it. Ids per instance: the sidebar and a page may both show it.
const id = useId()
const { t } = useI18n()
</script>

<template>
  <NuxtLink to="/" class="flex items-center gap-2.5 text-highlighted" :aria-label="t('FinBites, inicio')">
    <svg viewBox="0 0 32 32" class="size-8 shrink-0 text-primary" aria-hidden="true">
      <defs>
        <mask :id="`bite-${id}`">
          <rect width="32" height="32" fill="white" />
          <circle cx="24" cy="8.5" r="5.25" fill="black" />
        </mask>
      </defs>
      <rect width="32" height="32" rx="9" fill="currentColor" />
      <g :mask="`url(#bite-${id})`">
        <circle cx="15.5" cy="16.5" r="9" fill="white" />
        <circle cx="15.5" cy="16.5" r="5.5" fill="none" stroke="currentColor" stroke-width="1.6" opacity="0.55" />
      </g>
    </svg>
    <span v-if="!collapsed" class="text-[1.0625rem] font-semibold tracking-tight">Fin<span class="display font-semibold text-primary">Bites</span></span>
  </NuxtLink>
</template>
