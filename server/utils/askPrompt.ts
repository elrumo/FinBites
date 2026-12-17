import { docsPrompt, type WorkDoc } from '../../shared/utils/workdocs'
import { encode } from '@toon-format/toon'
import { annual, byPeriod, byYear, round, tagOf, taxcalc, type Item, type Payslip, type Tag } from '../../shared/utils/payroll'
import { withProfile, type TaxProfile } from '../../shared/utils/renta'
import { lawFor } from '../../shared/utils/rentaLaw'
import { holding, lots, type Lot, type Quote } from '../../shared/utils/shares'
import { memoryValue, type Memory } from '../../shared/utils/memories'
import type { ChatPart } from './litellm'
import { memoryList, memoryRules } from './memories'
import { rentaProfiles, rentaRules } from './renta'

// The assistant's system prompt (ask.ts; the native app ports it: apple/docs/PARITY.md), built to cost few tokens
// and to be cached by the provider:
// - the data is written compactly: each payslip as a few lines with every label next to its value (a concept's type
//   said once, in a legend, instead of on every line), the yearly summaries a field per line with a value per year,
//   and the share lots, a long list of few fields, as a TOON table (toonformat.dev: the field names once, then a
//   row each). All carry the same figures as the JSON did, rounded to the cent (it had 30149.280000000002).
//   Measured with the demo's 23 payslips: 12.8k → 10.7k tokens a question; 69 payslips: 32.9k → 25.6k.
//   ponytail: every payslip in the prompt (~300 tokens each); switch to tools/retrieval past a few hundred.
// - it comes in three parts, from the most to the least stable: instructions and payslips (the same for every
//   question until the payslips change), the memories and renta profiles (they change when guardar_memoria or
//   guardar_renta saves), and today's date, the company's price and the mode (they change by the minute). Providers cache a prompt's longest
//   unchanged beginning, and the first part is marked for that (litellm.ts: Anthropic's cache_control, OpenAI's
//   prompt_cache_key), so a question asked again, and each round of tool calls, pays it at the cached price.

// How the AI draws (app/components/AiMarkdown.vue renders it): ```chart fences (AiChart) and Vue components it writes (AiComponent).
export const ASK_DRAW_PROMPT = `GRÁFICOS: cuando un gráfico explique mejor la respuesta (evolución en el tiempo, comparar años o conceptos, un reparto), dibújalo con un bloque de código chart con JSON, y da también las cifras clave en texto. Por ejemplo:
\`\`\`chart
{"type":"bar","title":"Bruto y neto por año","index":"año","categories":[{"key":"bruto","label":"Bruto"},{"key":"neto","label":"Neto"}],"format":"eur","data":[{"año":"2023","bruto":48355.21,"neto":22443.66},{"año":"2024","bruto":74416.85,"neto":36956.37}]}
\`\`\`
type: bar (comparar periodos o conceptos), line o area (evolución, p. ej. mes a mes), donut (reparto de un total: index = el nombre de cada parte, una sola categoría). format: eur, pct (valores ya en %, p. ej. 21.5) o num. "stacked": true apila las barras. Números sin formato; como mucho 6 categorías. No dibujes un solo dato.

COMPONENTES: si hace falta algo que un gráfico o una tabla no dan (un simulador con controles, una calculadora, una vista a medida), escribe un componente Vue 3 en un bloque de código vue:
\`\`\`vue
<template><div class="w">…</div></template>
<script>
export default {
  props: ['data'],
  setup(props) {
    const { ref, computed } = Vue
    return { … }
  }
}
</script>
<style>.w { color: var(--text) }</style>
\`\`\`
Se ejecuta aislado y sin red: solo Vue (el global Vue; sin <script setup>, sin importar otros paquetes, sin Tailwind ni Nuxt UI), con su propio HTML y CSS. props.data = { payslips, years }, siempre al día, así que calcula a partir de ellos en vez de copiar cifras: payslips = las NÓMINAS de abajo como objetos { year, month, kind, gross, ded, net, rate, ssbase, ssacc, taxbaseacc, taxacc, pensionMonthly, items: [[concepto, devengo, deducción, tipo]], employer: [[concepto, importe]] }; years = los RESÚMENES ANUALES, con los campos de su tabla (cats y estimate como objetos: years[i].estimate.refund); shares = sus acciones con el descuento ESPP de su memoria: { discount (%), lots: [{ year, month, kind, cost (pagado), market (precio de mercado al comprar), shares, value (hoy) }], years: [{ year, espp, esppMarket, rsu, value, gain, pct }] } (value, gain, pct: null sin ticker). Valora las ESPP con market o value, no con lo pagado. Cotizaciones: await quote('SÍMBOLO') → { symbol, name, currency, price, eur, time, points: [{ date, close, eur }] mensuales }. Colores en variables CSS: --text, --muted, --border, --bg-elevated, --primary, --chart-1 … --chart-6. Euros con toLocaleString('es-ES', { style: 'currency', currency: 'EUR' }).`

// What a dashboard (pages/tableros.vue) asks for: widgets as `## Título` sections (shared/utils/dashboards.ts toWidgets).
export const ASK_MODES: Record<string, string> = {
  dashboard: 'TABLERO: esta petición crea un tablero entero. Responde SOLO con sus widgets, sin introducción ni cierre: entre 4 y 8, cada uno empieza con una línea "## Título" y sigue con su contenido: una cifra clave en negrita con una línea de contexto, una tabla corta, un gráfico chart o un componente vue. Breve: es un tablero, no un informe.',
  widget: 'WIDGET: esta petición crea un solo widget de un tablero. Responde SOLO con él, sin introducción ni cierre: una línea "## Título" y su contenido (una cifra clave en negrita con una línea de contexto, una tabla corta, un gráfico chart o un componente vue). Breve.'
}

const FORMAT = `FORMATO DE LOS DATOS: importes en euros, con punto decimal. Una tabla es nombre[N]{campo1,campo2,…}: y sus N filas, con los valores en el orden de los campos.
NÓMINAS: una por bloque. Primera línea: periodo (AAAA-MM) y tipo de nómina; bruto = bruto devengado; deducciones; líquido; IRPF = % de retención; base SS = base de cotización; acumulado del año = cotización del trabajador a la SS, base y retención de IRPF; plan de pensiones de la empresa = su aportación mensual. «+» = devengos y «-» = deducciones, cada concepto con su importe; empresa = cotizaciones de la empresa (informativas: no salen del bruto).
TIPOS DE CONCEPTO: cada concepto con el suyo; uno que cambia en alguna nómina lo lleva allí entre paréntesis. De un devengo: fixed fijo, variable, prior variable de un año anterior, arrears atrasos, kind especie, shares acciones recibidas (RSU), allowance dietas y no salariales, tax IRPF no repercutido, other; de una deducción: tax IRPF, ss Seguridad Social, shares compra de acciones (ESPP), advance anticipos, kind especie, other.
RESÚMENES ANUALES (years): un campo por línea y un valor por año, en el orden de la línea year. salary = bruto salarial dinerario; earned = atribuido al año trabajado (incentivos cobrados el año siguiente incluidos); prior = variable de un año anterior cobrado este año, nextPrior = el de este año cobrado el siguiente; espp, rsu, cps = acciones compradas, acciones recibidas, anticipos; employerSS = cotizaciones de la empresa; pension = aportación anual de la empresa al plan de pensiones; ss y withheld = cotización y retención de IRPF del año; cats.* = reparto del bruto (net líquido, tax IRPF, ss Seguridad Social, espp, cps anticipos, kind especie, benefit otros); estimate.* = estimación de la renta (base y savings = bases general y del ahorro; state y madrid = cuotas; tax = cuota total; refund > 0 a devolver, < 0 a pagar; marginal y effective = tipos en %).`

const MARKET = 'DATOS DE MERCADO: con las herramientas buscar_valor y cotizacion consultas precios en tiempo real e históricos de acciones, índices y tipos de cambio (USDEUR=X, EURUSD=X). Úsalas siempre que pregunten por cotizaciones, el valor de unas acciones o el cambio entre monedas, y di la fecha y hora del dato; nunca inventes un precio.'

const ym = (p: { year: number, month: number }) => `${p.year}-${String(p.month).padStart(2, '0')}`
const eur = (v: number) => String(round(v))
/** Prices: 4 decimals below 10 (pence shares, exchange rates), else cents. */
const price = (v?: number) => v === undefined || !Number.isFinite(v) ? null : Math.abs(v) < 10 ? Math.round(v * 1e4) / 1e4 : round(v)
const rounded = (o: Record<string, unknown>) => Object.fromEntries(Object.entries(o).map(([k, v]) => [k, typeof v === 'number' ? (Number.isFinite(v) ? round(v) : null) : v]))
const flat = (prefix: string, o: Record<string, unknown>) => Object.fromEntries(Object.entries(o).map(([k, v]) => [`${prefix}.${k}`, v]))

/**
 * The payslips, oldest first, as text: `legend` = each concept's type, said once when all its payslips agree (a
 * concept keeps its type month after month); `payslips` = a header line per payslip, then its earnings (+),
 * deductions (-) and the employer's contributions, every label next to its amount.
 */
export function payslipsText(ps: Payslip[]) {
  const sorted = [...ps].sort(byPeriod)
  const sign = (col: 1 | 2) => col === 1 ? '+' : '-'
  const tags = new Map<string, Set<Tag>>()
  for (const p of sorted) for (const x of p.items) for (const col of [1, 2] as const) {
    if (x[col]) tags.set(sign(col) + x[0], (tags.get(sign(col) + x[0]) ?? new Set()).add(tagOf(x)))
  }
  const legend = new Map<Tag, string[]>()
  for (const [concept, ts] of tags) if (ts.size === 1) legend.set([...ts][0]!, [...legend.get([...ts][0]!) ?? [], concept])
  const items = (p: Payslip, col: 1 | 2) => p.items.filter(x => x[col]).map((x: Item) =>
    `${x[0]} ${eur(x[col])}${tags.get(sign(col) + x[0])!.size > 1 ? ` (${tagOf(x)})` : ''}`).join('; ')
  const blocks = sorted.map(p => [
    `${ym(p)}${p.kind ? ` ${p.kind}` : ''}: bruto ${eur(p.gross)}; deducciones ${eur(p.ded)}; líquido ${eur(p.net)}; IRPF ${eur(p.rate)} %; base SS ${eur(p.ssbase)}; `
    + `acumulado del año: SS ${eur(p.ssacc)}, base IRPF ${eur(p.taxbaseacc)}, IRPF ${eur(p.taxacc)}`
    + `${p.pensionMonthly ? `; plan de pensiones de la empresa ${eur(p.pensionMonthly)}/mes` : ''}${p.status === 'review' ? `; REVISAR: ${p.note || 'no cuadra'}` : ''}`,
    ...[1, 2].map(col => items(p, col as 1 | 2)).map((s, i) => s && `${sign(i + 1 as 1 | 2)} ${s}`),
    p.employer.length ? `empresa: ${p.employer.map(([c, v]) => `${c} ${eur(v)}`).join('; ')}` : ''
  ].filter(Boolean).join('\n'))
  return { legend: [...legend].map(([tag, cs]) => `${tag}: ${cs.join('; ')}`).join('\n'), payslips: blocks.join('\n') }
}

/** The yearly summaries the assistant sees, each with its renta estimate (the profile's items added). */
export function askSummaries(ps: Payslip[], profiles: TaxProfile[]) {
  const years = byYear(ps)
  return [...years].map(([y, list]) => {
    const { last, taxIn, ...a } = annual(y, list, years.get(y + 1))
    return { ...a, estimate: taxcalc(withProfile(taxIn, profiles.find(p => p.year === y)), lawFor(y)) }
  })
}

/**
 * The yearly summaries (askSummaries), cats and estimate flattened: one line per field with a value per year. A few
 * years and 34 fields: a row per year would make the model count 30 columns to find estimate.refund; this way every
 * value sits next to its name.
 */
export function yearsTable(ps: Payslip[], profiles: TaxProfile[] = []) {
  const rows = askSummaries(ps, profiles).map(({ cats, estimate, ...a }) => rounded({ ...a, ...flat('cats', cats), ...flat('estimate', estimate) }))
  return Object.keys(rows[0] ?? {}).map(k => `${k}: ${rows.map(r => r[k]).join(' | ')}`).join('\n')
}

/** The company's share lots (shares.ts lots) as a TOON table, the price flattened. */
export function lotsTable(ls: Lot[]) {
  return encode({ lots: ls.map(l => ({
    year: l.year, month: l.month, kind: l.kind, cost: round(l.cost),
    'price.date': l.price?.date ?? null, 'price.close': price(l.price?.close), 'price.eur': price(l.price?.eur),
    shares: Number.isFinite(l.shares) ? Math.round(l.shares * 1e4) / 1e4 : null, value: Number.isFinite(l.value) ? round(l.value) : null
  })) })
}

/**
 * The assistant's instructions (system prompt) as its three parts (see above), the first the one to cache: every
 * payslip and yearly summary (with the renta estimate), then the memories and renta profiles, then today's date, the
 * company's shares when there's a ticker and, for a dashboard, the shape of its answer. Joined with blank lines, it's
 * one text.
 */
export function askSystem(c: { who: string, payslips: Payslip[], company?: Quote, profiles: TaxProfile[], memories?: Memory[], docs?: Pick<WorkDoc, 'kind' | 'name'>[], mode?: unknown, today?: Date }): ChatPart[] {
  const today = c.today ?? new Date()
  const memories = c.memories ?? []
  const { legend, payslips } = payslipsText(c.payslips)
  const stable = `Eres el asistente financiero de ${c.who} en FinBites. Respondes en el idioma de la pregunta, con precisión y brevedad, usando markdown (tablas cuando ayuden). Importes en euros con formato español.
Usa solo estos datos y los de tus herramientas; si algo no está en ellos, dilo. Calcula con cuidado y muestra la operación cuando hagas cuentas. No eres asesor fiscal: las estimaciones de IRPF son orientativas.

${ASK_DRAW_PROMPT}

${FORMAT}

RESÚMENES ANUALES:
${yearsTable(c.payslips, c.profiles)}

TIPOS DE CONCEPTO:
${legend}

NÓMINAS:
${payslips}

${MARKET}

${memoryRules()}

${rentaRules(today)}`

  const { company } = c
  const discount = memoryValue(memories, 'esppDiscount')
  const owned = company ? lots(c.payslips, company, discount) : []
  const shares = company
    ? `ACCIONES DE LA EMPRESA (${company.symbol}, ${company.name}): hoy ${company.price} ${company.currency} = ${company.eur.toFixed(2)} € (1 ${company.currency} = ${company.rate.toFixed(4)} €, ${company.time}).
Lotes de las nóminas: kind espp = comprado con deducciones de la nómina, rsu = recibido en especie (bruto). cost = euros de la nómina; price = cierre del mes de la nómina (close en ${company.currency}, eur en euros al cambio de ese día); ${discount ? `shares = cost / (price.eur × (100 − ${discount}) / 100) en las espp, con el descuento del plan ESPP de su memoria (${discount} %), y cost / price.eur en las rsu` : 'shares = cost / price.eur'}; value = shares × precio de hoy en euros. Aproximación: sin ${discount ? '' : 'el descuento del plan ESPP (pregúntaselo si habla de sus acciones ESPP y guárdalo con guardar_memoria, clave esppDiscount) ni '}la fecha exacta de compra.
${lotsTable(owned)}
Total: ${JSON.stringify(rounded(holding(owned)))}`
    : 'El ticker de la empresa no está configurado: para valorar sus acciones ESPP o RSU, pídele que lo escriba en Resumen › Tus acciones, o búscalo con buscar_valor si te dice la empresa.'
  const mode = typeof c.mode === 'string' && Object.hasOwn(ASK_MODES, c.mode) ? `\n\n${ASK_MODES[c.mode]}` : ''
  const live = `Hoy es ${today.toISOString().slice(0, 10)}.\n${shares}${mode}`

  return [
    { type: 'text', text: stable, cache: true },
    { type: 'text', text: `${memoryList(memories)}\n\n${rentaProfiles(c.profiles)}${c.docs?.length ? `\n\n${docsPrompt(c.docs)}` : ''}` },
    { type: 'text', text: live }
  ]
}
