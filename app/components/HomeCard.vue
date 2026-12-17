<script setup lang="ts">
// A block of Inicio: a title, an optional line under it, and «Ver …» to the section it summarises.
defineProps<{ title: string, hint?: string, to?: string | Record<string, unknown>, more?: string, icon?: string }>()
</script>

<template>
  <section class="surface flex min-w-0 flex-col p-5 sm:p-6">
    <header class="mb-4 flex items-start justify-between gap-3">
      <div class="min-w-0">
        <h2 class="card-title flex items-center gap-2">
          <UIcon v-if="icon" :name="icon" class="size-4 shrink-0 text-muted" aria-hidden="true" />{{ title }}
        </h2>
        <p v-if="hint" class="card-hint">
          {{ hint }}
        </p>
      </div>
      <UButton v-if="to && more" :to="to" :label="more" trailing-icon="i-lucide-chevron-right" color="neutral" variant="ghost" size="sm" class="-me-2 -mt-1 shrink-0" />
    </header>
    <slot />
  </section>
</template>
