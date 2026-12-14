<script setup lang="ts">
// Reference page for the streaming LiteLLM endpoint (server/api/llm/chat.post.ts).
definePageMeta({ middleware: 'auth' })
const { data: features } = useFetch<Record<string, any>>('/api/features', { key: 'features' })
const { text, streaming, error, send, stop } = useLlmStream()

type Turn = { role: 'user' | 'assistant', content: string }
const turns = ref<Turn[]>([])
const input = ref('')

async function ask() {
  const prompt = input.value.trim()
  if (!prompt || streaming.value) return
  input.value = ''
  turns.value.push({ role: 'user', content: prompt })
  const answer = await send({ messages: turns.value })
  if (answer) turns.value.push({ role: 'assistant', content: answer })
}
</script>

<template>
  <div class="max-w-2xl mx-auto space-y-4">
    <UAlert v-if="features && !features.litellm" color="warning" variant="subtle" title="LiteLLM is not configured" description="Run `bun startbites add litellm` (or set LITELLM_API_BASE_URL)." />
    <div class="space-y-3">
      <div v-for="(turn, i) in turns" :key="i" :class="turn.role === 'user' ? 'text-right' : ''">
        <span class="inline-block rounded-lg px-3 py-2 whitespace-pre-wrap text-left" :class="turn.role === 'user' ? 'bg-primary text-inverted' : 'bg-elevated'">{{ turn.content }}</span>
      </div>
      <div v-if="streaming">
        <span class="inline-block rounded-lg px-3 py-2 whitespace-pre-wrap bg-elevated">{{ text || '…' }}</span>
      </div>
      <UAlert v-if="error" color="error" variant="subtle" :title="error" />
    </div>
    <form class="flex gap-2" @submit.prevent="ask">
      <UInput v-model="input" placeholder="Ask something" class="flex-1" :disabled="streaming" />
      <UButton v-if="streaming" color="neutral" variant="outline" @click="stop()">Stop</UButton>
      <UButton v-else type="submit">Send</UButton>
    </form>
  </div>
</template>
