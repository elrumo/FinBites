<script setup lang="ts">
definePageMeta({ middleware: 'auth' })
const { user } = useAuth()
const helpbites = useHelpBites()
const { data: config } = useFetch<{ enabled: boolean, widget?: boolean }>('/api/helpbites/config', { key: 'hb-config' })

const body = ref('')
const sent = ref(false)
const error = ref('')
async function sendTicket() {
  error.value = ''
  try {
    await helpbites.ticket({ subject: 'Support request', body: body.value })
    sent.value = true
    body.value = ''
  } catch (e) {
    error.value = errorMessage(e)
  }
}
</script>

<template>
  <div class="max-w-xl mx-auto space-y-6">
    <UCard>
      <template #header><h1 class="font-semibold">Your account</h1></template>
      <dl class="grid grid-cols-[6rem_1fr] gap-y-2 text-sm">
        <dt class="text-muted">Name</dt><dd>{{ user?.name || '—' }}</dd>
        <dt class="text-muted">Email</dt><dd>{{ user?.email }}</dd>
        <dt class="text-muted">Id</dt><dd class="font-mono">{{ user?.objectId }}</dd>
      </dl>
    </UCard>

    <UCard v-if="config?.enabled">
      <template #header><h2 class="font-semibold">Contact support</h2></template>
      <div class="space-y-3">
        <UButton v-if="config.widget" variant="outline" @click="helpbites.open()">Open the chat</UButton>
        <form class="space-y-3" @submit.prevent="sendTicket">
          <UAlert v-if="sent" color="success" variant="subtle" title="Sent. We will get back to you by email." />
          <UAlert v-if="error" color="error" variant="subtle" :title="error" />
          <UTextarea v-model="body" placeholder="Or describe the problem and we will email you" :rows="4" class="w-full" required />
          <UButton type="submit" color="neutral">Send</UButton>
        </form>
      </div>
    </UCard>
  </div>
</template>
