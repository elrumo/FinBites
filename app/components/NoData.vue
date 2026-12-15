<script setup lang="ts">
const uploading = useState('upload')
// Lite: a demo with example payslips, to look around before adding an AI and PDFs.
const demo = useRuntimeConfig().public.lite ? useDemo() : undefined
const actions = [
  { label: 'Subir nóminas', icon: 'i-lucide-upload', onClick: () => { uploading.value = true } },
  ...(demo ? [{ label: 'Ver demo', icon: 'i-lucide-flask-conical', color: 'neutral' as const, variant: 'outline' as const, onClick: demo.start }] : [])
]
</script>

<template>
  <UEmpty
    icon="i-lucide-file-up"
    title="Aún no hay nóminas"
    description="Sube tus PDF y la IA extraerá cada concepto, o importa un JSON del panel anterior."
    :actions="actions"
    class="py-16"
  />
</template>
