<script setup lang="ts">
// Renta › Normativa y fuentes: the rules this year's estimate, the renta wizard and the assistant use, each with the
// official source it comes from and when they were checked (shared/utils/rentaLaw.ts).
const props = defineProps<{ year: number }>()
const law = computed(() => lawFor(props.year))
const { t, dateLocale } = useI18n()
const source = (id: string) => law.value.sources.find(s => s.id === id)
</script>

<template>
  <UCard>
    <template #header>
      <h2 class="card-title">{{ t('Normativa y fuentes') }}</h2>
      <p class="text-xs text-muted">
        {{ law.year === year ? t('Ejercicio {year}, Estado y Comunidad de Madrid.', { year }) : t('Ejercicio {law} (aún no hay datos de {year}), Estado y Comunidad de Madrid.', { law: law.year, year }) }}
        {{ t('Comprobada el {date} en fuentes oficiales; la usan el cálculo, el asistente de la renta y el Asistente.', { date: new Date(law.checked).toLocaleDateString(dateLocale) }) }}
      </p>
    </template>

    <ul class="space-y-1 text-xs">
      <li v-for="s in law.sources" :key="s.id">
        <ULink :to="s.url" target="_blank" class="inline-flex items-center gap-1 underline">
          {{ s.title }}<UIcon name="i-lucide-external-link" class="size-3" aria-hidden="true" />
        </ULink>
        <span class="text-muted"> · {{ s.publisher }} · {{ t('actualizada {date}', { date: t(s.updated) }) }}</span>
      </li>
    </ul>

    <UCollapsible class="mt-3">
      <UButton :label="t('Ver las {n} reglas que se aplican', { n: law.rules.length })" color="neutral" variant="link" size="sm" trailing-icon="i-lucide-chevron-down" class="px-0" />
      <template #content>
        <ul class="mt-2 divide-y divide-default text-sm">
          <li v-for="r in law.rules" :key="r.topic + r.ref" class="py-2">
            <p class="font-medium text-highlighted">{{ t(r.topic) }}</p>
            <p class="text-muted">{{ t(r.text) }}</p>
            <p class="text-xs text-muted">
              {{ r.ref }} · <ULink :to="source(r.source)?.url" target="_blank" class="underline">{{ source(r.source)?.title || r.source }}</ULink>
            </p>
          </li>
        </ul>
      </template>
    </UCollapsible>
  </UCard>
</template>
