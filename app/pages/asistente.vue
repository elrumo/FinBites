<script setup lang="ts">
import type { Chat, Turn } from '~/composables/useChats'

useHead({ title: 'Asistente · financeBites' })
const { data } = usePayslips()
const models = useModels()
const { lite } = useRuntimeConfig().public
const chatgpt = lite && readAi().provider === 'chatgpt'
const model = ref<string>()
watchEffect(() => { model.value ??= models.value[0] })

// The open conversation: ?c=<id>, none = a new one. Saved after each answer (useChats: Parse, or lite's localStorage).
const route = useRoute()
const router = useRouter()
const toast = useToast()
const chats = useChats()
const blank = (): Chat => ({ id: '', title: '', messages: [] })
const chat = useState<Chat>('chat', blank)
const input = ref('')
// Lite: the payslips and the user's AI go along with each question; the server keeps neither.
const { text, streaming, error, send, stop } = useLlmStream(lite ? '/api/lite/ask' : '/api/ask', lite ? aiHeaders : undefined)
const status = computed(() => error.value ? 'error' : streaming.value ? (text.value ? 'streaming' : 'submitted') : 'ready')
const ui = (m: Turn, id: string) => ({ id, role: m.role, parts: [{ type: 'text' as const, text: m.content }] })
const shown = computed(() => [
  ...chat.value.messages.map((m, i) => ui(m, String(i))),
  ...streaming.value && text.value ? [ui({ role: 'assistant', content: text.value }, 'live')] : []
])

async function open(id = '') {
  if (id === chat.value.id) return
  stop()
  const found = id ? await chats.get(id) : null
  if (id === String(route.query.c || '')) chat.value = found || blank() // not if another was clicked meanwhile
}
function fresh() {
  stop()
  chat.value = blank()
  return navigateTo('/asistente')
}

// One save at a time, so a new conversation is created once even when the next answer lands first.
let saving = Promise.resolve()
function persist(c: Chat) {
  saving = saving.then(async () => {
    c.title ||= c.messages[0]!.content.slice(0, 80)
    c.id = await chats.save(c)
    if (chat.value === c && route.query.c !== c.id) await router.replace({ query: { c: c.id } })
  }).catch(() => { toast.add({ title: 'No se pudo guardar la conversación', color: 'error', icon: 'i-lucide-circle-alert' }) })
  return saving
}

async function ask(q = input.value) {
  if (!q.trim() || streaming.value) return
  const c = chat.value // the answer goes to this one, even if another is opened meanwhile
  c.messages.push({ role: 'user', content: q.trim() })
  input.value = ''
  const answer = await send({ messages: c.messages, model: model.value, payslips: lite ? data.value : undefined })
  if (!answer) return
  c.messages.push({ role: 'assistant', content: answer })
  await persist(c)
}
function reload() {
  const ms = chat.value.messages
  if (ms.at(-1)?.role === 'assistant') ms.pop()
  const last = ms.pop()
  if (last) ask(last.content)
}

await open(String(route.query.c || '')) // on the server too, so the page renders the conversation
watch(() => route.query.c, c => open(String(c || '')))

const SUGGESTIONS = [
  '¿Cuánto he cobrado en incentivos cada año?',
  'Compara mi líquido medio mensual entre años',
  '¿Qué mes tuvo la retención de IRPF más alta y por qué?',
  '¿Cuánto he aportado a acciones ESPP en total?'
]
</script>

<template>
  <UDashboardPanel id="assistant">
    <template #header>
      <AppNavbar title="Asistente" :years="false">
        <UButton v-if="chat.messages.length" icon="i-lucide-square-pen" label="Nueva" color="neutral" variant="ghost" @click="fresh" />
        <USelect v-model="model" :items="models" icon="i-lucide-cpu" aria-label="Modelo" class="w-48 max-sm:hidden" />
      </AppNavbar>
    </template>

    <template #body>
      <UContainer class="max-w-3xl">
        <NoData v-if="!data.length" />
        <UEmpty
          v-else-if="!chat.messages.length"
          icon="i-lucide-sparkles"
          title="Pregunta lo que quieras sobre tus nóminas"
          :description="`Conozco tus ${data.length} nóminas, concepto a concepto.`"
          variant="naked"
          class="py-12"
        >
          <template #actions>
            <div class="grid gap-2 sm:grid-cols-2 w-full">
              <UButton v-for="s in SUGGESTIONS" :key="s" :label="s" color="neutral" variant="outline" class="justify-start text-left" @click="ask(s)" />
            </div>
          </template>
        </UEmpty>
        <UChatMessages v-else :messages="shown" :status="status" should-auto-scroll :assistant="{ side: 'left', variant: 'naked' }">
          <template #content="{ message }">
            <Markdown v-if="message.role === 'assistant'" :value="(message.parts[0] as any).text" :streaming="message.id === 'live'" class="private *:first:mt-0 *:last:mb-0" />
            <p v-else class="private whitespace-pre-wrap">{{ (message.parts[0] as any).text }}</p>
          </template>
        </UChatMessages>
      </UContainer>
    </template>

    <template #footer>
      <UContainer class="max-w-3xl pb-4">
        <UChatPrompt v-model="input" :error="error ? new Error(error) : undefined" placeholder="Pregunta sobre tus nóminas…" :disabled="!data.length" @submit="ask()">
          <UChatPromptSubmit :status="status" @stop="stop" @reload="reload" />
        </UChatPrompt>
        <p v-if="chatgpt" class="mt-2 text-xs text-muted">
          Usando tu plan de ChatGPT · <ULink to="https://chatgpt.com/settings/usage" target="_blank" class="underline">Gestionar uso</ULink>
        </p>
      </UContainer>
    </template>
  </UDashboardPanel>
</template>
