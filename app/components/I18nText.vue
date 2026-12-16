<script setup lang="ts">
// A translated sentence with markup inside: each `{name}` left in the message renders the slot of that name, so a
// language can move the styled bit. `<I18nText k="Te quedas el {pct}"><template #pct><b>{{ … }}</b></template></I18nText>`
const props = defineProps<{ k: string, n?: number }>()
const { t } = useI18n()
const parts = computed(() => t(props.k, props.n === undefined ? undefined : { n: props.n }).split(/(\{\w+\})/))
</script>

<template>
  <template v-for="(p, i) in parts" :key="i">
    <slot v-if="/^\{\w+\}$/.test(p)" :name="p.slice(1, -1)" /><template v-else>{{ p }}</template>
  </template>
</template>
