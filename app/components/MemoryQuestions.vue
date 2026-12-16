<script setup lang="ts">
// What the payslips need the user to tell (shared/utils/memories.ts QUESTIONS), e.g. the ESPP plan's discount once a
// payslip buys shares. On Resumen it asks about what's already stored; in the upload dialog, about what was just read.
// The answer is a memory, so every payslip uses it at once and Memoria can change it later. «Ahora no» waits for the
// next visit (useState: until the page reloads).
const { data } = usePayslips()
const { memories, change } = useMemories()
const toast = useToast()
const { t } = useI18n()
const later = useState<string[]>('questions-later', () => [])
const shown = computed(() => pendingQuestions(data.value, memories.value).filter(q => !later.value.includes(q.key)))
const values = reactive<Record<string, number | ''>>({})
// A native number field: its value changes as it's typed (UInputNumber's only on blur), so Guardar and the example keep up.
const valid = (v: unknown): v is number => typeof v === 'number' && v >= 0 && v <= 90
const saving = ref<string>()

async function answer(q: (typeof QUESTIONS)[number], value: number) {
  saving.value = q.key
  try {
    await change({ key: q.key, value, text: q.said(value) })
    toast.add({ title: t('Guardado en Memoria'), description: q.said(value), icon: 'i-lucide-brain' })
  } catch (e) {
    toast.add({ title: errorMessage(e), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    saving.value = undefined
  }
}
</script>

<template>
  <section
    v-for="q in shown"
    :key="q.key"
    class="rise shrink-0 rounded-xl bg-primary/8 p-4 ring ring-primary/15 sm:p-5"
    :aria-labelledby="`q-${q.key}`"
  >
    <div class="flex items-start gap-3">
      <UIcon name="i-lucide-message-circle-question" class="mt-0.5 size-5 shrink-0 text-primary" aria-hidden="true" />
      <div class="min-w-0 flex-1">
        <h2 :id="`q-${q.key}`" class="text-sm font-semibold text-highlighted">
          {{ t(q.title) }}
        </h2>
        <p class="mt-1 max-w-prose text-sm text-muted">
          {{ t(q.text) }}
        </p>
        <form class="mt-3 flex flex-wrap items-center gap-2" @submit.prevent="valid(values[q.key]) && answer(q, values[q.key] as number)">
          <UInput
            v-model.number="values[q.key]"
            type="number"
            inputmode="decimal"
            min="0"
            max="90"
            step="0.5"
            placeholder="15"
            :aria-label="t(MEMORY_KEYS[q.key])"
            class="private w-28"
            :ui="{ trailing: 'pointer-events-none' }"
          >
            <template #trailing>
              <span class="text-xs text-muted">%</span>
            </template>
          </UInput>
          <UButton type="submit" :label="t('Guardar')" size="sm" :loading="saving === q.key" :disabled="!valid(values[q.key])" />
          <UButton :label="t(q.none)" color="neutral" variant="outline" size="sm" :disabled="saving === q.key" @click="answer(q, 0)" />
          <UButton :label="t('Ahora no')" color="neutral" variant="ghost" size="sm" @click="later.push(q.key)" />
        </form>
        <p v-if="valid(values[q.key]) && values[q.key]" class="mt-2 text-xs text-muted" aria-live="polite">
          {{ q.effect(values[q.key] as number) }}
        </p>
      </div>
    </div>
  </section>
</template>
