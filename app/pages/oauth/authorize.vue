<script setup lang="ts">
// The OAuth consent page (server/utils/oauth.ts): an MCP client (Claude Code, Claude) sends the person here to let it
// read their data. Signed out, the auth middleware asks to sign in first and comes back here.
definePageMeta({ layout: 'auth' })
const { t } = useI18n()
useHead({ title: `${t('Conectar con FinBites')} · FinBites` })
const { user } = useAuth()
const query = useRoute().query
const local = String(query.redirect_uri || '').startsWith('http:')
const error = ref('')
const loading = ref(false)

async function answer(deny: boolean) {
  loading.value = true
  error.value = ''
  try {
    const { redirect } = await $fetch<{ redirect: string }>('/api/oauth/authorize', {
      method: 'POST',
      body: { redirect_uri: query.redirect_uri, state: query.state, code_challenge: query.code_challenge, code_challenge_method: query.code_challenge_method, deny }
    })
    window.location.href = redirect
  } catch (e: any) {
    error.value = e?.data?.error_description || errorMessage(e)
    loading.value = false
  }
}
</script>

<template>
  <div class="space-y-5 text-center">
    <UIcon name="i-lucide-plug" class="size-8 text-primary" aria-hidden="true" />
    <h1 class="text-lg font-semibold text-balance">
      {{ local ? t('Una app de este ordenador, como Claude Code, quiere leer tus datos de FinBites') : t('Claude quiere leer tus datos de FinBites') }}
    </h1>
    <p class="text-sm text-muted text-pretty">
      {{ t('Verá las cuentas, movimientos, análisis, pagos periódicos, inversiones, nóminas y renta de {email}, sin poder cambiar nada.', { email: user?.email || '' }) }}
    </p>
    <UAlert v-if="error" color="error" variant="subtle" icon="i-lucide-circle-alert" :title="error" />
    <div class="flex gap-2">
      <UButton block color="neutral" variant="subtle" :disabled="loading" :label="t('Cancelar')" @click="answer(true)" />
      <UButton block :loading="loading" :label="t('Permitir')" @click="answer(false)" />
    </div>
  </div>
</template>
