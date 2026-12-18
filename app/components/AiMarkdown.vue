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
// A table row holding a link to one of the user's things (a movement or an account: the assistant links them, ask.ts
// ACCOUNTS_RULE) opens it from anywhere on the row, unless text was being selected. The link itself opens as a link.
function openRow(e: MouseEvent) {
  const el = e.target as Element
  const a = el.closest('a') ? null : el.closest('tr')?.querySelector('a[href^="/"]')
  if (a && getSelection()?.isCollapsed !== false) navigateTo(a.getAttribute('href')!)
}
</script>

<template>
  <Markdown :value :streaming :components="{ AiChart, AiComponent }" :transform-node="fences" :effects class="[&_tr:has(a[href^='/'])]:cursor-pointer [&_tr:has(a[href^='/'])]:hover:bg-elevated/50" @click="openRow" />
</template>
