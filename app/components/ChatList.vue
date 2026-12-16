<script setup lang="ts">
import type { ChatSummary } from '~/composables/useChats'

// The assistant's conversations, newest first, for the sidebar. Right-click (long-press on touch) one to delete it;
// a popover next to it asks first.
const { list, remove } = useChats()
const route = useRoute()
const target = ref<ChatSummary>()
const anchor = ref<HTMLElement>()
const deleting = ref(false)
const toast = useToast()
const { t } = useI18n()

async function confirm() {
  const c = target.value!
  deleting.value = true
  try {
    await remove(c.id)
    target.value = undefined
    if (route.query.c === c.id) await navigateTo('/asistente')
  } catch {
    toast.add({ title: t('No se pudo eliminar la conversación'), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    deleting.value = false
  }
}
</script>

<template>
  <nav v-if="list.length" :aria-label="t('Conversaciones')" class="flex flex-col gap-px" @contextmenu="anchor = ($event.target as Element).closest('a') as HTMLElement ?? undefined">
    <p class="px-2.5 pt-5 pb-1 text-[0.6875rem] font-medium uppercase tracking-[0.08em] text-dimmed">
      {{ t('Conversaciones') }}
    </p>
    <!-- Not modal, and no focus back on close: either would pull focus out of the confirm popover just opened, which closes it. -->
    <UContextMenu
      v-for="c in list"
      :key="c.id"
      :items="[{ label: t('Eliminar'), icon: 'i-lucide-trash-2', color: 'error', onSelect: () => { target = c } }]"
      :modal="false"
      :content="{ onCloseAutoFocus: (e: Event) => e.preventDefault() }"
    >
      <UButton
        :to="{ path: '/asistente', query: { c: c.id } }"
        :label="c.title"
        :active="route.query.c === c.id"
        color="neutral"
        variant="ghost"
        active-variant="soft"
        truncate
        :ui="{ label: 'private' }"
        class="w-full"
      />
    </UContextMenu>

    <UPopover :open="!!target" :reference="anchor" :content="{ side: 'right', align: 'start' }" @update:open="(open: boolean) => { if (!open) target = undefined }">
      <template #content>
        <div class="w-64 p-3 space-y-3">
          <p class="text-sm">
            <I18nText k="¿Eliminar «{title}»? No se puede deshacer."><template #title><span class="private font-medium">{{ target?.title }}</span></template></I18nText>
          </p>
          <div class="flex justify-end gap-2">
            <UButton :label="t('Cancelar')" size="sm" color="neutral" variant="ghost" @click="target = undefined" />
            <UButton :label="t('Eliminar')" size="sm" color="error" :loading="deleting" @click="confirm" />
          </div>
        </div>
      </template>
    </UPopover>
  </nav>
</template>
