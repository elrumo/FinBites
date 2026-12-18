<script setup lang="ts">
import type { Step } from '~/composables/useLlmStream'

// Above an answer, so it can be checked: the data the assistant was given (the payslips, the company's price), its
// reasoning when the model sends it, and each tool call with what it asked, what came back and from where.
defineProps<{ steps: Step[], thinking?: boolean }>()

type ToolStep = Extract<Step, { type: 'tool' }>
const { t, dateLocale } = useI18n()
const money = (v: number, currency = 'EUR') => Number.isFinite(v) ? v.toLocaleString('es-ES', { style: 'currency', currency, maximumFractionDigits: 4 }) : '—'
const when = (iso?: string) => iso ? new Date(iso).toLocaleString(dateLocale, { dateStyle: 'short', timeStyle: 'short' }) : '—'
const show = (v: unknown) => typeof v === 'object' && v !== null ? JSON.stringify(v) : String(v)
const ICONS: Record<string, string> = { cotizacion: 'i-lucide-chart-line', buscar_valor: 'i-lucide-search', guardar_renta: 'i-lucide-save', normativa_renta: 'i-lucide-scale', guardar_memoria: 'i-lucide-brain', accounts: 'i-lucide-landmark', transactions: 'i-lucide-receipt', analysis: 'i-lucide-chart-pie', recurring: 'i-lucide-repeat', investments: 'i-lucide-trending-up' }
const CLOSES: Record<string, string> = { '1d': '{n} cierres diarios', '1wk': '{n} cierres semanales', '1mo': '{n} cierres mensuales' }
const day = (d?: string) => d ? new Date(d).toLocaleDateString(dateLocale) : '—'

function title({ name, args: a }: ToolStep) {
  const pair = /^([A-Z]{3})([A-Z]{3})=X$/.exec(String(a.simbolo || '').toUpperCase()) // USDEUR=X: 1 USD in EUR
  if (name === 'cotizacion') return pair ? t('Tipo de cambio {from} → {to}', { from: pair[1]!, to: pair[2]! }) : t('Cotización de {symbol}', { symbol: String(a.simbolo) })
  if (name === 'buscar_valor') return t('Búsqueda de «{text}»', { text: String(a.texto) })
  if (name === 'guardar_renta') return t('Datos de tu renta {year}', { year: a.ejercicio ?? '' })
  if (name === 'normativa_renta') return t('Normativa IRPF {year}', { year: a.ejercicio ?? '' })
  if (name === 'guardar_memoria') return a.borrar ? t('Olvidar un dato') : t('Recordar «{text}»', { text: String(a.texto || a.valor) })
  // The account tools (server/utils/mcp.ts accountTools).
  if (name === 'transactions') return a.q ? `${t('Movimientos')} «${a.q}»` : t('Movimientos')
  if (name === 'analysis') return a.period ? `${t('Análisis')} · ${a.period}` : t('Análisis')
  if (name === 'accounts') return t('Cuentas')
  if (name === 'recurring') return t('Pagos recurrentes y suscripciones')
  if (name === 'investments') return t('Inversiones')
  return name
}

function suffix({ name, result: r }: ToolStep) {
  if (r === undefined) return ''
  if (r?.error) return r.error
  if (name === 'cotizacion') return `${money(r.price, r.currency)} · ${r.fuente}`
  if (name === 'buscar_valor') return t('{n} resultados · {source}', { n: r.resultados?.length ?? 0, source: r.fuente })
  if (name === 'guardar_renta') return t('guardados')
  if (name === 'guardar_memoria') return r.borrado ? t('quitado de tu memoria') : t('guardado en tu memoria')
  if (name === 'normativa_renta') return t('{n} fuentes oficiales · comprobadas el {date}', { n: r.fuentes?.length ?? 0, date: day(r.comprobada) })
  if (name === 'transactions') return t('{n} movimientos', { n: r.total ?? 0 })
  return ''
}

/** What it asked for, then what came back, as label/value rows. */
function rows({ name, args, result: r }: ToolStep): [string, string][] {
  const asked: [string, string] = [t('Consulta'), Object.entries(args).map(([k, v]) => `${k}: ${show(v)}`).join(' · ') || '—']
  if (r === undefined) return [asked]
  if (r?.error) return [asked, [t('Error'), r.error]]
  if (name === 'cotizacion') {
    const closes = Array.isArray(r.points) ? r.points.length : Number.parseInt(r.points) || 0
    return [
      asked,
      [t('Valor|bolsa'), `${r.name} (${r.symbol})${r.exchange ? ` · ${r.exchange}` : ''}`],
      [t('Precio'), money(r.price, r.currency)],
      ...(r.currency !== 'EUR' ? [[t('En euros'), `${money(r.eur)} · 1 ${r.currency} = ${money(r.rate)}`] as [string, string]] : []),
      [t('Dato de'), when(r.time)],
      ...(closes ? [[t('Histórico'), `${r.desde} – ${r.hasta} · ${t(CLOSES[r.interval] || '{n} cierres ({interval})', { n: closes, interval: r.interval })}`] as [string, string]] : [])
    ]
  }
  if (name === 'normativa_renta') return [asked, [t('Normativa de'), `${r.normativa_de} · ${r.ambito}`], [t('Comprobada'), day(r.comprobada)]]
  if (name === 'buscar_valor') return [asked, ...(r.resultados || []).map((x: any) => [x.symbol, [x.name, x.exchange, x.type].filter(Boolean).join(' · ')] as [string, string])]
  return [asked, [t('Resultado'), show(r)]]
}
</script>

<template>
  <div v-if="steps.length" class="mb-3 space-y-1.5">
    <template v-for="(s, i) in steps" :key="i">
      <UChatTool
        v-if="s.type === 'context'"
        icon="i-lucide-files"
        :text="s.company ? t('Tus {n} nóminas y la cotización de {symbol}', { n: s.payslips.length, symbol: s.company.symbol }) : t('Tus {n} nóminas', { n: s.payslips.length })"
        :suffix="s.payslips.length ? `${s.payslips[0]!.label} – ${s.payslips.at(-1)!.label}` : ''"
        :ui="{ body: 'whitespace-normal' }"
      >
        <p class="text-xs">{{ t('Recibe los datos extraídos de todas tus nóminas, no relee los PDF. Cada una abre con su PDF:') }}</p>
        <ul class="mt-1 text-xs columns-2 sm:columns-3">
          <li v-for="p in s.payslips" :key="p.id" class="truncate">
            <ULink :to="{ path: '/nominas', query: { id: p.id } }" class="hover:underline">{{ p.label }}</ULink>
            <span v-if="p.file" class="text-dimmed"> · {{ p.file }}</span>
          </li>
        </ul>
        <p v-if="s.company" class="mt-2 text-xs private">
          {{ s.company.name }} ({{ s.company.symbol }}): {{ money(s.company.price, s.company.currency) }} = {{ money(s.company.eur) }} · {{ when(s.company.time) }} ·
          <ULink :to="`https://finance.yahoo.com/quote/${encodeURIComponent(s.company.symbol)}`" target="_blank" class="underline">Yahoo Finance</ULink>
        </p>
      </UChatTool>

      <UChatReasoning v-else-if="s.type === 'reasoning'" :text="s.text" :streaming="thinking && i === steps.length - 1" :ui="{ body: 'private' }" />

      <UChatTool
        v-else
        :text="title(s)"
        :suffix="suffix(s)"
        :icon="ICONS[s.name] || 'i-lucide-wrench'"
        :loading="s.result === undefined"
        :streaming="s.result === undefined"
        :error="Boolean(s.result?.error)"
        :ui="{ body: 'whitespace-normal', suffix: 'private' }"
      >
        <dl class="grid grid-cols-[auto_1fr] gap-x-3 gap-y-0.5 text-xs">
          <template v-for="[k, v] in rows(s)" :key="k">
            <dt class="text-muted">{{ k }}</dt>
            <dd class="private break-words">{{ v }}</dd>
          </template>
        </dl>
        <ul v-if="s.name === 'normativa_renta' && Array.isArray(s.result?.fuentes)" class="mt-1 space-y-0.5 text-xs">
          <li v-for="f in s.result.fuentes" :key="f.id">
            <ULink :to="f.url" target="_blank" class="inline-flex items-center gap-1 underline">
              {{ f.title }}<UIcon name="i-lucide-external-link" class="size-3" aria-hidden="true" />
            </ULink>
            <span class="text-dimmed"> · {{ f.publisher }} · {{ t('actualizada {date}', { date: t(f.updated) }) }}</span>
          </li>
        </ul>
        <ULink v-if="s.name === 'guardar_memoria' && s.result && !s.result.error" to="/#memoria" class="mt-1 inline-flex items-center gap-1 text-xs underline">
          {{ t('Ver y cambiar tu memoria') }}
        </ULink>
        <ULink v-if="s.result?.url" :to="s.result.url" target="_blank" class="mt-1 inline-flex items-center gap-1 text-xs underline">
          {{ t('Ver en {source}', { source: s.result.fuente }) }}<UIcon name="i-lucide-external-link" class="size-3" aria-hidden="true" />
        </ULink>
      </UChatTool>
    </template>
  </div>
</template>
