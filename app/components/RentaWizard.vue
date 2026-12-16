<script setup lang="ts">
// Renta › Asistente de la renta: the AI asks, one question at a time and following that year's law, what the payslips
// don't say (family, home, investments, donations…) and turns the answers into items the estimate adds up
// (useRenta, server/utils/renta.ts). Each answer is stored, so leaving and coming back carries on where it was.
const props = defineProps<{ year: number }>()
const { profiles, step, save } = useRenta()
const { lite } = useRuntimeConfig().public
const models = useModels()
const model = ref<string>()
watchEffect(() => { model.value ??= models.value[0] })
const toast = useToast()
const { t } = useI18n()

const p = computed(() => profiles.value.find(x => x.year === props.year))
const answer = ref('')
const busy = ref(false)
const error = ref('')
watch(() => props.year, () => { answer.value = ''; error.value = '' })

async function go(a?: string) {
  if (busy.value) return
  busy.value = true
  error.value = ''
  try {
    await step(props.year, a, model.value)
    answer.value = ''
  } catch (e) {
    error.value = errorMessage(e) // the answer stays in the box, to send again
  } finally {
    busy.value = false
  }
}
const reply = (a = answer.value) => { if (a.trim()) go(a.trim()) }

const change = (next: TaxProfile) => save(next).catch(e => toast.add({ title: errorMessage(e), color: 'error', icon: 'i-lucide-circle-alert' }))
const remove = (x: RentaItem) => change({ ...p.value!, items: p.value!.items.filter(i => i !== x) })
function restart() {
  if (confirm(t('¿Borrar tus respuestas y partidas de la renta {year}?', { year: props.year }))) change(emptyProfile(props.year))
}
</script>

<template>
  <UCard>
    <template #header>
      <div class="flex flex-wrap items-start justify-between gap-3">
        <div class="flex min-w-0 gap-3">
          <span class="grid size-9 shrink-0 place-items-center rounded-lg bg-primary/10 text-primary" aria-hidden="true">
            <UIcon name="i-lucide-sparkles" class="size-4.5" />
          </span>
          <div class="min-w-0">
            <h2 class="card-title">
              {{ t('Afina la estimación con la IA') }}
            </h2>
            <p class="card-hint max-w-prose">
              {{ t('Te pregunto lo que tus nóminas no dicen (familia, vivienda, inversiones, donativos…) con la normativa de {year} y lo sumo al cálculo.', { year }) }}
            </p>
          </div>
        </div>
        <div class="flex gap-2 max-sm:w-full">
          <ModelSelect v-model="model" size="sm" class="w-44 max-sm:flex-1" />
          <UButton v-if="p" icon="i-lucide-trash-2" :label="t('Empezar de nuevo')" color="neutral" variant="ghost" size="sm" :disabled="busy" @click="restart" />
        </div>
      </div>
    </template>

    <div class="space-y-4">
      <UAlert
        v-if="lite && !models.length"
        color="warning"
        variant="subtle"
        icon="i-lucide-key-round"
        :title="t('Conecta tu IA para usar el asistente')"
        :actions="[{ label: t('Ir a Ajustes'), to: '/ajustes', color: 'warning', variant: 'outline' }]"
      />

      <div v-if="p?.next" class="space-y-3" aria-live="polite">
        <div>
          <p class="font-medium text-highlighted">
            {{ p.next.text }}
          </p>
          <p v-if="p.next.why" class="text-xs text-muted">{{ p.next.why }}</p>
        </div>
        <div v-if="p.next.options.length" class="flex flex-wrap gap-2">
          <UButton v-for="o in p.next.options" :key="o" :label="o" color="neutral" variant="outline" size="sm" :disabled="busy" @click="reply(o)" />
        </div>
        <form class="flex flex-wrap gap-2" @submit.prevent="reply()">
          <UInput
            v-model="answer"
            :inputmode="p.next.input === 'number' ? 'decimal' : 'text'"
            :placeholder="p.next.input === 'number' ? t('Importe en euros') : p.next.options.length ? t('U otra respuesta…') : t('Tu respuesta…')"
            :aria-label="t('Tu respuesta')"
            :disabled="busy"
            class="min-w-48 flex-1 private"
          />
          <UButton type="submit" :label="t('Responder')" :loading="busy" :disabled="!answer.trim()" />
          <UButton :label="t('No lo sé')" color="neutral" variant="ghost" :disabled="busy" @click="reply(t('No lo sé'))" />
        </form>
      </div>
      <UButton v-else-if="!p" icon="i-lucide-sparkles" :label="t('Empezar')" :loading="busy" @click="go()" />
      <form v-else class="space-y-2" @submit.prevent="reply()">
        <p class="text-sm text-muted">{{ t('He terminado las preguntas. ¿Algo más que deba saber?') }}</p>
        <div class="flex flex-wrap gap-2">
          <UInput v-model="answer" :placeholder="t('P. ej. «vendí 20 acciones con 600 € de ganancia»')" :aria-label="t('Algo más')" :disabled="busy" class="min-w-48 flex-1 private" />
          <UButton type="submit" :label="t('Añadir')" :loading="busy" :disabled="!answer.trim()" />
        </div>
      </form>

      <p v-if="busy" class="flex items-center gap-2 text-sm text-muted">
        <UIcon name="i-lucide-loader-circle" class="size-4 animate-spin" /> {{ t('Pensando…') }}
      </p>
      <UAlert v-if="error" color="error" variant="subtle" icon="i-lucide-circle-alert" :title="error" />

      <p v-if="p?.summary" class="text-sm private">{{ p.summary }}</p>

      <ul v-if="p?.items.length" class="divide-y divide-default text-sm">
        <li v-for="x in p.items" :key="x.label" class="flex items-start gap-3 py-2">
          <div class="min-w-0 flex-1">
            <p class="flex flex-wrap items-center gap-2 font-medium">
              {{ x.label }} <UBadge :label="t(RENTA_KINDS[x.kind])" color="neutral" variant="subtle" size="sm" />
            </p>
            <p v-if="x.note" class="text-xs text-muted private">{{ x.note }}</p>
          </div>
          <span class="num">{{ eur(x.amount) }}</span>
          <UButton icon="i-lucide-x" color="neutral" variant="ghost" size="xs" :aria-label="t('Quitar {label}', { label: x.label })" @click="remove(x)" />
        </li>
      </ul>

      <UCollapsible v-if="p?.facts.length">
        <UButton :label="t('Lo que me has contado ({n})', { n: p.facts.length })" color="neutral" variant="link" size="sm" trailing-icon="i-lucide-chevron-down" class="px-0" />
        <template #content>
          <ul class="mt-2 list-disc space-y-1 pl-5 text-xs text-muted private">
            <li v-for="f in p.facts" :key="f">{{ f }}</li>
          </ul>
        </template>
      </UCollapsible>
    </div>
  </UCard>
</template>
