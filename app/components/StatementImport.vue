<script setup lang="ts">
import { ACCOUNT_TYPES, fmtMoney, type Account, type AccountType, type Incoming } from '../../shared/utils/money'
import type { CsvMapping } from '../../shared/utils/statements'

// Cuentas › Importar extracto: a bank's CSV, Norma 43 or PDF statement → a preview (the columns found, the first
// movements, how many are already there) → the movements stored in an account, existing or new. The server reads the
// file both times (a PDF, with its AI, once: it keeps the reading), so what is stored is what was previewed.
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
const file = ref<File | null>(null)
const target = ref<string>('new')
const fresh = reactive({ name: '', type: 'checking' as AccountType, currency: 'EUR' })
const mapping = ref<CsvMapping | undefined>()
const pick = ref<string | undefined>()
const preview = ref<Preview | null>(null)
const busy = ref(false)

const { add, files: handed } = useAdd()
watch(open, (o) => {
  if (!o) return
  file.value = handed.value[0] ?? null // dropped on the app, sorted by DropSort
  handed.value = []
  preview.value = null
  mapping.value = undefined
  pick.value = undefined
  target.value = props.account || (props.accounts.find(a => a.provider === 'manual' && !a.archived)?.id ?? 'new')
  Object.assign(fresh, { name: '', type: 'checking', currency: 'EUR' })
})

const targets = computed(() => [
  ...props.accounts.filter(a => !a.archived).map(a => ({ value: a.id, label: `${a.customName || a.name}${a.mask ? ` ·${a.mask}` : ''}` })),
  { value: 'new', label: t('Una cuenta nueva') }
])
const types = Object.entries(ACCOUNT_TYPES).map(([value, x]) => ({ value, label: t(x.label) }))

function form() {
  const body = new FormData()
  body.append('file', file.value!)
  body.append('account', target.value)
  if (mapping.value) body.append('mapping', JSON.stringify(mapping.value))
  if (pick.value) body.append('pick', pick.value)
  if (target.value === 'new') for (const [k, v] of Object.entries(fresh)) body.append(k, v)
  return body
}

async function read() {
  if (!file.value) return
  busy.value = true
  try {
    preview.value = await $fetch<Preview>('/api/imports/preview', { method: 'POST', body: form() })
    mapping.value ??= preview.value.mapping
    const s = preview.value.statement
    if (s && (s.name || s.mask) && !fresh.name) fresh.name = s.mask ? `${s.name || t('Cuenta')} ·${s.mask}` : s.name
    if (s?.type) fresh.type = s.type
  } catch (e) {
    preview.value = null
    toast.add({ title: errorText(e, t('No se pudo leer el fichero')), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    busy.value = false
  }
}
watch(file, () => { mapping.value = undefined; pick.value = undefined; read() })
watch(target, () => { if (preview.value) read() })
watch(pick, () => { if (preview.value) read() })
// A column changed by hand: read again with it (a little later, so several changes read once).
let timer: ReturnType<typeof setTimeout> | undefined
watch(mapping, (m, before) => { if (before && m) { clearTimeout(timer); timer = setTimeout(read, 300) } }, { deep: true })

const columns = computed(() => [{ value: -1, label: '—' }, ...(preview.value?.header || []).map((h, i) => ({ value: i, label: h || t('Columna {n}', { n: i + 1 }) }))])
// USelect can't hold undefined: −1 stands for "no column".
const col = (k: 'date' | 'valueDate' | 'description' | 'counterparty' | 'amount' | 'debit' | 'credit' | 'currency') => computed({
  get: () => mapping.value?.[k] ?? -1,
  set: (v: number) => { if (mapping.value) mapping.value = { ...mapping.value, [k]: v < 0 ? undefined : v } }
})
const cols = { date: col('date'), description: col('description'), counterparty: col('counterparty'), amount: col('amount'), debit: col('debit'), credit: col('credit') }

const fresh_ = computed(() => (preview.value?.count || 0) - (preview.value?.duplicates || 0))
async function commit() {
  busy.value = true
  try {
    const r = await $fetch<{ inserted: number, skipped: number }>('/api/imports/commit', { method: 'POST', body: form() })
    toast.add({
      title: r.inserted ? t('{n} movimientos importados', { n: r.inserted }) : t('Nada nuevo que importar'),
      description: r.skipped ? t('{n} ya estaban', { n: r.skipped }) : undefined,
      color: 'success', icon: 'i-lucide-check'
    })
    emit('done')
    open.value = false
  } catch (e) {
    toast.add({ title: errorText(e, t('No se pudo importar')), color: 'error', icon: 'i-lucide-circle-alert' })
  } finally {
    busy.value = false
  }
}
const pickFile = (e: Event) => { file.value = (e.target as HTMLInputElement).files?.[0] ?? null }
const { over, zone } = useFileDrop((files) => {
  if (files.length > 1) toast.add({ title: t('{n} archivos ignorados', { n: files.length - 1 }), description: t('Un extracto cada vez.'), color: 'warning', icon: 'i-lucide-file-x' })
  file.value = files[0]!
})
// A broker's or stock plan's PDF read as a bank's gives only the money that moved: Inversiones reads its positions.
function toBroker() {
  handed.value = [file.value!]
  add.value = 'broker'
}
const isPdf = computed(() => !!file.value && (file.value.type === 'application/pdf' || /\.pdf$/i.test(file.value.name)))
</script>

<template>
  <AppSheet v-model:open="open" :title="t('Importar extracto')" :description="t('El CSV, el Norma 43 (cuaderno 43) o el PDF que descargas de la web de tu banco. Lo que ya estaba no se duplica.')" width="sm:max-w-2xl">
    <template #body>
      <div class="space-y-5" v-on="zone">
        <label class="flex cursor-pointer items-center gap-3 rounded-xl border border-dashed p-4 hover:bg-elevated/50" :class="over ? 'border-primary bg-primary/5' : 'border-accented'">
          <UIcon :name="isPdf ? 'i-lucide-file-text' : 'i-lucide-file-spreadsheet'" class="size-6 shrink-0 text-primary" />
          <span class="min-w-0 flex-1">
            <span class="block truncate font-medium text-highlighted">{{ file ? file.name : t('Elige un fichero o suéltalo aquí') }}</span>
            <span class="block text-xs text-muted">{{ t('CSV, N43 o PDF · hasta 10 MB') }}</span>
          </span>
          <input type="file" accept=".csv,.txt,.n43,.q43,.aeb,.dat,.pdf,text/csv,text/plain,application/pdf" class="sr-only" @change="pickFile">
        </label>
        <p v-if="isPdf" class="-mt-2 text-xs text-muted">
          {{ t('La IA del servidor lee el PDF, sin números de cuenta ni de tarjeta. Revisa los movimientos antes de importarlos.') }}
        </p>

        <div class="grid gap-3 sm:grid-cols-2">
          <UFormField :label="t('A la cuenta')">
            <USelect v-model="target" :items="targets" class="w-full" />
          </UFormField>
          <UFormField v-if="preview?.accounts && preview.accounts.length > 1" :label="t('Cuenta del fichero')">
            <USelect :model-value="pick ?? preview.accounts[0]" :items="preview.accounts.map(m => ({ value: m, label: t('Acabada en {mask}', { mask: m }) }))" class="w-full" @update:model-value="pick = $event" />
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

        <!-- A CSV's columns, as found: the user fixes any that are wrong. -->
        <details v-if="preview?.format === 'csv' && mapping" class="rounded-xl bg-elevated/50 ring ring-default" :open="!preview.count">
          <summary class="cursor-pointer px-4 py-3 text-sm font-medium text-highlighted">
            {{ t('Columnas del CSV') }}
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
              <USelect v-model="mapping.dates" :items="[{ value: 'dmy', label: t('Día/mes/año') }, { value: 'mdy', label: t('Mes/día/año') }, { value: 'ymd', label: t('Año-mes-día') }]" class="w-full" />
            </UFormField>
            <UFormField :label="t('Decimales')">
              <USelect v-model="mapping.decimal" :items="[{ value: ',', label: t('Coma (1.234,56)') }, { value: '.', label: t('Punto (1,234.56)') }]" class="w-full" />
            </UFormField>
          </div>
        </details>

        <div v-if="busy && !preview" class="flex items-center gap-2 text-sm text-muted">
          <UIcon name="i-lucide-loader-circle" class="size-4 animate-spin" /> {{ isPdf ? t('Leyendo el PDF: puede tardar un minuto…') : t('Leyendo…') }}
        </div>
        <template v-if="preview">
          <p class="text-sm text-toned">
            <template v-if="preview.count">
              <strong class="text-highlighted">{{ t('{n} movimientos', { n: preview.count }) }}</strong> {{ t('del {from} al {to}', { from: preview.from, to: preview.to }) }}<template v-if="preview.duplicates">
                · {{ t('{n} ya están en la cuenta', { n: preview.duplicates }) }}
              </template>
              <template v-if="preview.statement">
                · <I18nText k="saldo final {amount}">
                  <template #amount><span class="num">{{ fmtMoney(preview.statement.closing, preview.statement.currency) }}</span></template>
                </I18nText>
              </template>
            </template>
            <template v-else>
              {{ t('No hay movimientos que leer.') }}
            </template>
          </p>
          <UAlert
            v-if="preview.broker"
            color="info"
            variant="subtle"
            icon="i-lucide-chart-line"
            :title="t('Es de un bróker o de un plan de acciones')"
            :description="t('Aquí solo entra el dinero que se movió en el periodo. En Inversiones se leen tus acciones, lo que te costaron y lo que valen.')"
            :actions="[{ label: t('Importar PDF del bróker'), icon: 'i-lucide-file-text', color: 'info', variant: 'solid', onClick: toBroker }]"
          />
          <UAlert v-if="preview.problems.length" color="warning" variant="subtle" icon="i-lucide-triangle-alert" :title="preview.problems.length === 1 ? preview.problems[0] : t('{n} avisos', { n: preview.problems.length })">
            <template v-if="preview.problems.length > 1" #description>
              <ul class="list-disc ps-4">
                <li v-for="p in preview.problems" :key="p">
                  {{ p }}
                </li>
              </ul>
            </template>
          </UAlert>
          <ul v-if="preview.rows.length" class="max-h-72 divide-y divide-default overflow-auto rounded-xl ring ring-default" :aria-label="t('Primeros movimientos')">
            <li v-for="r in preview.rows.slice(0, 20)" :key="r.externalId" class="flex items-center gap-3 px-3 py-2 text-sm">
              <span class="num w-20 shrink-0 text-xs text-muted">{{ r.bookingDate }}</span>
              <span class="min-w-0 flex-1 truncate">{{ r.description }}<span v-if="r.counterparty && r.counterparty !== r.description" class="text-muted"> · {{ r.counterparty }}</span></span>
              <span v-if="r.original" class="num shrink-0 text-xs text-muted">{{ fmtMoney(r.original.amount, r.original.currency) }}</span>
              <span class="num shrink-0 font-medium" :class="r.amount > 0 ? 'text-success' : 'text-highlighted'">{{ fmtMoney(r.amount, r.currency, true) }}</span>
            </li>
          </ul>
        </template>
      </div>
    </template>
    <template #footer>
      <UButton :label="t('Cancelar')" color="neutral" variant="ghost" @click="open = false" />
      <UButton
        :label="preview && fresh_ > 0 ? t('Importar {n} movimientos', { n: fresh_ }) : t('Importar')"
        icon="i-lucide-download"
        :loading="busy && !!preview"
        :disabled="!preview?.count || (target === 'new' && !fresh.name.trim())"
        @click="commit"
      />
    </template>
  </AppSheet>
</template>
