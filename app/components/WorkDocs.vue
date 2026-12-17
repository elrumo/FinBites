<script setup lang="ts">
import { DOC_KINDS, type DocKind } from '../../shared/utils/workdocs'

// «Documentos del trabajo»: the contract, what the job pays and its benefits, the collective agreement… The server keeps
// only their text, and the Asistente searches it (buscar_documentos) to answer about them. /api/workdocs.
type Doc = { id: string, kind: DocKind, name: string, chars: number, createdAt?: string }
const { t, shortDate } = useI18n()
const toast = useToast()
const { data: docs, refresh } = useFetch<Doc[]>('/api/workdocs', { key: 'workdocs', default: () => [] })
const kindItems = Object.entries(DOC_KINDS).map(([value, k]) => ({ value, label: t(k.label), icon: k.icon }))
const kindOf = (k: DocKind) => DOC_KINDS[k] ?? DOC_KINDS.otro

// Adding some: their kind, a name (the file's by default; with several, each its own) and the files, PDFs or text.
const adding = ref(false)
const form = reactive({ kind: 'contrato' as DocKind, name: '', files: [] as File[] })
const picker = useTemplateRef<HTMLInputElement>('docInput')
const stem = (f: File) => f.name.replace(/\.[a-z0-9]+$/i, '')
function picked(e: Event) {
  const input = e.target as HTMLInputElement
  form.files = [...input.files ?? []]
  input.value = ''
  if (form.files.length === 1 && !form.name.trim()) form.name = stem(form.files[0]!)
}
const busy = ref(false)
async function upload() {
  if (!form.files.length) return
  busy.value = true
  const failed: File[] = []
  for (const file of form.files) {
    try {
      const body = new FormData()
      body.append('file', file)
      body.append('kind', form.kind)
      body.append('name', form.files.length === 1 ? form.name.trim() : stem(file))
      await $fetch('/api/workdocs', { method: 'POST', body })
    } catch (e) {
      failed.push(file)
      toast.add({ title: errorText(e), description: form.files.length > 1 ? file.name : undefined, color: 'error', icon: 'i-lucide-circle-alert' })
    }
  }
  const saved = form.files.length - failed.length
  if (saved) toast.add({ title: saved === 1 ? t('Documento guardado') : t('{n} documentos guardados', { n: saved }), color: 'success', icon: 'i-lucide-check' })
  if (failed.length) form.files = failed // what didn't go up, to try again
  else {
    Object.assign(form, { kind: 'contrato', name: '', files: [] })
    adding.value = false
  }
  busy.value = false
  await refresh()
}
async function remove(d: Doc) {
  try {
    await $fetch(`/api/workdocs/${d.id}`, { method: 'DELETE' })
    await refresh()
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  }
}
</script>

<template>
  <UCard>
    <template #header>
      <div class="flex items-start justify-between gap-3">
        <div class="min-w-0">
          <h2 class="card-title">
            {{ t('Documentos del trabajo') }}
          </h2>
          <p class="card-hint">
            {{ t('Tu contrato, tu convenio, lo que te pagan y sus beneficios: el Asistente los consulta para responderte sobre ellos y sobre tu nómina.') }}
          </p>
        </div>
        <UButton v-if="!adding" :label="t('Añadir')" icon="i-lucide-file-plus" color="neutral" variant="outline" size="sm" class="shrink-0" @click="adding = true" />
      </div>
    </template>

    <form v-if="adding" class="mb-4 space-y-4 rounded-xl bg-elevated/50 p-4" @submit.prevent="upload">
      <div class="grid gap-4 sm:grid-cols-2">
        <UFormField :label="t('Tipo')">
          <USelect v-model="form.kind" :items="kindItems" class="w-full" />
        </UFormField>
        <UFormField v-if="form.files.length < 2" :label="t('Nombre')">
          <UInput v-model="form.name" maxlength="120" :placeholder="t(kindOf(form.kind).label)" class="w-full" />
        </UFormField>
      </div>
      <input ref="docInput" type="file" multiple accept="application/pdf,.pdf,text/plain,.txt,text/markdown,.md" class="hidden" @change="picked">
      <div class="flex flex-wrap items-center gap-2">
        <UButton :label="form.files.length ? form.files.map(f => f.name).join(', ') : t('Elegir archivo')" icon="i-lucide-paperclip" color="neutral" variant="outline" class="max-w-full" :ui="{ label: 'truncate' }" @click="picker?.click()" />
        <span class="text-xs text-muted">{{ t('PDF o texto. Si es un escaneo, pásalo antes por un OCR.') }}</span>
      </div>
      <div class="flex flex-wrap gap-2">
        <UButton type="submit" :label="t('Subir')" icon="i-lucide-upload" :loading="busy" :disabled="!form.files.length" />
        <UButton :label="t('Cancelar')" color="neutral" variant="ghost" :disabled="busy" @click="adding = false" />
      </div>
    </form>

    <p v-if="!docs.length && !adding" class="py-4 text-center text-sm text-muted">
      {{ t('Aún no hay ninguno.') }}
    </p>
    <ul class="divide-y divide-default">
      <li v-for="d in docs" :key="d.id" class="flex items-center gap-3 py-2.5">
        <span class="grid size-9 shrink-0 place-items-center rounded-xl bg-elevated text-toned">
          <UIcon :name="kindOf(d.kind).icon" class="size-4" aria-hidden="true" />
        </span>
        <span class="min-w-0 flex-1">
          <span class="block truncate text-sm font-medium text-highlighted">{{ d.name }}</span>
          <span class="block truncate text-xs text-muted">
            {{ t(kindOf(d.kind).label) }} · {{ t('{n} caracteres', { n: d.chars.toLocaleString('es-ES') }) }}<template v-if="d.createdAt"> · {{ shortDate(d.createdAt) }}</template>
          </span>
        </span>
        <UPopover>
          <UButton icon="i-lucide-trash-2" color="error" variant="ghost" size="sm" class="hit" :aria-label="t('Eliminar {name}', { name: d.name })" />
          <template #content>
            <div class="max-w-64 space-y-2 p-3">
              <p class="text-sm">
                {{ t('¿Eliminar «{name}»? El Asistente dejará de consultarlo.', { name: d.name }) }}
              </p>
              <UButton :label="t('Eliminar')" color="error" size="sm" block @click="remove(d)" />
            </div>
          </template>
        </UPopover>
      </li>
    </ul>
  </UCard>
</template>
