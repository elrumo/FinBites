<script setup lang="ts">
// Resumen › a top card, new or changed: asked of the AI (useCards().ask) or written by hand, with a preview on the
// year being looked at. Formulas: shared/utils/cards.ts.
const props = defineProps<{ card?: Card, data: object, year: number }>()
const emit = defineEmits<{ save: [card: Card] }>()
const open = defineModel<boolean>('open', { default: false })

const { ask } = useCards()
const { t } = useI18n()
const { lite } = useRuntimeConfig().public
const models = useModels()
const model = ref<string>()
watchEffect(() => { model.value ??= models.value[0] })

const blank = (): Card => ({ id: '', label: '', icon: 'i-lucide-sparkles', value: '', hint: '', tone: '' })
const draft = ref<Card>(blank())
const prompt = ref('')
const busy = ref(false)
const error = ref('')
watch(open, (on) => {
  if (!on) return
  draft.value = { ...(props.card ?? blank()) }
  prompt.value = ''
  error.value = ''
})

// As on Resumen: a default card's label and hint are dictionary keys, translated before they're filled.
const preview = computed(() => showCard({ ...draft.value, label: t(draft.value.label), hint: t(draft.value.hint) }, props.data))
// Only a whole-looking name, so typing one doesn't fetch every prefix of it.
const icon = computed(() => /^i-lucide-[a-z0-9]+(-[a-z0-9]+)*$/.test(draft.value.icon) ? draft.value.icon : 'i-lucide-sparkles')
const ready = computed(() => draft.value.label.trim() && draft.value.value.trim() && !preview.value.error)

async function generate() {
  if (!prompt.value.trim() || busy.value) return
  busy.value = true
  error.value = ''
  try {
    const card = await ask({ prompt: prompt.value.trim(), card: draft.value.value ? draft.value : undefined, year: props.year, model: model.value })
    draft.value = { ...card, id: draft.value.id }
    prompt.value = ''
  } catch (e) {
    error.value = errorMessage(e) // the request stays in the box, to send again
  } finally {
    busy.value = false
  }
}

function save() {
  emit('save', cleanCards([draft.value])[0]!)
  open.value = false
}

const FIELDS = t('a = el año que ves, p = el anterior (puede no haber). gross, net, withheld, ss, salary, count, rate (retenido / bruto, %), printed (retención media en nómina, %), last.rate (retención de la última nómina), estimate.refund, estimate.marginal, estimate.effective, estimate.base, cats.espp… · c = cambio sobre los mismos meses del año anterior (c.gross en %, c.rate en puntos) · s = acciones del año: s.espp (pagado), s.esppMarket (a precio de mercado, con tu descuento), s.rsu, s.value (hoy), s.gain, s.pct.')
const FUNCTIONS = t('eur(x), pct(x), num(x, decimales), signed(x), change(ahora, antes), abs, min, max, round(x, decimales) · + - * / · cond ? \'sí\' : \'no\'')
</script>

<template>
  <AppSheet
    v-model:open="open"
    :title="card ? t('Editar tarjeta') : t('Nueva tarjeta')"
    :description="t('Pídesela a la IA o escribe tú las fórmulas: se recalculan con el año que estés viendo.')"
    :dismissible="!busy"
    width="sm:max-w-2xl"
  >
    <template #body>
      <div class="space-y-5">
        <form class="space-y-2" @submit.prevent="generate">
          <UFormField :label="draft.value ? t('Pídele un cambio a la IA') : t('Pídesela a la IA')">
            <UTextarea
              v-model="prompt"
              :rows="2"
              autoresize
              autofocus
              :placeholder="draft.value ? t('P. ej. «compáralo con el año anterior»') : t('P. ej. «mi tramo real de IRPF frente a la retención que me aplicaron el último ejercicio»')"
              :disabled="busy"
              class="w-full"
              @keydown.enter.exact.prevent="generate"
            />
          </UFormField>
          <div class="flex flex-wrap items-center gap-2">
            <UButton type="submit" icon="i-lucide-sparkles" :label="draft.value ? t('Cambiar con IA') : t('Crear con IA')" :loading="busy" :disabled="!prompt.trim() || (lite && !models.length)" />
            <ModelSelect v-if="models.length > 1 || (lite && !models.length)" v-model="model" size="sm" class="w-44" />
          </div>
          <UAlert
            v-if="lite && !models.length"
            color="warning"
            variant="subtle"
            icon="i-lucide-key-round"
            :title="t('Conecta tu IA para crear tarjetas con ella')"
            :actions="[{ label: t('Ir a Ajustes'), to: '/ajustes', color: 'warning', variant: 'outline' }]"
          />
          <UAlert v-if="error" color="error" variant="subtle" icon="i-lucide-circle-alert" :title="error" />
        </form>

        <div>
          <p class="eyebrow mb-2">{{ t('Vista previa · {year}', { year }) }}</p>
          <StatCard :label="preview.label || t('Sin título')" :value="preview.value" :hint="preview.hint" :tone="preview.tone" :icon="icon" class="max-w-xs" aria-live="polite" />
        </div>

        <div class="grid gap-3 sm:grid-cols-2">
          <UFormField :label="t('Título')">
            <UInput v-model="draft.label" :placeholder="t('Tramo real {p.year}')" class="w-full" />
          </UFormField>
          <UFormField :label="t('Icono')" :hint="t('de Lucide')">
            <UInput v-model="draft.icon" :icon="icon" placeholder="i-lucide-percent" class="w-full" />
          </UFormField>
          <UFormField :label="t('Valor')" class="sm:col-span-2">
            <UInput v-model="draft.value" placeholder="{pct(a.estimate.marginal)}" class="w-full font-mono" />
          </UFormField>
          <UFormField :label="t('Detalle')" class="sm:col-span-2">
            <UInput v-model="draft.hint" :placeholder="t('En nómina {pct(a.printed)}')" class="w-full font-mono" />
          </UFormField>
          <UFormField :label="t('Color')" :hint="t('\'success\' verde, \'error\' rojo')" class="sm:col-span-2">
            <UInput v-model="draft.tone" placeholder="{a.estimate.refund >= 0 ? 'success' : 'error'}" class="w-full font-mono" />
          </UFormField>
        </div>

        <UCollapsible>
          <UButton :label="t('Qué puedo usar en las fórmulas')" color="neutral" variant="link" size="sm" trailing-icon="i-lucide-chevron-down" class="px-0" />
          <template #content>
            <div class="mt-2 space-y-1 text-xs text-muted">
              <p><I18nText k="Las fórmulas van entre llaves: {code}."><template #code><code>{eur(a.gross)}</code></template></I18nText></p>
              <p>{{ FIELDS }}</p>
              <p>{{ FUNCTIONS }}</p>
            </div>
          </template>
        </UCollapsible>
      </div>
    </template>

    <template #footer>
      <div class="flex w-full justify-end gap-2">
        <UButton :label="t('Cancelar')" color="neutral" variant="ghost" class="max-sm:flex-1 max-sm:justify-center" :disabled="busy" @click="open = false" />
        <UButton :label="t('Guardar')" icon="i-lucide-check" class="max-sm:flex-1 max-sm:justify-center" :disabled="!ready || busy" @click="save" />
      </div>
    </template>
  </AppSheet>
</template>
