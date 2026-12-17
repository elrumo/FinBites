<script setup lang="ts">
import { ACCOUNT_TYPES, fmtMoney, type Account, type AccountType, type Incoming } from '../../shared/utils/money'
import type { CsvMapping } from '../../shared/utils/statements'

// Cuentas › Importar extracto: a bank's CSV, Norma 43 or PDF statements, one or several at once (a bank that exports a
// month at a time) → a preview of each (the columns found, the first movements, how many are already there) → their
// movements stored in one account, existing or new. The server reads each file both times (a PDF, with its AI, once: it
// keeps the reading), so what is stored is what was previewed.
const props = defineProps<{ accounts: Account[], account?: string }>()
const open = defineModel<boolean>('open', { default: false })
const emit = defineEmits<{ done: [] }>()
const toast = useToast()
const { t } = useI18n()

type Preview = {
  format: 'n43' | 'csv' | 'pdf', fileName: string, header?: string[], mapping?: CsvMapping, accounts?: string[]
  statement?: { mask: string, name: string, currency: string, from: string, to: string, opening: number, closing: number, type?: AccountType }
  count: number, from: string, to: string, problems: string[], duplicates: number, rows: Incoming[], broker?: boolean
}
// One file: its own columns (CSV) and account inside it (Norma 43), read on its own. `seq` keeps only its latest reading;
// `account`, the one that reading counted the movements already there in.
type Item = { id: number, file: File, mapping?: CsvMapping, pick?: string, preview: Preview | null, reading: boolean, error?: string, seq: number, account?: string, timer?: ReturnType<typeof setTimeout> }
const MAX = 20 // a reading each, and each again when the account changes: the server allows 120 an hour
const items = ref<Item[]>([])
const selId = ref<number>()
const sel = computed(() => items.value.find(i => i.id === selId.value) ?? items.value[0])
const target = ref<string>('new')
const fresh = reactive({ name: '', type: 'checking' as AccountType, currency: 'EUR' })
const busy = ref(false)
let nextId = 0

// An import done, for its toast's «Deshacer» and «Editar»: the files as read and the account chosen (`target`, a new
// one's `fresh`), and where it went (`account`, the `ids` of its imports). «Editar» opens the layout's sheet (this one
// may be Cuentas', gone by then) as it was, `prev`; importing from there replaces it.
type Done = { items: Item[], target: string, fresh: { name: string, type: AccountType, currency: string }, account: string, ids: string[] }
const editing = useState<Done | null>('import-edit', () => null)
const prev = ref<Done | null>(null)

const { add, files: handed } = useAdd()
watch(open, (o) => {
  if (!o) return
  prev.value = editing.value
  editing.value = null
  items.value = prev.value?.items ?? []
  for (const it of items.value) nextId = Math.max(nextId, it.id) // numbered by the sheet that imported them
  queue.length = 0
  target.value = prev.value?.target ?? (props.account || (props.accounts.find(a => a.provider === 'manual' && !a.archived)?.id ?? 'new'))
  Object.assign(fresh, prev.value?.fresh ?? { name: '', type: 'checking', currency: 'EUR' })
  take(handed.value) // dropped on the app, sorted by DropSort
  handed.value = []
})

// Editing an import that made its account: that account goes with it.
const targets = computed(() => [
  ...props.accounts.filter(a => !a.archived && !(prev.value?.target === 'new' && a.id === prev.value.account)).map(a => ({ value: a.id, label: `${a.customName || a.name}${a.mask ? ` ·${a.mask}` : ''}` })),
  { value: 'new', label: t('Una cuenta nueva') }
])
const types = Object.entries(ACCOUNT_TYPES).map(([value, x]) => ({ value, label: t(x.label) }))

function form(it: Item, account = target.value) {
  const body = new FormData()
  body.append('file', it.file)
  body.append('account', account)
  if (it.mapping) body.append('mapping', JSON.stringify(it.mapping))
  if (it.pick) body.append('pick', it.pick)
  if (account === 'new') for (const [k, v] of Object.entries(fresh)) body.append(k, v)
  if (prev.value) body.append('replace', prev.value.ids.join(',')) // its movements aren't «already there»
  return body
}

// Three read at a time (a PDF can take its AI a minute); a file asked for again while it's read is read again after.
const queue: Item[] = []
let workers = 0
function read(it: Item) {
  it.reading = true
  if (!queue.includes(it)) queue.push(it)
  while (workers < 3 && queue.length) work()
}
async function work() {
  workers++
  for (let it = queue.shift(); it; it = queue.shift()) await readNow(it)
  workers--
}
async function readNow(it: Item) {
  const n = ++it.seq
  it.account = target.value
  try {
    const p = await $fetch<Preview>('/api/imports/preview', { method: 'POST', body: form(it) })
    if (n !== it.seq) return
    Object.assign(it, { preview: p, error: undefined })
    it.mapping ??= p.mapping
    const s = p.statement
    if (s && (s.name || s.mask) && !fresh.name) fresh.name = s.mask ? `${s.name || t('Cuenta')} ·${s.mask}` : s.name
    if (s?.type) fresh.type = s.type
  } catch (e) {
    if (n === it.seq) Object.assign(it, { preview: null, error: errorText(e, t('No se pudo leer el fichero')) })
  } finally {
    if (n === it.seq && !queue.includes(it)) it.reading = false
  }
}

function take(files: File[]) {
  if (busy.value) return // importing: the list is the one being stored
  const same = (a: File, b: File) => a.name === b.name && a.size === b.size && a.lastModified === b.lastModified
  const added = files.filter((f, i) => !items.value.some(x => same(x.file, f)) && files.findIndex(g => same(g, f)) === i)
  const room = Math.max(0, MAX - items.value.length)
  if (added.length > room) toast.add({ title: t('{n} archivos ignorados', { n: added.length - room }), description: t('Hasta 20 ficheros cada vez.'), color: 'warning', icon: 'i-lucide-file-x' })
  for (const file of added.slice(0, room)) {
    items.value.push({ id: ++nextId, file, preview: null, reading: true, seq: 0 })
    read(items.value.at(-1)!) // the reactive one, so its reading shows
  }
  if (added.length && room) selId.value = items.value[items.value.length - Math.min(added.length, room)]!.id
}
function remove(it: Item) {
  it.seq++ // a reading on its way goes nowhere
  items.value = items.value.filter(x => x !== it)
}
// The account they go into: how many are already there changes, so each is read again (one still waiting reads for it).
watch(target, (a) => { for (const it of items.value) if (it.account !== a && !queue.includes(it)) read(it) })
function setPick(it: Item, m: string) {
  it.pick = m
  read(it)
}
// A column changed by hand: read again with it (a little later, so several changes read once).
function setMapping(it: Item, patch: Partial<CsvMapping>) {
  if (!it.mapping) return
  it.mapping = { ...it.mapping, ...patch }
  clearTimeout(it.timer)
  it.timer = setTimeout(() => read(it), 300)
}

const columns = computed(() => [{ value: -1, label: '—' }, ...(sel.value?.preview?.header || []).map((h, i) => ({ value: i, label: h || t('Columna {n}', { n: i + 1 }) }))])
// USelect can't hold undefined: −1 stands for "no column".
const col = (k: 'date' | 'valueDate' | 'description' | 'counterparty' | 'amount' | 'debit' | 'credit' | 'currency') => computed({
  get: () => sel.value?.mapping?.[k] ?? -1,
  set: (v: number) => { if (sel.value) setMapping(sel.value, { [k]: v < 0 ? undefined : v }) }
})
const cols = { date: col('date'), description: col('description'), counterparty: col('counterparty'), amount: col('amount'), debit: col('debit'), credit: col('credit') }

const ready = computed(() => items.value.filter(i => i.preview?.count))
const reading = computed(() => items.value.some(i => i.reading))
const fresh_ = computed(() => ready.value.reduce((n, i) => n + Math.max(0, i.preview!.count - i.preview!.duplicates), 0))
const undoImport = (d: Done) => $fetch('/api/imports/undo', { method: 'POST', body: { account: d.account, ids: d.ids } })
// «Deshacer», on the toast or here while editing. Every page's data again: the one behind may list those movements.
async function undo(d: Done) {
  try {
    await undoImport(d)
    toast.add({ title: t('Importación deshecha'), color: 'neutral', icon: 'i-lucide-undo-2' })
    await refreshNuxtData()
    return true
  } catch (e) {
    toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
    return false
  }
}
async function undoHere() {
  busy.value = true
  if (await undo(prev.value!)) {
    prev.value = null
    open.value = false
  }
  busy.value = false
}

async function commit() {
  busy.value = true
  // Editing: the import goes first, so what's stored again isn't taken for already there.
  if (prev.value) {
    try {
      await undoImport(prev.value)
      prev.value = null
    } catch (e) {
      busy.value = false
      return toast.add({ title: errorText(e), color: 'error', icon: 'i-lucide-circle-alert' })
    }
  }
  const before = { target: target.value, fresh: { ...fresh } }
  let account = target.value
  let saved = 0
  let inserted = 0
  let skipped = 0
  const failed: string[] = []
  const done: Item[] = []
  const ids: string[] = []
  for (const it of [...ready.value]) {
    try {
      const r = await $fetch<{ inserted: number, skipped: number, account: { id: string }, importId: string }>('/api/imports/commit', { method: 'POST', body: form(it, account) })
      saved++
      inserted += r.inserted
      skipped += r.skipped
      done.push(it)
      ids.push(r.importId)
      if (account === 'new') account = r.account.id // the rest go into the account the first one made
      remove(it)
    } catch (e) {
      it.error = errorText(e, t('No se pudo importar'))
      failed.push(it.file.name)
    }
  }
  busy.value = false
  if (saved) {
    const d: Done = { items: done, ...before, account, ids }
    toast.add({
      title: inserted ? t('{n} movimientos importados', { n: inserted }) : t('Nada nuevo que importar'),
      description: skipped ? t('{n} ya estaban', { n: skipped }) : undefined,
      color: 'success', icon: 'i-lucide-check',
      duration: 10000, // time to reach «Deshacer» or «Editar»
      actions: [
        { label: t('Deshacer'), icon: 'i-lucide-undo-2', color: 'neutral', variant: 'outline', onClick: () => { undo(d) } },
        { label: t('Editar'), icon: 'i-lucide-pencil', color: 'neutral', variant: 'outline', onClick: () => { editing.value = d; add.value = 'import' } }
      ]
    })
    emit('done')
  }
  if (!failed.length) open.value = false
  else {
    toast.add({ title: t('No se pudo importar'), description: failed.join(', '), color: 'error', icon: 'i-lucide-circle-alert' })
    target.value = account // the account made for the first, not another one (and the rest read again against it)
  }
}
const pickFiles = (e: Event) => {
  const input = e.target as HTMLInputElement
  take([...input.files ?? []])
  input.value = '' // the same file chosen again after removing it
}
const { over, zone } = useFileDrop(take)
// A broker's or stock plan's PDF read as a bank's gives only the money that moved: Inversiones reads its positions.
function toBroker() {
  handed.value = items.value.filter(i => i.preview?.broker).map(i => i.file)
  add.value = 'broker'
}
const isPdf = (f?: File) => !!f && (f.type === 'application/pdf' || /\.pdf$/i.test(f.name))
const anyPdf = computed(() => items.value.some(i => isPdf(i.file)))
</script>

<template>
  <AppSheet
    v-model:open="open"
    :title="prev ? t('Editar importación') : t('Importar extracto')"
    :description="prev ? t('Cambia lo que quieras: al importar de nuevo, sustituye a lo que importaste.') : t('El CSV, el Norma 43 (cuaderno 43) o el PDF que descargas de la web de tu banco. Lo que ya estaba no se duplica.')"
    width="sm:max-w-2xl"
  >
    <template #body>
      <div class="space-y-5" v-on="zone">
        <label class="flex cursor-pointer items-center gap-3 rounded-xl border border-dashed p-4 hover:bg-elevated/50" :class="over ? 'border-primary bg-primary/5' : 'border-accented'">
          <UIcon :name="items.length > 1 ? 'i-lucide-files' : isPdf(items[0]?.file) ? 'i-lucide-file-text' : 'i-lucide-file-spreadsheet'" class="size-6 shrink-0 text-primary" />
          <span class="min-w-0 flex-1">
            <span class="block truncate font-medium text-highlighted">{{ items.length ? items.map(i => i.file.name).join(', ') : t('Elige uno o varios ficheros, o suéltalos aquí') }}</span>
            <span class="block text-xs text-muted">{{ t('CSV, N43 o PDF · hasta 10 MB') }}</span>
          </span>
          <input type="file" multiple accept=".csv,.txt,.n43,.q43,.aeb,.dat,.pdf,text/csv,text/plain,application/pdf" class="sr-only" @change="pickFiles">
        </label>
        <p v-if="anyPdf" class="-mt-2 text-xs text-muted">
          {{ t('La IA del servidor lee el PDF, sin números de cuenta ni de tarjeta. Revisa los movimientos antes de importarlos.') }}
        </p>

        <div class="grid gap-3 sm:grid-cols-2">
          <UFormField :label="t('A la cuenta')">
            <USelect v-model="target" :items="targets" class="w-full" />
          </UFormField>
          <UFormField v-if="sel?.preview?.accounts && sel.preview.accounts.length > 1" :label="t('Cuenta del fichero')">
            <USelect :model-value="sel.pick ?? sel.preview.accounts[0]" :items="sel.preview.accounts.map(m => ({ value: m, label: t('Acabada en {mask}', { mask: m }) }))" class="w-full" @update:model-value="setPick(sel, $event)" />
          </UFormField>
        </div>
        <div v-if="target === 'new'" class="grid grid-cols-[1fr_auto_5.5rem] gap-3">
          <UFormField :label="t('Nombre')">
            <UInput v-model="fresh.name" :placeholder="t('Cuenta nómina')" class="w-full" />
          </UFormField>
          <UFormField :label="t('Tipo')">
            <USelect v-model="fresh.type" :items="types" />
          </UFormField>
          <UFormField :label="t('Divisa')">
            <UInput v-model="fresh.currency" maxlength="3" class="uppercase" />
          </UFormField>
        </div>

        <!-- Several: each file and how its reading went; the one picked shows below. -->
        <ul v-if="items.length > 1" class="divide-y divide-default overflow-hidden rounded-xl ring ring-default">
          <li v-for="it in items" :key="it.id" class="flex items-center" :class="it === sel ? 'bg-elevated/60' : ''">
            <button type="button" class="flex min-w-0 flex-1 items-center gap-3 px-3 py-2 text-start hover:bg-elevated/40" :aria-pressed="it === sel" @click="selId = it.id">
              <UIcon
                :name="it.reading ? 'i-lucide-loader-circle' : it.error ? 'i-lucide-circle-x' : it.preview?.count ? 'i-lucide-circle-check' : 'i-lucide-circle-minus'"
                class="size-4 shrink-0"
                :class="it.reading ? 'animate-spin text-primary' : it.error ? 'text-error' : it.preview?.count ? 'text-success' : 'text-muted'"
              />
              <span class="min-w-0 flex-1">
                <span class="block truncate text-sm text-highlighted">{{ it.file.name }}</span>
                <span class="block truncate text-xs" :class="it.error && !it.reading ? 'text-error' : 'text-muted'">
                  <template v-if="it.reading">{{ t('Leyendo…') }}</template>
                  <template v-else-if="it.error">{{ it.error }}</template>
                  <template v-else-if="it.preview?.count">
                    {{ t('{n} movimientos', { n: it.preview.count }) }} {{ t('del {from} al {to}', { from: it.preview.from, to: it.preview.to }) }}<template v-if="it.preview.duplicates"> · {{ t('{n} ya están en la cuenta', { n: it.preview.duplicates }) }}</template>
                  </template>
                  <template v-else>{{ t('No hay movimientos que leer.') }}</template>
                </span>
              </span>
            </button>
            <UButton icon="i-lucide-x" size="xs" color="neutral" variant="ghost" class="me-2" :disabled="busy" :aria-label="t('Quitar {name}', { name: it.file.name })" @click="remove(it)" />
          </li>
        </ul>

        <template v-if="sel">
          <!-- A CSV's columns, as found: the user fixes any that are wrong. -->
          <details v-if="sel.preview?.format === 'csv' && sel.mapping" :key="sel.id" class="rounded-xl bg-elevated/50 ring ring-default" :open="!sel.preview.count">
            <summary class="cursor-pointer px-4 py-3 text-sm font-medium text-highlighted">
              {{ items.length > 1 ? `${t('Columnas del CSV')} · ${sel.file.name}` : t('Columnas del CSV') }}
            </summary>
            <div class="grid gap-3 px-4 pb-4 sm:grid-cols-3">
              <UFormField :label="t('Fecha')">
                <USelect v-model="cols.date.value" :items="columns" class="w-full" />
              </UFormField>
              <UFormField :label="t('Concepto|movimiento')">
                <USelect v-model="cols.description.value" :items="columns" class="w-full" />
              </UFormField>
              <UFormField :label="t('Contraparte')">
                <USelect v-model="cols.counterparty.value" :items="columns" class="w-full" />
              </UFormField>
              <UFormField :label="t('Importe')" :hint="t('o Cargo y Abono')">
                <USelect v-model="cols.amount.value" :items="columns" class="w-full" />
              </UFormField>
              <UFormField :label="t('Cargo')">
                <USelect v-model="cols.debit.value" :items="columns" class="w-full" />
              </UFormField>
              <UFormField :label="t('Abono')">
                <USelect v-model="cols.credit.value" :items="columns" class="w-full" />
              </UFormField>
              <UFormField :label="t('Fechas')">
                <USelect :model-value="sel.mapping.dates" :items="[{ value: 'dmy', label: t('Día/mes/año') }, { value: 'mdy', label: t('Mes/día/año') }, { value: 'ymd', label: t('Año-mes-día') }]" class="w-full" @update:model-value="setMapping(sel, { dates: $event })" />
              </UFormField>
              <UFormField :label="t('Decimales')">
                <USelect :model-value="sel.mapping.decimal" :items="[{ value: ',', label: t('Coma (1.234,56)') }, { value: '.', label: t('Punto (1,234.56)') }]" class="w-full" @update:model-value="setMapping(sel, { decimal: $event })" />
              </UFormField>
            </div>
          </details>

          <div v-if="sel.reading && !sel.preview" class="flex items-center gap-2 text-sm text-muted">
            <UIcon name="i-lucide-loader-circle" class="size-4 animate-spin" /> {{ isPdf(sel.file) ? t('Leyendo el PDF: puede tardar un minuto…') : t('Leyendo…') }}
          </div>
          <UAlert v-else-if="sel.error && items.length === 1" color="error" variant="subtle" icon="i-lucide-circle-alert" :title="sel.error" />
          <template v-if="sel.preview">
            <p class="text-sm text-toned">
              <template v-if="sel.preview.count">
                <strong class="text-highlighted">{{ t('{n} movimientos', { n: sel.preview.count }) }}</strong> {{ t('del {from} al {to}', { from: sel.preview.from, to: sel.preview.to }) }}<template v-if="sel.preview.duplicates">
                  · {{ t('{n} ya están en la cuenta', { n: sel.preview.duplicates }) }}
                </template>
                <template v-if="sel.preview.statement">
                  · <I18nText k="saldo final {amount}">
                    <template #amount><span class="num">{{ fmtMoney(sel.preview.statement.closing, sel.preview.statement.currency) }}</span></template>
                  </I18nText>
                </template>
              </template>
              <template v-else>
                {{ t('No hay movimientos que leer.') }}
              </template>
            </p>
            <UAlert
              v-if="sel.preview.broker"
              color="info"
              variant="subtle"
              icon="i-lucide-chart-line"
              :title="t('Es de un bróker o de un plan de acciones')"
              :description="t('Aquí solo entra el dinero que se movió en el periodo. En Inversiones se leen tus acciones, lo que te costaron y lo que valen.')"
              :actions="[{ label: t('Importar PDF del bróker'), icon: 'i-lucide-file-text', color: 'info', variant: 'solid', onClick: toBroker }]"
            />
            <UAlert v-if="sel.preview.problems.length" color="warning" variant="subtle" icon="i-lucide-triangle-alert" :title="sel.preview.problems.length === 1 ? sel.preview.problems[0] : t('{n} avisos', { n: sel.preview.problems.length })">
              <template v-if="sel.preview.problems.length > 1" #description>
                <ul class="list-disc ps-4">
                  <li v-for="p in sel.preview.problems" :key="p">
                    {{ p }}
                  </li>
                </ul>
              </template>
            </UAlert>
            <ul v-if="sel.preview.rows.length" class="max-h-72 divide-y divide-default overflow-auto rounded-xl ring ring-default" :aria-label="t('Primeros movimientos')">
              <li v-for="r in sel.preview.rows.slice(0, 20)" :key="r.externalId" class="flex items-center gap-3 px-3 py-2 text-sm">
                <span class="num w-20 shrink-0 text-xs text-muted">{{ r.bookingDate }}</span>
                <span class="min-w-0 flex-1 truncate">{{ r.description }}<span v-if="r.counterparty && r.counterparty !== r.description" class="text-muted"> · {{ r.counterparty }}</span></span>
                <span v-if="r.original" class="num shrink-0 text-xs text-muted">{{ fmtMoney(r.original.amount, r.original.currency) }}</span>
                <span class="num shrink-0 font-medium" :class="r.amount > 0 ? 'text-success' : 'text-highlighted'">{{ fmtMoney(r.amount, r.currency, true) }}</span>
              </li>
            </ul>
          </template>
        </template>
      </div>
    </template>
    <template #footer>
      <UButton v-if="prev" :label="t('Deshacer importación')" icon="i-lucide-undo-2" color="error" variant="ghost" class="me-auto" :disabled="busy" @click="undoHere" />
      <UButton :label="t('Cancelar')" color="neutral" variant="ghost" @click="open = false" />
      <UButton
        :label="fresh_ > 0 ? t('Importar {n} movimientos', { n: fresh_ }) : t('Importar')"
        icon="i-lucide-download"
        :loading="busy"
        :disabled="!ready.length || reading || (target === 'new' && !fresh.name.trim())"
        @click="commit"
      />
    </template>
  </AppSheet>
</template>
