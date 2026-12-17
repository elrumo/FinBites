<script setup lang="ts">
import type { DropdownMenuItem } from '@nuxt/ui'
import type { Dashboard, Widget } from '#shared/utils/dashboards'

// Tableros: dashboards the AI makes from the payslips and market data. A request makes a whole dashboard, one widget
// or one chart, shown as it streams in; each widget keeps its request, so "Rehacer" makes it again on today's data.
// ?t=<id> is the dashboard shown. Saved after each change (useDashboards: Parse, or lite's localStorage).
const { t } = useI18n()
useHead({ title: `${t('Tableros')} · FinBites` })
const { data } = usePayslips()
const models = useModels()
const { lite } = useRuntimeConfig().public
const model = ref<string>()
watchEffect(() => { model.value ??= models.value[0] })
const toast = useToast()
const route = useRoute()
const { list, save, remove } = useDashboards()

const selected = computed({
  get: () => list.value.find(d => d.id === route.query.t)?.id ?? list.value[0]?.id,
  set: (t?: string) => { navigateTo({ query: { t } }, { replace: true }) }
})
const board = computed(() => list.value.find(d => d.id === selected.value))
const boards = computed(() => list.value.map(d => ({ label: d.title, value: d.id })))
const find = (id?: string) => list.value.find(d => d.id === id)

// One save at a time, so a new dashboard is created once.
let saving: Promise<string> = Promise.resolve('')
function persist(d: Dashboard) {
  saving = saving.then(() => save(d)).catch(() => {
    toast.add({ title: t('No se pudo guardar el tablero'), color: 'error', icon: 'i-lucide-circle-alert' })
    return ''
  })
  return saving
}
const NEW = t('Nuevo tablero')
async function create(d: Omit<Dashboard, 'id'>) {
  const id = await persist({ id: '', ...d })
  if (id) await navigateTo({ query: { t: id } }, { replace: true }) // `selected`, awaited: make() waits for it
}

type Kind = 'dashboard' | 'widget' | 'chart'
const KINDS = [
  { label: t('Tablero'), value: 'dashboard', icon: 'i-lucide-layout-dashboard' },
  { label: t('Widget'), value: 'widget', icon: 'i-lucide-square-plus' },
  { label: t('Gráfico'), value: 'chart', icon: 'i-lucide-chart-column' }
]
const PLACEHOLDERS: Record<Kind, string> = {
  dashboard: t('Describe el tablero: «mi sueldo e impuestos año a año»…'),
  widget: t('Añade un widget: «un simulador de subida de sueldo»…'),
  chart: t('Añade un gráfico: «el líquido de cada mes»…')
}
const ASK: Record<Kind, (q: string) => string> = {
  dashboard: q => q,
  widget: q => q,
  chart: q => `Solo un gráfico (un bloque chart, o un componente vue si no basta): ${q}`
}
const kind = ref<Kind>('dashboard')
watch(() => board.value?.id, () => { kind.value = board.value?.widgets.length ? 'widget' : 'dashboard' }, { immediate: true })
const input = ref('')

// Lite: the payslips, memories and the user's AI go along with each request; the server keeps none of them.
const memory = useMemories()
const { text, streaming, error, tool, send, stop } = useLlmStream(lite ? '/api/lite/ask' : '/api/ask', lite ? aiHeaders : undefined, { memories: ms => memory.keep(cleanMemories(ms)) })
const status = computed(() => error.value ? 'error' : streaming.value ? (text.value ? 'streaming' : 'submitted') : 'ready')
// What is being made: from the prompt, into a dashboard (`into`; none = a new one), or a widget again (`redo`).
// Its widgets take their ids from `id` while they stream and when they're saved, so each keeps its card (see make()).
const making = ref<{ kind: Kind, q: string, into?: string, redo?: Widget, id: string }>()
const withIds = (ws: Widget[], id: string) => ws.map((w, i) => ({ ...w, id: id + i }))
const streamed = computed(() => making.value ? withIds(toWidgets(text.value, ''), making.value.id) : [])
// A whole dashboard over one that has widgets makes a new one: it streams in on its own.
const apart = computed(() => making.value?.kind === 'dashboard' && !making.value.into)
const preview = computed(() => making.value && !making.value.redo && (apart.value || making.value.into === board.value?.id) ? streamed.value : [])
const shown = computed(() => apart.value ? [] : board.value?.widgets ?? [])
// One list, so a streamed card and its saved widget are the same keyed card. `writing`: the one streaming now.
const cards = computed(() => [...shown.value, ...preview.value])
const writing = computed(() => streaming.value && (making.value?.redo?.id ?? preview.value.at(-1)?.id))
let cancelled = false
let last: [Kind, string, Widget?] | undefined // for Reintentar
function cancel() {
  cancelled = true
  stop()
}

async function make(k: Kind, q: string, redo?: Widget) {
  if (!q.trim() || streaming.value) return
  q = q.trim()
  last = [k, q, redo]
  const d = board.value
  const content = redo ? redo.prompt : ASK[k](q)
  making.value = { kind: k, q, redo, into: k === 'dashboard' && d?.widgets.length ? undefined : d?.id, id: newId() }
  if (!redo) input.value = ''
  cancelled = false
  const answer = await send({ messages: [{ role: 'user', content }], model: model.value, payslips: lite ? data.value : undefined, memories: lite ? memory.memories.value : undefined, mode: k === 'dashboard' ? 'dashboard' : 'widget' })
  const { into, id } = making.value!
  let target: Dashboard | undefined
  // The streamed cards stay up until their widgets are on the dashboard (a new one: saved and open), then give way
  // to them in the same tick, under the same ids: each card is kept, not re-mounted, so its last words finish fading in.
  try {
    if (cancelled || !answer) return
    const made = withIds(toWidgets(answer, content), id)
    if (!made.length) return toast.add({ title: t('La IA no devolvió ningún widget'), description: t('Prueba a pedirlo de otra forma.'), color: 'warning', icon: 'i-lucide-circle-alert' })

    // The dashboard it was asked for, even if another is open now.
    target = find(redo ? d?.id : into)
    if (redo) {
      const w = target?.widgets.find(x => x.id === redo.id)
      if (!w) return
      Object.assign(w, { title: made[0]!.title, body: made[0]!.body })
    } else if (k === 'dashboard') {
      // Each widget can be made again on its own: it keeps the dashboard's request and its own title.
      const widgets = made.map(w => ({ ...w, prompt: `Del tablero «${q}», el widget «${w.title}»` }))
      const title = q.length > 60 ? `${q.slice(0, 59)}…` : q
      if (!target) {
        kind.value = 'widget'
        return await create({ title, widgets })
      }
      target.widgets = widgets
      if (target.title === NEW) target.title = title
      kind.value = 'widget' // what comes next is adding to it
    } else if (target) target.widgets.push(...made)
    else return await create({ title: t('Mi tablero'), widgets: made })
  } finally {
    making.value = undefined
  }
  await persist(target!)
}
const retry = () => last && make(...last)

function drop(w: Widget) {
  const d = board.value!
  const i = d.widgets.indexOf(w)
  d.widgets.splice(i, 1)
  persist(d)
  toast.add({
    title: t('«{title}» eliminado', { title: w.title }),
    icon: 'i-lucide-trash-2',
    actions: [{ label: t('Deshacer'), color: 'neutral', variant: 'outline', onClick: () => {
      const back = find(d.id)
      if (!back) return
      back.widgets.splice(i, 0, w)
      persist(back)
    } }]
  })
}
const widgetMenu = (w: Widget): DropdownMenuItem[][] => [[
  { label: t('Rehacer con los datos de hoy'), icon: 'i-lucide-refresh-cw', disabled: streaming.value, onSelect: () => make('widget', w.prompt, w) },
  { label: w.wide ? t('Estrecho') : t('Ancho'), icon: w.wide ? 'i-lucide-minimize-2' : 'i-lucide-maximize-2', onSelect: () => { w.wide = !w.wide; persist(board.value!) } }
], [
  { label: t('Eliminar'), icon: 'i-lucide-trash-2', color: 'error', onSelect: () => drop(w) }
]]

const confirming = ref(false)
const deleting = ref(false)
async function removeBoard() {
  deleting.value = true
  try {
    await remove(board.value!.id)
    confirming.value = false
    selected.value = list.value[0]?.id
  } catch {
    toast.add({ title: t('No se pudo eliminar el tablero'), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    deleting.value = false
  }
}

const SUGGESTIONS = [
  t('Mi sueldo año a año: bruto, neto, IRPF y cómo ha crecido'),
  t('Mis impuestos: retenciones, tipo efectivo y la renta de cada año'),
  t('Mis acciones ESPP y RSU y cómo van en bolsa'),
  t('Un simulador del neto que cobraría con otra subida de sueldo')
]
</script>

<template>
  <UDashboardPanel id="dashboards" :ui="{ body: 'max-lg:pb-6' }">
    <template #header>
      <AppNavbar section="ia" :title="t('Tableros')" :description="t('Paneles a tu medida, montados por la IA con tus datos')" :years="false">
        <USelect v-if="boards.length" v-model="selected" :items="boards" icon="i-lucide-layout-grid" :aria-label="t('Tablero')" class="w-48 max-sm:w-32" />
        <UButton icon="i-lucide-square-pen" :label="t('Nuevo')" color="neutral" variant="ghost" class="hit" :ui="{ label: 'max-sm:sr-only' }" :disabled="!data.length" @click="create({ title: NEW, widgets: [] })" />
        <UDropdownMenu v-if="board" :items="[[{ label: t('Eliminar tablero'), icon: 'i-lucide-trash-2', color: 'error', onSelect: () => { confirming = true } }]]">
          <UButton icon="i-lucide-ellipsis-vertical" color="neutral" variant="ghost" class="hit" :aria-label="t('Más acciones del tablero')" />
        </UDropdownMenu>
        <ModelSelect v-model="model" class="w-48 max-lg:hidden" />
      </AppNavbar>
    </template>

    <template #body>
      <NoData v-if="!data.length" />
      <template v-else>
        <h2 v-if="apart" class="private display text-xl text-highlighted">
          {{ making!.q }}
        </h2>
        <UInput
          v-else-if="board"
          v-model="board.title"
          variant="ghost"
          size="xl"
          :aria-label="t('Nombre del tablero')"
          class="private w-full max-w-xl shrink-0"
          :ui="{ base: 'px-0 text-xl font-semibold tracking-tight text-highlighted' }"
          @change="persist(board)"
        />
        <div v-if="!shown.length && !preview.length" class="mx-auto flex w-full max-w-3xl flex-col items-center py-6 text-center sm:py-12">
          <span class="grid size-14 place-items-center rounded-2xl bg-primary/10 text-primary ring ring-primary/15" aria-hidden="true">
            <UIcon :name="streaming ? 'i-lucide-loader-circle' : 'i-lucide-layout-dashboard'" class="size-6" :class="{ 'animate-spin': streaming }" />
          </span>
          <h2 class="display mt-5 text-2xl text-highlighted sm:text-3xl">
            {{ streaming ? t('Montando el tablero…') : t('Un tablero a tu medida') }}
          </h2>
          <p class="mt-2 max-w-md text-sm text-muted">
            {{ t('Describe lo que quieres ver y la IA lo monta con tus nóminas y datos de bolsa: cifras, tablas, gráficos o componentes a medida. O añade widgets de uno en uno.') }}
          </p>
          <ul v-if="!streaming" class="mt-6 grid w-full gap-2 text-left sm:grid-cols-2">
            <li v-for="(s, i) in SUGGESTIONS" :key="s" class="rise" :style="{ '--i': i }">
              <button type="button" class="surface pressable flex h-full w-full items-start gap-3 px-4 py-3.5 text-start text-sm text-default hover:bg-elevated/40 focus-visible:outline-2 focus-visible:outline-primary" @click="make('dashboard', s)">
                <UIcon name="i-lucide-wand-sparkles" class="mt-0.5 size-4 shrink-0 text-primary" aria-hidden="true" />
                <span>{{ s }}</span>
              </button>
            </li>
          </ul>
        </div>
        <div class="grid gap-4 sm:gap-5 lg:grid-cols-2">
          <UCard v-for="w in cards" :key="w.id" :class="{ 'lg:col-span-2': w.wide }" :ui="{ header: 'flex items-center justify-between gap-2 py-3 sm:py-3' }">
            <template #header>
              <h3 class="card-title private truncate">
                {{ w.title }}
              </h3>
              <UIcon v-if="making?.redo?.id === w.id" name="i-lucide-loader-circle" class="size-4 shrink-0 animate-spin text-muted" :aria-label="t('Rehaciendo')" />
              <UDropdownMenu v-else-if="!preview.includes(w)" :items="widgetMenu(w)">
                <UButton icon="i-lucide-ellipsis-vertical" size="xs" color="neutral" variant="ghost" :aria-label="t('Acciones de {title}', { title: w.title })" />
              </UDropdownMenu>
            </template>
            <AiMarkdown
              :value="making?.redo?.id === w.id ? (streamed[0]?.body || w.body) : w.body"
              :streaming="w.id === writing"
              class="private *:first:mt-0 *:last:mb-0"
            />
          </UCard>
        </div>
      </template>

      <AppSheet v-model:open="confirming" :title="t('¿Eliminar el tablero?')" :description="t('«{title}» y sus widgets. No se puede deshacer.', { title: board?.title ?? '' })" footer="justify-end">
        <template #footer>
          <UButton :label="t('Cancelar')" color="neutral" variant="outline" @click="confirming = false" />
          <UButton :label="t('Eliminar')" color="error" :loading="deleting" @click="removeBoard" />
        </template>
      </AppSheet>
    </template>

    <template #footer>
      <UContainer class="max-w-3xl pb-4 max-lg:pb-[calc(var(--tabbar)+0.75rem)]">
        <p v-if="streaming" class="mb-2 flex items-center gap-1.5 text-xs text-muted" aria-live="polite">
          <UIcon name="i-lucide-loader-circle" class="size-3.5 animate-spin" aria-hidden="true" />{{ tool ? t('Consultando datos de mercado…') : t('Generando…') }}
        </p>
        <UChatPrompt v-model="input" :error="error ? new Error(error) : undefined" :placeholder="PLACEHOLDERS[kind]" :disabled="!data.length" class="shadow-(--app-raised-shadow)" @submit="make(kind, input)">
          <template #footer>
            <UTabs v-model="kind" :items="KINDS" :content="false" size="xs" :aria-label="t('Qué crear')" />
            <UChatPromptSubmit :status="status" @stop="cancel" @reload="retry" />
          </template>
        </UChatPrompt>
      </UContainer>
    </template>
  </UDashboardPanel>
</template>
