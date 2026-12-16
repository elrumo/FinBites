<script setup lang="ts">
const { t } = useI18n()
</script>

<template>
  <div class="grid min-h-dvh place-items-center bg-(--app-canvas) px-4 pt-[max(1.5rem,var(--safe-top))] pb-[max(1.5rem,var(--safe-bottom))]">
    <div class="w-full max-w-sm space-y-6">
      <AppLogo class="justify-center text-lg" />
      <div class="surface p-6 sm:p-8">
        <slot />
      </div>
      <p class="flex items-center justify-center gap-1.5 text-xs text-muted">
        <UIcon name="i-lucide-shield-check" class="size-3.5" aria-hidden="true" />{{ t('Tus nóminas, solo para ti.') }}
      </p>
    </div>
  </div>
</template>
