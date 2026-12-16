<script setup lang="ts">
// Hide amounts and the colour theme: in Ajustes (larger screens) and in the tab bar's «Más» sheet (phones).
const colorMode = useColorMode()
const privacy = useCookie<boolean>('privacy', { default: () => false, maxAge: 60 * 60 * 24 * 365 })
// Language: the browser's unless one is picked here (useI18n).
const { t, picked, setLang } = useI18n()
const THEMES = [
  { label: t('Sistema'), value: 'system', icon: 'i-lucide-monitor-smartphone' },
  { label: t('Claro'), value: 'light', icon: 'i-lucide-sun' },
  { label: t('Oscuro'), value: 'dark', icon: 'i-lucide-moon' }
]
const theme = computed({ get: () => colorMode.preference, set: (v: string) => { colorMode.preference = v } })
const LANGS = [{ label: t('Idioma del navegador'), value: 'auto' }, ...Object.entries(LANGUAGES).map(([value, label]) => ({ label, value }))]
const language = computed({ get: () => picked.value ?? 'auto', set: (v: string) => setLang(v === 'auto' ? null : v as Lang) })
</script>

<template>
  <div class="divide-y divide-default">
    <label class="flex cursor-pointer items-center gap-3 px-4 py-3.5">
      <UIcon name="i-lucide-eye-off" class="size-5 shrink-0 text-muted" aria-hidden="true" />
      <span class="min-w-0 flex-1">
        <span class="block font-medium text-highlighted">{{ t('Ocultar cifras') }}</span>
        <span class="block text-xs text-muted">{{ t('Difumina los importes, para mirar en público') }}</span>
      </span>
      <USwitch v-model="privacy" :aria-label="t('Ocultar cifras')" size="lg" />
    </label>
    <div class="space-y-2.5 px-4 py-3.5">
      <p class="flex items-center gap-3 font-medium text-highlighted">
        <UIcon name="i-lucide-palette" class="size-5 shrink-0 text-muted" aria-hidden="true" />{{ t('Apariencia') }}
      </p>
      <UTabs v-model="theme" :items="THEMES" :content="false" class="w-full" :aria-label="t('Apariencia')" :ui="{ list: 'w-full bg-elevated/60 ring ring-default', trigger: 'flex-1' }" />
    </div>
    <label class="flex items-center gap-3 px-4 py-3.5">
      <UIcon name="i-lucide-languages" class="size-5 shrink-0 text-muted" aria-hidden="true" />
      <span class="min-w-0 flex-1 font-medium text-highlighted">{{ t('Idioma') }}</span>
      <USelect v-model="language" :items="LANGS" :aria-label="t('Idioma')" color="neutral" variant="soft" class="w-44" />
    </label>
  </div>
</template>
