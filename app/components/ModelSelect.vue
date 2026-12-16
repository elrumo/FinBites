<script setup lang="ts">
// The AI model picker; in lite with no provider saved yet it is a button that opens the provider modal (default layout).
const model = defineModel<string>()
const models = useModels()
const setup = useState('ai-setup', () => false)
const lite = useRuntimeConfig().public.lite
const { t } = useI18n()
</script>

<template>
  <UButton v-if="lite && !models.length" icon="i-lucide-cpu" :label="t('Conectar IA')" color="neutral" variant="outline" @click="setup = true" />
  <USelect v-else v-model="model" :items="models" icon="i-lucide-cpu" :aria-label="t('Modelo')" />
</template>
