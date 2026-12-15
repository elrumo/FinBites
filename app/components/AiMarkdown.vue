<script setup lang="ts">
import { fade } from 'comark/effects'
import { AiChart, AiComponent } from '#components'

// What the AI writes (assistant answers, dashboard widgets): markdown where a ```chart fence becomes a chart (AiChart)
// and a ```vue fence a component it wrote, run sandboxed (AiComponent).
const props = defineProps<{ value: string, streaming?: boolean }>()
const FENCES: Record<string, string> = { chart: 'ai-chart', vue: 'ai-component' }
const fences = ({ tag, node }: { tag: string, node: any[] }) => {
  const to = tag === 'pre' && FENCES[node[1]?.language]
  return to ? { tag: to, props: { code: (node[2]?.slice(2) ?? []).join(''), streaming: props.streaming } } : undefined
}
// Streamed words fade in: opacity only, which the compositor animates without layout or paint.
// Comark wraps just the new words in spans and merges them back into text once they're shown;
// fences (charts, components) never fade.
const effects = [fade()]
</script>

<template>
  <Markdown :value :streaming :components="{ AiChart, AiComponent }" :transform-node="fences" :effects />
</template>
