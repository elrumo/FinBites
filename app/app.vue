<script setup lang="ts">
import { es } from '@nuxt/ui/locale'

const mobile = useIsMobile()
// The browser's bars take the canvas colour: the system's light or dark, or the mode picked in the app.
const colorMode = useColorMode()
const CANVAS = { light: '#f5f7fa', dark: '#0f172a' }
useHead({
  meta: computed(() => colorMode.preference === 'system' || colorMode.unknown
    ? [
        { key: 'theme-light', name: 'theme-color', content: CANVAS.light, media: '(prefers-color-scheme: light)' },
        { key: 'theme-dark', name: 'theme-color', content: CANVAS.dark, media: '(prefers-color-scheme: dark)' }
      ]
    : [{ key: 'theme-light', name: 'theme-color', content: colorMode.value === 'dark' ? CANVAS.dark : CANVAS.light }])
})
</script>

<template>
  <!-- Phones: toasts drop from the top, clear of the tab bar and the thumb. -->
  <UApp :locale="es" :toaster="{ position: mobile ? 'top-center' : 'bottom-right' }">
    <NuxtPwaAssets />
    <NuxtLayout>
      <NuxtPage />
    </NuxtLayout>
  </UApp>
</template>
