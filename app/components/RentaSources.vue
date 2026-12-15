<script setup lang="ts">
// Renta › Normativa y fuentes: the rules this year's estimate, the renta wizard and the assistant use, each with the
// official source it comes from and when they were checked (shared/utils/rentaLaw.ts).
const props = defineProps<{ year: number }>()
const law = computed(() => lawFor(props.year))
const source = (id: string) => law.value.sources.find(s => s.id === id)
</script>

<template>
  <UCard>
    <template #header>
      <h2 class="card-title">Normativa y fuentes</h2>
      <p class="text-xs text-muted">
        Ejercicio {{ law.year }}<template v-if="law.year !== year"> (aún no hay datos de {{ year }})</template>, Estado y Comunidad de Madrid.
        Comprobada el {{ new Date(law.checked).toLocaleDateString('es-ES') }} en fuentes oficiales; la usan el cálculo, el asistente de la renta y el Asistente.
      </p>
    </template>

    <ul class="space-y-1 text-xs">
      <li v-for="s in law.sources" :key="s.id">
        <ULink :to="s.url" target="_blank" class="inline-flex items-center gap-1 underline">
          {{ s.title }}<UIcon name="i-lucide-external-link" class="size-3" aria-hidden="true" />
        </ULink>
        <span class="text-muted"> · {{ s.publisher }} · actualizada {{ s.updated }}</span>
      </li>
    </ul>

    <UCollapsible class="mt-3">
      <UButton :label="`Ver las ${law.rules.length} reglas que se aplican`" color="neutral" variant="link" size="sm" trailing-icon="i-lucide-chevron-down" class="px-0" />
      <template #content>
        <ul class="mt-2 divide-y divide-default text-sm">
          <li v-for="r in law.rules" :key="r.topic + r.ref" class="py-2">
            <p class="font-medium text-highlighted">{{ r.topic }}</p>
            <p class="text-muted">{{ r.text }}</p>
            <p class="text-xs text-dimmed">
              {{ r.ref }} · <ULink :to="source(r.source)?.url" target="_blank" class="underline">{{ source(r.source)?.title || r.source }}</ULink>
            </p>
          </li>
        </ul>
      </template>
    </UCollapsible>
  </UCard>
</template>
