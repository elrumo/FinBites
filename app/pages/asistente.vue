<script setup lang="ts">
import type { Attachment, Chat, Turn } from '~/composables/useChats'
import type { Step } from '~/composables/useLlmStream'

const { t, period } = useI18n()
useHead({ title: `${t('Asistente')} · FinBites` })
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
// Attached files (UChatPrompt: the paperclip, dropped on the prompt, or pasted), read when the question is sent.
const files = ref<File[]>([])
const reading = ref(false)
const prompt = useTemplateRef('prompt')
// Lite: the payslips, renta profiles, memories and the user's AI go along with each question; the server keeps none of
// them. What the assistant saves (guardar_renta, guardar_memoria) comes back as `renta` and `memories` events (lite: stored here).
const renta = useRenta()
const memory = useMemories()
const { text, streaming, error, steps, send, stop } = useLlmStream(lite ? '/api/lite/ask' : '/api/ask', lite ? aiHeaders : undefined, {
  renta: p => renta.keep(cleanProfile(p)),
  memories: ms => memory.keep(cleanMemories(ms))
})
const status = computed(() => error.value ? 'error' : streaming.value || reading.value ? (text.value || steps.value.length ? 'streaming' : 'submitted') : 'ready')
// Shown above each answer (AssistantSteps): the data it was given, its reasoning and its tool calls, with their sources.
// The context is the same for every question: all the payslips, and the company's price when the ticker is set.
const { quote } = useShares()
const context = (): Step => ({
  type: 'context',
  payslips: [...data.value].sort(byPeriod).map(p => ({ id: p.id, label: period(p) + (p.kind && p.kind !== 'Ordinaria' ? ` (${p.kind})` : ''), file: p.fileName || undefined })),
  company: quote.value ? { symbol: quote.value.symbol, name: quote.value.name, price: quote.value.price, currency: quote.value.currency, eur: quote.value.eur, time: quote.value.time } : undefined
})
const liveContext = ref<Step>()
// ponytail: reasoning kept to 4 000 characters in saved conversations (lite's localStorage holds ~5 MB).
const finished = (ss: Step[]): Step[] => ss.map(x => x.type === 'reasoning' ? { ...x, text: x.text.length > 4000 ? `${x.text.slice(0, 4000)}…` : x.text }
  : x.type === 'tool' && x.result === undefined ? { ...x, result: { error: t('Interrumpida') } } : x)
const ui = (m: Turn, id: string) => ({ id, role: m.role, parts: [{ type: 'text' as const, text: m.content }, ...(m.files || []).map(f => ({ type: 'file' as const, filename: f.name, mediaType: f.type, url: f.url ?? '' }))], metadata: { steps: m.steps || [] } })
// The answer being streamed, until it joins the conversation. It takes the id it will have there,
// so it is not re-mounted when it lands and its last words finish fading in.
const live = ref(false)
const shown = computed(() => [
  ...chat.value.messages.map((m, i) => ui(m, String(i))),
  ...live.value && (text.value || steps.value.length)
    ? [ui({ role: 'assistant', content: text.value, steps: [liveContext.value!, ...steps.value] }, String(chat.value.messages.length))]
    : []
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
    c.title ||= (c.messages[0]!.content || c.messages[0]!.files?.[0]?.name || t('Conversación')).slice(0, 80)
    c.id = await chats.save(c)
    if (chat.value === c && route.query.c !== c.id) await router.replace({ query: { c: c.id } })
  }).catch(() => { toast.add({ title: t('No se pudo guardar la conversación'), color: 'error', icon: 'i-lucide-circle-alert' }) })
  return saving
}

/** `attached`: files already read (asking again); else the prompt's, read now. */
async function ask(q = input.value, attached?: Attachment[]) {
  if ((!q.trim() && !(attached || files.value).length) || streaming.value || reading.value) return
  let read = attached
  if (!read) {
    reading.value = true
    try {
      read = await Promise.all(files.value.map(readAttachment))
    } catch (e: any) { // the files stay, so the one that failed can be removed
      toast.add({ title: e?.message || t('No se pudo leer un archivo'), color: 'error', icon: 'i-lucide-circle-alert' })
      return
    } finally {
      reading.value = false
    }
    files.value = []
  }
  const c = chat.value // the answer goes to this one, even if another is opened meanwhile
  c.messages.push({ role: 'user', content: q.trim(), ...(read.length && { files: read }) })
  input.value = ''
  liveContext.value = context()
  live.value = true
  // Older questions' attachments go by name only (shared/utils/chat.ts): the model was given them already.
  const answer = await send({ messages: recentFiles(c.messages.map(({ role, content, files }) => ({ role, content, files }))), model: model.value, payslips: lite ? data.value : undefined, renta: lite ? renta.profiles.value : undefined, memories: lite ? memory.memories.value : undefined })
  live.value = false // in the same tick as the push below
  if (!answer) return
  c.messages.push({ role: 'assistant', content: answer, steps: [liveContext.value, ...finished(steps.value)] })
  await persist(c)
}
function reload() {
  const ms = chat.value.messages
  if (ms.at(-1)?.role === 'assistant') ms.pop()
  const last = ms.pop()
  if (last) ask(last.content, last.files ?? [])
}

await open(String(route.query.c || '')) // on the server too, so the page renders the conversation
watch(() => route.query.c, c => open(String(c || '')))
// A question asked elsewhere (Inicio's «Pregunta a FinBites»): ?q=, asked in a new conversation.
onMounted(() => {
  const q = route.query.q
  if (typeof q !== 'string' || !q.trim() || route.query.c) return
  router.replace({ query: {} })
  ask(q)
})

const now = new Date()
const SUGGESTIONS = [
  { icon: 'i-lucide-landmark', text: t('Ayúdame a preparar mi renta {year}: ¿qué deducciones o ingresos me faltan?', { year: now.getMonth() < 6 ? now.getFullYear() - 1 : now.getFullYear() }) },
  { icon: 'i-lucide-trophy', text: t('¿Cuánto he cobrado en incentivos cada año?') },
  { icon: 'i-lucide-chart-column', text: t('Compara mi líquido medio mensual entre años') },
  { icon: 'i-lucide-percent', text: t('¿Qué mes tuvo la retención de IRPF más alta y por qué?') },
  { icon: 'i-lucide-chart-candlestick', text: t('¿Cuánto valen hoy mis acciones ESPP y RSU?') }
]

// Larger screens: the conversations in a panel beside the open one, which hides (a cookie, so the server renders it as left).
const chatList = useCookie<boolean>('chat-list', { default: () => true, maxAge: 60 * 60 * 24 * 365 })
// Phones: the conversation list and the model picker live in a sheet. Deleting asks with a second tap.
const history = ref(false)
const deleting = ref<string>()
watch(() => route.query.c, () => { history.value = false })
async function removeChat(id: string) {
  try {
    await chats.remove(id)
    deleting.value = undefined
    if (route.query.c === id) await fresh()
  } catch {
    toast.add({ title: t('No se pudo eliminar la conversación'), color: 'error', icon: 'i-lucide-circle-alert' })
  }
}
</script>

<template>
  <UDashboardPanel v-if="chatList" id="chats" resizable :min-size="12" :default-size="16" :max-size="24" class="max-lg:hidden" :ui="{ body: 'gap-0 p-2 sm:p-2 lg:p-2' }">
    <template #header>
      <UDashboardNavbar :title="t('Conversaciones')" :toggle="false" :ui="{ root: 'lg:px-4' }">
        <template #right>
          <UTooltip :text="t('Nueva conversación')">
            <UButton icon="i-lucide-square-pen" color="neutral" variant="ghost" class="hit" :aria-label="t('Nueva conversación')" @click="fresh" />
          </UTooltip>
          <UTooltip :text="t('Ocultar conversaciones')">
            <UButton icon="i-lucide-panel-left-close" color="neutral" variant="ghost" class="hit" :aria-label="t('Ocultar conversaciones')" @click="chatList = false" />
          </UTooltip>
        </template>
      </UDashboardNavbar>
    </template>
    <template #body>
      <ChatList />
    </template>
  </UDashboardPanel>

  <UDashboardPanel id="assistant" :ui="{ body: 'max-lg:pb-6' }">
    <template #header>
      <AppNavbar section="ia" :title="t('Asistente')" :description="t('Pregunta en tus palabras: conoce tu sueldo, tu renta y la normativa')" :years="false">
        <template #leading>
          <UTooltip v-if="!chatList" :text="t('Mostrar conversaciones')">
            <UButton icon="i-lucide-messages-square" color="neutral" variant="ghost" class="hit max-lg:hidden" :aria-label="t('Mostrar conversaciones')" @click="chatList = true" />
          </UTooltip>
        </template>
        <UButton icon="i-lucide-history" color="neutral" variant="ghost" class="hit lg:hidden" :aria-label="t('Conversaciones y modelo')" @click="history = true" />
        <UButton v-if="chat.messages.length" icon="i-lucide-square-pen" :label="t('Nueva')" color="neutral" variant="ghost" class="hit" :class="{ 'lg:hidden': chatList }" :ui="{ label: 'max-sm:sr-only' }" @click="fresh" />
        <ModelSelect v-model="model" class="w-48 max-lg:hidden" />
      </AppNavbar>
    </template>

    <template #body>
      <UContainer class="max-w-3xl px-0 sm:px-0 lg:px-0">
        <NoData v-if="!data.length" />
        <div v-else-if="!chat.messages.length" class="flex flex-col items-center py-6 text-center sm:py-12">
          <span class="grid size-14 place-items-center rounded-2xl bg-primary/10 text-primary ring ring-primary/15" aria-hidden="true">
            <UIcon name="i-lucide-sparkles" class="size-6" />
          </span>
          <h2 class="display mt-5 text-2xl text-highlighted sm:text-3xl">
            {{ t('¿Qué quieres saber de tu dinero?') }}
          </h2>
          <p class="mt-2 max-w-md text-sm text-muted">
            <I18nText k="Conozco tus {n} nóminas, concepto a concepto, recuerdo lo que me cuentas ({memory}) y consulto cotizaciones y tipos de cambio en tiempo real. Prueba con una de estas:" :n="data.length">
              <template #memory><ULink to="/#memoria" class="underline">{{ t('tu memoria') }}</ULink></template>
            </I18nText>
          </p>
          <ul class="mt-6 grid w-full gap-2 text-left sm:grid-cols-2">
            <li v-for="(s, i) in SUGGESTIONS" :key="s.text" class="rise" :class="{ 'sm:col-span-2': i === 0 }" :style="{ '--i': i }">
              <button type="button" class="surface pressable flex h-full w-full items-start gap-3 px-4 py-3.5 text-start text-sm text-default hover:bg-elevated/40 focus-visible:outline-2 focus-visible:outline-primary" @click="ask(s.text)">
                <UIcon :name="s.icon" class="mt-0.5 size-4 shrink-0 text-primary" aria-hidden="true" />
                <span>{{ s.text }}</span>
              </button>
            </li>
          </ul>
        </div>
        <UChatMessages v-else :messages="shown" :status="status" should-auto-scroll :assistant="{ side: 'left', variant: 'naked' }" :user="{ color: 'primary', variant: 'solid' }" :ui="{ indicator: '*:bg-(--ui-text-muted)' }">
          <template #content="{ message, streaming: live }">
            <AssistantSteps v-if="message.role === 'assistant'" :steps="(message.metadata as any)?.steps || []" :thinking="live && !(message.parts[0] as any).text" />
            <AiMarkdown v-if="message.role === 'assistant'" :value="(message.parts[0] as any).text" :streaming="live" class="private *:first:mt-0 *:last:mb-0" />
            <p v-else-if="(message.parts[0] as any).text" class="private whitespace-pre-wrap">
              {{ (message.parts[0] as any).text }}
            </p>
          </template>
          <template #files="{ parts }">
            <UChatAttachment v-for="(p, i) in parts" :key="i" :name="p.filename" :type="p.mediaType" :url="p.url || undefined" class="private" />
          </template>
        </UChatMessages>
      </UContainer>

      <AppSheet v-model:open="history" :title="t('Conversaciones')">
        <template #body>
          <UFormField :label="t('Modelo')" class="mb-5">
            <ModelSelect v-model="model" class="w-full" />
          </UFormField>
          <UButton icon="i-lucide-square-pen" :label="t('Nueva conversación')" color="neutral" variant="soft" block class="mb-3" @click="fresh(); history = false" />
          <ul v-if="chats.list.value.length" class="divide-y divide-default" :aria-label="t('Conversaciones')">
            <li v-for="c in chats.list.value" :key="c.id" class="flex items-center gap-1">
              <template v-if="deleting === c.id">
                <span class="min-w-0 flex-1 truncate py-3 text-sm text-muted"><I18nText k="¿Eliminar «{title}»?"><template #title><span class="private">{{ c.title }}</span></template></I18nText></span>
                <UButton :label="t('Cancelar')" color="neutral" variant="ghost" size="sm" @click="deleting = undefined" />
                <UButton :label="t('Eliminar')" color="error" size="sm" @click="removeChat(c.id)" />
              </template>
              <template v-else>
                <NuxtLink :to="{ path: '/asistente', query: { c: c.id } }" class="pressable flex min-w-0 flex-1 items-center gap-3 py-3 text-sm" :class="route.query.c === c.id ? 'font-semibold text-primary' : 'text-default'">
                  <UIcon name="i-lucide-message-circle" class="size-4 shrink-0 text-muted" aria-hidden="true" />
                  <span class="private truncate">{{ c.title }}</span>
                </NuxtLink>
                <UButton icon="i-lucide-trash-2" color="neutral" variant="ghost" class="hit" :aria-label="t('Eliminar «{title}»', { title: c.title })" @click="deleting = c.id" />
              </template>
            </li>
          </ul>
          <p v-else class="py-6 text-center text-sm text-muted">
            {{ t('Aún no tienes conversaciones guardadas.') }}
          </p>
        </template>
      </AppSheet>
    </template>

    <template #footer>
      <UContainer class="max-w-3xl pb-4 max-lg:pb-[calc(var(--tabbar)+0.75rem)]">
        <UChatPrompt ref="prompt" v-model="input" v-model:files="files" :accept="ATTACHABLE" :error="error ? new Error(error) : undefined" :placeholder="t('Pregunta sobre tus nóminas, acciones o divisas…')" :disabled="!data.length" class="shadow-(--app-raised-shadow)" style="view-transition-name: ask; view-transition-class: card" @submit="ask()">
          <UTooltip :text="t('Adjuntar imágenes, PDF o archivos de texto')">
            <UButton icon="i-lucide-paperclip" color="neutral" variant="ghost" :aria-label="t('Adjuntar archivos')" :disabled="!data.length" @click="prompt?.open()" />
          </UTooltip>
          <UChatPromptSubmit :status="status" @stop="stop" @reload="reload" />
        </UChatPrompt>
        <p v-if="chatgpt" class="mt-2 text-xs text-muted">
          {{ t('Usando tu plan de ChatGPT') }} · <ULink to="https://chatgpt.com/settings/usage" target="_blank" class="underline">
            {{ t('Gestionar uso') }}
          </ULink>
        </p>
      </UContainer>
    </template>
  </UDashboardPanel>
</template>
