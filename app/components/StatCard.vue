<script setup lang="ts">
const props = defineProps<{ label: string, value: string, hint?: string, icon?: string, tone?: 'success' | 'error' }>()
const { t } = useI18n()
// A hint that opens with a change ("+0,2 p.p. vs año anterior", "-0,7 % vs …") shows it as a pill with its direction.
// Neutral colour: whether up is good depends on the figure (more gross, yes; more tax, no).
const trend = computed(() => {
  const m = /^([+\-−])\s?(\d[\d.,]*\s?(?:%|p\.p\.))\s*(.*)$/.exec(props.hint || '')
  return m ? { up: m[1] === '+', change: m[2], rest: m[3] } : undefined
})
</script>

<template>
  <div class="surface flex min-w-0 flex-col p-4 sm:p-5">
    <div class="flex items-center gap-2">
      <span v-if="icon" class="grid size-7 shrink-0 place-items-center rounded-lg bg-elevated text-toned">
        <UIcon :name="icon" class="size-4" aria-hidden="true" />
      </span>
      <span class="min-w-0 text-sm font-medium text-muted">{{ label }}</span>
    </div>
    <p class="stat-value mt-3 whitespace-normal text-balance" :class="{ 'text-success': tone === 'success', 'text-error': tone === 'error' }">
      {{ value }}
    </p>
    <p v-if="trend" class="private mt-1.5 flex flex-wrap items-center gap-x-1.5 gap-y-0.5 text-xs text-muted">
      <span class="inline-flex items-center gap-0.5 rounded-full bg-elevated px-1.5 py-0.5 font-medium text-toned tabular-nums">
        <UIcon :name="trend.up ? 'i-lucide-arrow-up-right' : 'i-lucide-arrow-down-right'" class="size-3" aria-hidden="true" />
        <span class="sr-only">{{ trend.up ? t('Sube') : t('Baja') }}</span>{{ trend.change }}
      </span>
      {{ trend.rest }}
    </p>
    <p v-else-if="hint" class="mt-1.5 text-xs text-muted" :class="{ private: /\d/.test(hint) }">
      {{ hint }}
    </p>
  </div>
</template>
