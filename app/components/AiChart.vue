<script setup lang="ts">
// A chart the AI drew: a ```chart fence holding JSON (the format is in server/utils/ask.ts, CHARTS). Rendered by AiMarkdown.
const props = defineProps<{ code: string, streaming?: boolean }>()
const FORMATS: Record<string, (v: number) => string> = { eur: eur0, pct, num: v => v.toLocaleString('es-ES') }
const TYPES = ['bar', 'line', 'area', 'donut']
const { t } = useI18n()
const chart = computed(() => {
  try {
    const c = JSON.parse(props.code)
    return typeof c?.index === 'string' && Array.isArray(c.data) && Array.isArray(c.categories) && c.categories.length ? c : null
  } catch { return null } // still streaming in, or broken
})
</script>

<template>
  <figure v-if="chart" class="my-4">
    <figcaption v-if="chart.title" class="card-title mb-2">{{ chart.title }}</figcaption>
    <UChart
      :type="TYPES.includes(chart.type) ? chart.type : 'bar'"
      :data="chart.data"
      :index="chart.index"
      :categories="chart.categories"
      :stacked="!!chart.stacked"
      :format="FORMATS[chart.format] || FORMATS.eur"
      :height="260"
      :aria-label="chart.title || t('Gráfico')"
    />
  </figure>
  <USkeleton v-else-if="streaming" class="my-4 h-64" />
  <p v-else class="my-4 text-sm text-muted">{{ t('No se pudo dibujar este gráfico.') }}</p>
</template>
