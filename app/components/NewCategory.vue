<script setup lang="ts">
// «Nueva categoría…»: a name and an icon for one of the user's own categories; `created` gets its id.
const open = defineModel<boolean>('open', { default: false })
const emit = defineEmits<{ created: [id: string] }>()
const { t } = useI18n()
const toast = useToast()
const { create } = useCategories()

const ICONS = ['i-lucide-tag', 'i-lucide-paw-print', 'i-lucide-baby', 'i-lucide-graduation-cap', 'i-lucide-gift', 'i-lucide-dumbbell', 'i-lucide-shirt', 'i-lucide-book-open', 'i-lucide-gamepad-2', 'i-lucide-music', 'i-lucide-coffee', 'i-lucide-wrench', 'i-lucide-briefcase', 'i-lucide-heart', 'i-lucide-smartphone', 'i-lucide-scissors', 'i-lucide-fuel', 'i-lucide-hand-heart']
const form = reactive({ label: '', icon: ICONS[0]! })
watch(open, (v) => { if (v) Object.assign(form, { label: '', icon: ICONS[0] }) })
const busy = ref(false)
async function save() {
  const name = form.label.trim()
  if (!name || busy.value) return
  busy.value = true
  try {
    const c = await create(name, form.icon)
    if (!c) throw new Error(t('No se pudo crear la categoría'))
    open.value = false
    emit('created', c.id)
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    busy.value = false
  }
}
</script>

<template>
  <AppSheet v-model:open="open" :title="t('Nueva categoría')" width="sm:max-w-md">
    <template #body>
      <form class="space-y-4" @submit.prevent="save">
        <UFormField :label="t('Nombre')" required>
          <UInput v-model="form.label" maxlength="40" autofocus :placeholder="t('Mascotas')" class="w-full" />
        </UFormField>
        <UFormField :label="t('Icono')">
          <div class="grid grid-cols-6 gap-1.5" role="radiogroup" :aria-label="t('Icono')">
            <UButton
              v-for="i in ICONS"
              :key="i"
              :icon="i"
              role="radio"
              :aria-checked="form.icon === i"
              :aria-label="i.slice(9)"
              color="neutral"
              :variant="form.icon === i ? 'soft' : 'ghost'"
              class="justify-center"
              :class="{ 'ring ring-primary': form.icon === i }"
              @click="form.icon = i"
            />
          </div>
        </UFormField>
      </form>
    </template>
    <template #footer>
      <UButton :label="t('Cancelar')" color="neutral" variant="ghost" @click="open = false" />
      <UButton :label="t('Crear')" icon="i-lucide-plus" :loading="busy" :disabled="!form.label.trim()" @click="save" />
    </template>
  </AppSheet>
</template>
