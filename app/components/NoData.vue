<script setup lang="ts">
const uploading = useState('upload')
</script>

<template>
  <UEmpty
    icon="i-lucide-file-up"
    title="Aún no hay nóminas"
    description="Sube tus PDF y la IA extraerá cada concepto, o importa un JSON del panel anterior."
    :actions="[{ label: 'Subir nóminas', icon: 'i-lucide-upload', onClick: () => { uploading = true } }]"
    class="py-16"
  />
</template>
