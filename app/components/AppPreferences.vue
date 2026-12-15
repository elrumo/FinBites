<script setup lang="ts">
// Hide amounts and the colour theme: in Ajustes (larger screens) and in the tab bar's «Más» sheet (phones).
const colorMode = useColorMode()
const privacy = useCookie<boolean>('privacy', { default: () => false, maxAge: 60 * 60 * 24 * 365 })
const THEMES = [
  { label: 'Sistema', value: 'system', icon: 'i-lucide-monitor-smartphone' },
  { label: 'Claro', value: 'light', icon: 'i-lucide-sun' },
  { label: 'Oscuro', value: 'dark', icon: 'i-lucide-moon' }
]
const theme = computed({ get: () => colorMode.preference, set: (v: string) => { colorMode.preference = v } })
</script>

<template>
  <div class="divide-y divide-default">
    <label class="flex cursor-pointer items-center gap-3 px-4 py-3.5">
      <UIcon name="i-lucide-eye-off" class="size-5 shrink-0 text-muted" aria-hidden="true" />
      <span class="min-w-0 flex-1">
        <span class="block font-medium text-highlighted">Ocultar cifras</span>
        <span class="block text-xs text-muted">Difumina los importes, para mirar en público</span>
      </span>
      <USwitch v-model="privacy" aria-label="Ocultar cifras" size="lg" />
    </label>
    <div class="space-y-2.5 px-4 py-3.5">
      <p class="flex items-center gap-3 font-medium text-highlighted">
        <UIcon name="i-lucide-palette" class="size-5 shrink-0 text-muted" aria-hidden="true" />Apariencia
      </p>
      <UTabs v-model="theme" :items="THEMES" :content="false" class="w-full" aria-label="Apariencia" :ui="{ list: 'w-full bg-elevated/60 ring ring-default', trigger: 'flex-1' }" />
    </div>
  </div>
</template>
