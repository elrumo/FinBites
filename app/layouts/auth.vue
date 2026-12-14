<template>
  <div class="min-h-dvh grid place-items-center p-4 bg-muted">
    <div class="w-full max-w-sm space-y-6">
      <AppLogo class="justify-center text-lg" />
      <UPageCard variant="subtle"><slot /></UPageCard>
    </div>
  </div>
</template>
