<script setup lang="ts">
// An Enable Banking application's id and private key (/setup for the server, Cuenta for one person's own). The key
// goes to this server once and is stored sealed; it's never sent back, so a stored one shows as "Guardada".
defineProps<{ hasKey?: boolean }>()
const { t } = useI18n()
const appId = defineModel<string>('appId', { required: true })
const key = defineModel<string>('pem', { required: true })
const callback = `${useRequestURL().origin}/banking/callback`
const pick = async (e: Event) => {
  const file = (e.target as HTMLInputElement).files?.[0]
  if (file) key.value = (await file.text()).trim()
}
</script>

<template>
  <div class="space-y-4">
    <UFormField label="Application ID" name="banking.appId" :help="t('En enablebanking.com › Control panel › Applications.')">
      <UInput v-model="appId" autocomplete="off" placeholder="aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee" class="w-full font-mono" />
    </UFormField>
    <UFormField v-if="appId" :label="t('Clave privada')" name="banking.key" :help="hasKey ? t('Guardada: déjala vacía para mantenerla.') : t('El archivo .pem que descargaste al crear la aplicación.')">
      <UTextarea v-model="key" :rows="3" autoresize :maxrows="6" autocomplete="off" spellcheck="false" placeholder="-----BEGIN PRIVATE KEY-----" class="w-full font-mono text-xs" />
      <label class="mt-2 inline-flex cursor-pointer items-center gap-1.5 text-sm text-primary">
        <UIcon name="i-lucide-file-key" class="size-4" aria-hidden="true" />
        {{ t('Cargar archivo .pem') }}
        <input type="file" accept=".pem,.key,text/plain" class="sr-only" @change="pick">
      </label>
    </UFormField>
    <p class="text-xs text-muted">
      {{ t('En la aplicación, añade esta URL de redirección:') }}
      <code class="select-all break-all text-highlighted">{{ callback }}</code>
    </p>
  </div>
</template>
