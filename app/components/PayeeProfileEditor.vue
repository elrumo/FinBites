<script setup lang="ts">
import { cleanDomain, logoUrl } from '../../shared/utils/profiles'

// A payee's name, whether it's a business (its website, for its logo) or a person (a contact the iPhone or Mac app
// linked), its own categories (and whether its movements, past and to come, get them), and going back to what the bank
// writes. PUT /api/profiles. `usual`: the category its movements have, shown when it has none of its own.
const props = defineProps<{ payeeKey: string, bank: string, usual?: string }>()
const open = defineModel<boolean>('open', { default: false })
const emit = defineEmits<{ saved: [] }>()
const { t } = useI18n()
const toast = useToast()
const { data, of, edit } = useProfiles()
const { items: categoryItems, all: allCategories } = useCategories()
const p = computed(() => of(props.payeeKey))

// Categories: '-' is none (then no secondary ones, and nothing goes to its movements).
const form = reactive({ name: '', person: false, domain: '', unlink: false, category: '-', subcategories: [] as string[], applyAll: false })
watch(open, (v) => {
  const [category = props.usual || '-', ...subcategories] = p.value?.categories ?? []
  if (v) Object.assign(form, { name: p.value?.name || props.bank, person: p.value?.kind === 'person', domain: p.value?.domain || '', unlink: false, category, subcategories, applyAll: !!p.value?.applyAll })
}, { immediate: true })
const secondaryItems = computed(() => allCategories.value.filter(c => c.id !== form.category).map(c => ({ value: c.id, label: c.label, icon: c.icon })))
const preview = computed(() => {
  const d = cleanDomain(form.domain)
  return d && data.value.logoKey ? logoUrl(d, data.value.logoKey) : ''
})
// logo.dev has no logo for it (or the key is wrong): the shop icon instead of a broken picture.
const broken = ref(false)
watch(preview, () => { broken.value = false })

// logo.dev's businesses by that name; the server's AI marks the one this payee is (`pick`) when it's fairly sure, and
// that fills in the website. A business without one gets it as the sheet opens.
const results = ref<{ name: string, domain: string, logo?: string, pick?: boolean }[]>([])
const searching = ref(false)
async function search() {
  searching.value = true
  try {
    results.value = await $fetch('/api/profiles/search', { query: { q: form.name, key: props.payeeKey } })
    const pick = results.value.find(r => r.pick)
    if (pick) form.domain = pick.domain
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    searching.value = false
  }
}
watch(open, (v) => {
  if (v && !form.person && !form.domain && data.value.search && form.name.trim().length >= 2) search()
}, { immediate: true })

const busy = ref(false)
async function run(f: () => Promise<number | undefined>) {
  busy.value = true
  try {
    const filed = await f()
    if (filed) toast.add({ title: t('{n} movimientos actualizados', { n: filed }), color: 'success', icon: 'i-lucide-check' })
    open.value = false
    emit('saved')
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    busy.value = false
  }
}
const save = () => run(() => edit(props.payeeKey, {
  name: form.name.trim(),
  kind: form.person ? 'person' : 'business',
  domain: form.person ? null : cleanDomain(form.domain) ?? null,
  ...(form.unlink || !form.person ? { contact: null } : {}),
  // Its movements' category, left as it was, isn't the user's choice: it isn't saved.
  categories: form.category === '-' || (!p.value?.categories && form.category === props.usual && !form.subcategories.length && !form.applyAll)
    ? null
    : [form.category, ...form.subcategories.filter(s => s !== form.category)],
  applyAll: form.category !== '-' && form.applyAll
}))
const reset = () => run(() => edit(props.payeeKey, { reset: true }))
</script>

<template>
  <AppSheet v-model:open="open" :title="form.person ? t('Persona') : t('Comercio')" :description="t('En el banco: {name}', { name: bank })" width="sm:max-w-md">
    <template #body>
      <form class="space-y-4" @submit.prevent="save">
        <UFormField :label="t('Nombre')" required>
          <UInput v-model="form.name" maxlength="80" class="w-full" />
        </UFormField>
        <UFormField :label="t('Es')">
          <URadioGroup
            v-model="form.person"
            orientation="horizontal"
            :items="[{ value: false, label: t('Un comercio o empresa') }, { value: true, label: t('Una persona') }]"
          />
        </UFormField>

        <template v-if="form.person">
          <div v-if="p?.contact && !form.unlink" class="flex items-center gap-3 rounded-lg bg-elevated/50 p-3">
            <PayeeAvatar :profile="p" icon="i-lucide-user" />
            <span class="min-w-0 flex-1">
              <span class="block truncate text-sm font-medium text-highlighted">{{ p.contact }}</span>
              <span class="block text-xs text-muted">{{ t('Contacto elegido en la app de iPhone o Mac') }}</span>
            </span>
            <UButton :label="t('Quitar')" color="error" variant="ghost" size="sm" @click="form.unlink = true" />
          </div>
          <p v-else class="text-xs text-muted">
            {{ t('Para ponerle la foto de un contacto, elígelo en la app de iPhone o Mac.') }}
          </p>
        </template>

        <UFormField v-else :label="t('Su web')" :help="data.logoKey ? undefined : t('Los logos necesitan una clave de logo.dev en tu servidor.')">
          <div class="flex items-center gap-3">
            <span class="grid size-9 shrink-0 place-items-center overflow-hidden rounded-lg bg-white ring ring-default">
              <img v-if="preview && !broken" :src="preview" alt="" class="size-full object-contain p-1" @error="broken = true">
              <UIcon v-else name="i-lucide-store" class="size-4 text-muted" />
            </span>
            <UInput v-model="form.domain" :placeholder="t('p. ej. mercadona.es')" autocapitalize="off" spellcheck="false" class="flex-1" />
          </div>
        </UFormField>
        <div v-if="!form.person && data.search" class="space-y-1">
          <UButton :label="t('Buscar «{name}» en logo.dev', { name: form.name })" icon="i-lucide-search" color="neutral" variant="soft" size="sm" :loading="searching" :disabled="form.name.trim().length < 2" @click="search" />
          <ul v-if="results.length" class="-mx-2">
            <li v-for="r in results" :key="r.domain">
              <button type="button" class="pressable flex w-full items-center gap-3 rounded-lg px-2 py-1.5 text-start hover:bg-elevated/60" :aria-pressed="cleanDomain(form.domain) === r.domain" @click="form.domain = r.domain">
                <span class="grid size-8 shrink-0 place-items-center overflow-hidden rounded-lg bg-white ring ring-default">
                  <img v-if="r.logo" :src="r.logo" alt="" class="size-full object-contain p-1" @error="($event.target as HTMLElement).hidden = true">
                </span>
                <span class="min-w-0 flex-1">
                  <span class="block truncate text-sm text-highlighted">{{ r.name }}</span>
                  <span class="block truncate text-xs text-muted">{{ r.domain }}</span>
                </span>
                <UBadge v-if="r.pick" :label="t('IA')" icon="i-lucide-sparkles" variant="soft" size="sm" />
                <UIcon v-if="cleanDomain(form.domain) === r.domain" name="i-lucide-check" class="size-4 text-primary" />
              </button>
            </li>
          </ul>
        </div>

        <USeparator />
        <UFormField :label="t('Categoría')">
          <USelect v-model="form.category" :items="categoryItems" class="w-full" />
        </UFormField>
        <template v-if="form.category !== '-'">
          <UFormField :label="t('Categorías secundarias')" :hint="t('Además de la principal')">
            <USelectMenu v-model="form.subcategories" :items="secondaryItems" value-key="value" multiple :placeholder="t('Ninguna')" class="w-full" />
          </UFormField>
          <USwitch v-model="form.applyAll" :label="t('Aplicar a todos sus movimientos')" :description="t('Los de antes y los que lleguen. Los que ya tienen categoría la conservan y suman estas como secundarias.')" />
        </template>
      </form>
    </template>
    <template #footer>
      <UButton v-if="p" :label="t('Volver a lo que pone el banco')" color="error" variant="ghost" :disabled="busy" class="me-auto" @click="reset" />
      <UButton :label="t('Cancelar')" color="neutral" variant="ghost" @click="open = false" />
      <UButton :label="t('Guardar')" :loading="busy" :disabled="!form.name.trim()" @click="save" />
    </template>
  </AppSheet>
</template>
