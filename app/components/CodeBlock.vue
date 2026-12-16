<script setup lang="ts">
// A command to copy (the public pages): monospace, scrolls sideways rather than wrapping; the button stays clear of it.
const props = defineProps<{ code: string }>()
const { t } = useI18n()
const toast = useToast()
const copied = ref(false)
async function copy() {
  // Refused (no clipboard permission, not focused): say so, as the app's update alert does.
  const ok = await navigator.clipboard.writeText(props.code).then(() => true, () => false)
  if (!ok) return toast.add({ title: t('No se pudo copiar: selecciónalo y cópialo'), color: 'error', icon: 'i-lucide-circle-alert' })
  copied.value = true
  setTimeout(() => { copied.value = false }, 2000)
}
</script>

<template>
  <div class="flex items-start rounded-lg bg-elevated/60 ring ring-default">
    <pre class="min-w-0 flex-1 overflow-x-auto py-3 pr-2 pl-4 font-mono text-[0.8125rem] leading-relaxed text-highlighted"><code>{{ code }}</code></pre>
    <UButton
      :icon="copied ? 'i-lucide-check' : 'i-lucide-copy'"
      :aria-label="copied ? t('Copiado') : t('Copiar')"
      color="neutral"
      variant="ghost"
      size="sm"
      class="hit m-1.5 shrink-0"
      @click="copy"
    />
    <span class="sr-only" aria-live="polite">{{ copied ? t('Copiado') : '' }}</span>
  </div>
</template>
