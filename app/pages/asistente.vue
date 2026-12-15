<script setup lang="ts">
useHead({ title: 'Asistente · financeBites' })
const { data } = usePayslips()
const models = useModels()
const { lite } = useRuntimeConfig().public
const chatgpt = lite && readAi().provider === 'chatgpt'
const model = ref<string>()
watchEffect(() => { model.value ??= models.value[0] })

type Msg = { id: string, role: 'user' | 'assistant', parts: { type: 'text', text: string }[] }
const msg = (role: Msg['role'], text: string, id: string = crypto.randomUUID()): Msg => ({ id, role, parts: [{ type: 'text', text }] })
const messages = useState<Msg[]>('chat', () => [])
const input = ref('')
// Lite: the payslips and the user's AI go along with each question; the server keeps neither.
const { text, streaming, error, send, stop } = useLlmStream(lite ? '/api/lite/ask' : '/api/ask', lite ? aiHeaders : undefined)
const status = computed(() => error.value ? 'error' : streaming.value ? (text.value ? 'streaming' : 'submitted') : 'ready')
const shown = computed(() => streaming.value && text.value ? [...messages.value, msg('assistant', text.value, 'live')] : messages.value)

async function ask(q = input.value) {
  if (!q.trim() || streaming.value) return
  messages.value.push(msg('user', q.trim()))
  input.value = ''
  const answer = await send({ messages: messages.value.map(m => ({ role: m.role, content: m.parts[0]!.text })), model: model.value, payslips: lite ? data.value : undefined })
  if (answer) messages.value.push(msg('assistant', answer))
}
function reload() {
  if (messages.value.at(-1)?.role === 'assistant') messages.value.pop()
  const last = messages.value.pop()
  if (last) ask(last.parts[0]!.text)
}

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
        <UButton v-if="messages.length" icon="i-lucide-square-pen" label="Nueva" color="neutral" variant="ghost" @click="messages = []" />
        <USelect v-model="model" :items="models" icon="i-lucide-cpu" aria-label="Modelo" class="w-48 max-sm:hidden" />
      </AppNavbar>
    </template>

    <template #body>
      <UContainer class="max-w-3xl">
        <NoData v-if="!data.length" />
        <UEmpty
          v-else-if="!messages.length"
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
