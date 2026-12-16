<script setup lang="ts">
// Resumen › Memoria: what the AI knows about the user beyond the payslips (shared/utils/memories.ts). The assistant
// keeps what it's told in a chat (guardar_memoria); here it can be read, corrected, removed or added. Every AI in the
// app reads it, and the ones with a key feed the figures too (the ESPP discount: Tus acciones).
const { memories, change } = useMemories()
const toast = useToast()
const { t, shortDate } = useI18n()
const KINDS = [{ label: t('Nota'), value: 'note' }, ...Object.entries(MEMORY_KEYS).map(([value, label]) => ({ label: t(label), value }))]

/** The memory being edited (its id), 'new' for the form at the bottom, or none. */
const editing = ref<string>()
const draft = reactive({ id: '', text: '', kind: 'note', value: undefined as number | undefined })
const saving = ref(false)
const ready = computed(() => draft.kind === 'note' ? Boolean(draft.text.trim()) : draft.value !== undefined)
function edit(m?: Memory) {
  Object.assign(draft, { id: m?.id ?? '', text: m?.text ?? '', kind: m?.key ?? 'note', value: m?.value })
  editing.value = m?.id ?? 'new'
}

async function run(c: MemoryChange) {
  saving.value = true
  try {
    await change(c)
    editing.value = undefined
    return true
  } catch (e) {
    toast.add({ title: errorMessage(e), color: 'error', icon: 'i-lucide-circle-alert' })
    return false
  } finally {
    saving.value = false
  }
}
const save = () => ready.value && run({ id: draft.id || undefined, text: draft.text, ...(draft.kind !== 'note' && { key: draft.kind, value: draft.value }) })
async function forget(m: Memory) {
  if (await run({ id: m.id, remove: true })) toast.add({ title: t('Olvidado'), description: m.text, icon: 'i-lucide-brain', actions: [{ label: t('Deshacer'), color: 'neutral', variant: 'outline', onClick: () => { run({ text: m.text, key: m.key, value: m.value }) } }] })
}
const day = shortDate

// Links to #memoria (Tus acciones, the assistant): the page scrolls in its panel, not the window, so scroll it here.
const route = useRoute()
const card = useTemplateRef<{ $el: HTMLElement }>('card')
const reveal = () => { if (route.hash === '#memoria') card.value?.$el.scrollIntoView({ behavior: 'smooth', block: 'start' }) }
onMounted(reveal)
watch(() => route.hash, reveal, { flush: 'post' })
</script>

<template>
  <UCard id="memoria" ref="card" class="scroll-mt-4">
    <template #header>
      <div class="flex flex-wrap items-start justify-between gap-3">
        <div>
          <h2 class="card-title">
            {{ t('Memoria') }}
          </h2>
          <p class="card-hint max-w-prose">
            {{ t('Lo que la IA sabe de ti además de tus nóminas. El Asistente lo guarda cuando se lo cuentas y lo tiene en cuenta en cada conversación, en los tableros y en la renta; el descuento ESPP, también en Tus acciones.') }}
          </p>
        </div>
        <UButton v-if="editing !== 'new'" icon="i-lucide-plus" :label="t('Añadir')" color="neutral" variant="outline" size="sm" @click="edit()" />
      </div>
    </template>

    <ul v-if="memories.length" class="-my-2 divide-y divide-default" :aria-label="t('Lo que recuerda la IA')">
      <li v-for="m in memories" :key="m.id" class="py-2.5">
        <form v-if="editing === m.id" class="flex flex-wrap items-center gap-2" @submit.prevent="save">
          <UInput v-model="draft.text" :aria-label="t('Qué recordar')" class="private min-w-0 flex-1 basis-60" autofocus />
          <UInputNumber v-if="m.key" v-model="draft.value" :min="0" :max="90" :step="0.5" :aria-label="t(MEMORY_KEYS[m.key])" class="private w-32" />
          <UButton type="submit" :label="t('Guardar')" size="sm" :loading="saving" :disabled="!ready" />
          <UButton :label="t('Cancelar')" color="neutral" variant="ghost" size="sm" @click="editing = undefined" />
        </form>
        <div v-else class="flex items-start gap-3">
          <UIcon :name="m.key ? 'i-lucide-calculator' : 'i-lucide-brain'" class="mt-0.5 size-4 shrink-0 text-muted" aria-hidden="true" />
          <div class="min-w-0 flex-1">
            <p class="private text-sm text-default">
              {{ m.text }}
            </p>
            <p class="text-xs text-muted">
              <template v-if="m.key">
                {{ t(MEMORY_KEYS[m.key]) }}: <span class="num private">{{ m.value?.toLocaleString('es-ES') }}</span> ·
              </template>
              {{ day(m.updatedAt) }}
            </p>
          </div>
          <UButton icon="i-lucide-pencil" color="neutral" variant="ghost" size="xs" :aria-label="t('Editar «{text}»', { text: m.text })" @click="edit(m)" />
          <UButton icon="i-lucide-trash-2" color="error" variant="ghost" size="xs" :aria-label="t('Olvidar «{text}»', { text: m.text })" :disabled="saving" @click="forget(m)" />
        </div>
      </li>
    </ul>
    <p v-else-if="editing !== 'new'" class="text-sm text-muted">
      {{ t('Aún no hay nada. Cuéntale al Asistente, por ejemplo, «mi plan ESPP compra con un 15 % de descuento», o añádelo tú.') }}
    </p>

    <form v-if="editing === 'new'" class="flex flex-wrap items-center gap-2" :class="{ 'mt-4': memories.length }" @submit.prevent="save">
      <USelect v-model="draft.kind" :items="KINDS" :aria-label="t('Tipo')" class="w-56 max-sm:w-full" />
      <UInput
        v-model="draft.text"
        :placeholder="draft.kind === 'note' ? t('Algo que deba saber, p. ej. «quiero ahorrar 10.000 € este año»') : t('Nota (opcional)')"
        :aria-label="t('Qué recordar')"
        class="private min-w-0 flex-1 basis-60"
        autofocus
      />
      <UInputNumber v-if="draft.kind !== 'note'" v-model="draft.value" :min="0" :max="90" :step="0.5" placeholder="15" :aria-label="t(MEMORY_KEYS[draft.kind as MemoryKey])" class="private w-32" />
      <UButton type="submit" :label="t('Guardar')" :loading="saving" :disabled="!ready" />
      <UButton :label="t('Cancelar')" color="neutral" variant="ghost" @click="editing = undefined" />
    </form>
  </UCard>
</template>
