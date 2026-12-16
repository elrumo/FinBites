import { createError, getCookie, type H3Event } from 'h3'

// Ask about payslips: every payslip and yearly summary goes into the system prompt, the answer streams back (SSE).
// Used by /api/ask (an account's payslips) and /api/lite/ask (the ones the browser sends). With the company's
// ticker (the `ticker` cookie, set in Resumen › Tus acciones) its ESPP and RSU lots go in too, valued today, and
// the model can look up live and past prices and exchange rates itself (marketTools). The renta profiles go in too
// (rentaPrompt): the assistant asks what the return needs and keeps it with guardar_renta, which `renta.save` stores
// (an account's, in Parse) and a `renta` event tells the page (lite: the browser stores it). The memories go in too
// (memoryPrompt): it keeps what it learns with guardar_memoria, and a `memories` event sends the page the new list.
const MAX_MESSAGES = 20
const MAX_CHARS = 8000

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
Se ejecuta aislado y sin red: solo Vue (el global Vue; sin <script setup>, sin importar otros paquetes, sin Tailwind ni Nuxt UI), con su propio HTML y CSS. props.data = { payslips, years }: las NÓMINAS y los RESÚMENES ANUALES de abajo, siempre al día, así que calcula a partir de ellos en vez de copiar cifras. Cotizaciones: await quote('SÍMBOLO') → { symbol, name, currency, price, eur, time, points: [{ date, close, eur }] mensuales }. Colores en variables CSS: --text, --muted, --border, --bg-elevated, --primary, --chart-1 … --chart-6. Euros con toLocaleString('es-ES', { style: 'currency', currency: 'EUR' }).`

// What a dashboard (pages/tableros.vue) asks for: widgets as `## Título` sections (shared/utils/dashboards.ts toWidgets).
export const ASK_MODES: Record<string, string> = {
  dashboard: 'TABLERO: esta petición crea un tablero entero. Responde SOLO con sus widgets, sin introducción ni cierre: entre 4 y 8, cada uno empieza con una línea "## Título" y sigue con su contenido: una cifra clave en negrita con una línea de contexto, una tabla corta, un gráfico chart o un componente vue. Breve: es un tablero, no un informe.',
  widget: 'WIDGET: esta petición crea un solo widget de un tablero. Responde SOLO con él, sin introducción ni cierre: una línea "## Título" y su contenido (una cifra clave en negrita con una línea de contexto, una tabla corta, un gráfico chart o un componente vue). Breve.'
}

/**
 * The assistant's instructions (system prompt): every payslip and yearly summary (with the renta estimate), the
 * company's shares when there's a ticker, the memories, the renta profiles and, for a dashboard, the shape of its answer.
 * ponytail: whole history in the prompt (~1k tokens per payslip); switch to tools/retrieval past a few hundred payslips.
 */
export function askSystem(o: { who: string, payslips: Payslip[], company?: Quote, profiles: TaxProfile[], memories?: Memory[], mode?: unknown, today?: Date }) {
  const { who, payslips, company, memories = [], today = new Date() } = o
  const summaries = askSummaries(payslips, o.profiles)
  const discount = memoryValue(memories, 'esppDiscount')
  const owned = lots(payslips, company, discount)
  const mode = typeof o.mode === 'string' && Object.hasOwn(ASK_MODES, o.mode) ? `\n\n${ASK_MODES[o.mode]}` : ''
  return `Eres el asistente financiero de ${who} en financeBites. Respondes en el idioma de la pregunta, con precisión y brevedad, usando markdown (tablas cuando ayuden). Importes en euros con formato español.
Usa solo estos datos y los de tus herramientas; si algo no está en ellos, dilo. Calcula con cuidado y muestra la operación cuando hagas cuentas. No eres asesor fiscal: las estimaciones de IRPF son orientativas.
Hoy es ${today.toISOString().slice(0, 10)}.

${ASK_DRAW_PROMPT}

Campos de cada nómina: items = [concepto, devengo, deducción, tipo] (tipo de un devengo: fixed fijo, variable, prior variable de un año anterior, arrears atrasos, kind especie, shares acciones recibidas (RSU), allowance dietas y no salariales, tax IRPF no repercutido, other; de una deducción: tax IRPF, ss Seguridad Social, shares compra de acciones (ESPP), advance anticipos, kind especie, other); gross = bruto devengado; ded = deducciones; net = líquido; rate = % retención IRPF; ssacc/taxbaseacc/taxacc = acumulados del año (cotización trabajador, base IRPF, retención IRPF); employer = cotizaciones de la empresa (informativas); pensionMonthly = aportación de la empresa al plan de pensiones.
Resúmenes anuales: salary = bruto salarial dinerario; earned = atribuido al año trabajado (incentivos cobrados el año siguiente incluidos); cats = reparto del bruto (net líquido, tax IRPF, ss Seguridad Social, espp, cps anticipos, kind especie, benefit otros); estimate = estimación de la renta (refund > 0 a devolver, < 0 a pagar).

RESÚMENES ANUALES:
${JSON.stringify(summaries)}

NÓMINAS:
${JSON.stringify(payslips.map(({ id, hasPdf, createdAt, fileName, ...p }) => ({ ...p, items: p.items.map(x => [x[0], x[1], x[2], tagOf(x)]) })))}

DATOS DE MERCADO: con las herramientas buscar_valor y cotizacion consultas precios en tiempo real e históricos de acciones, índices y tipos de cambio (USDEUR=X, EURUSD=X). Úsalas siempre que pregunten por cotizaciones, el valor de unas acciones o el cambio entre monedas, y di la fecha y hora del dato; nunca inventes un precio.
${company ? `ACCIONES DE LA EMPRESA (${company.symbol}, ${company.name}): hoy ${company.price} ${company.currency} = ${company.eur.toFixed(2)} € (1 ${company.currency} = ${company.rate.toFixed(4)} €, ${company.time}).
Lotes de las nóminas: espp = comprado con deducciones de la nómina, rsu = recibido en especie (bruto). cost = euros de la nómina; price = cierre del mes de la nómina (close en ${company.currency}, eur en euros al cambio de ese día); ${discount ? `shares = cost / (price.eur × (100 − ${discount}) / 100) en las espp, con el descuento del plan ESPP de su memoria (${discount} %), y cost / price.eur en las rsu` : 'shares = cost / price.eur'}; value = shares × precio de hoy en euros. Aproximación: sin ${discount ? '' : 'el descuento del plan ESPP (pregúntaselo si habla de sus acciones ESPP y guárdalo con guardar_memoria, clave esppDiscount) ni '}la fecha exacta de compra.
${JSON.stringify(owned)}
Total: ${JSON.stringify(holding(owned))}` : 'El ticker de la empresa no está configurado: para valorar sus acciones ESPP o RSU, pídele que lo escriba en Resumen › Tus acciones, o búscalo con buscar_valor si te dice la empresa.'}

${memoryPrompt(memories)}

${rentaPrompt(o.profiles, today)}${mode}`
}

/** The yearly summaries the assistant sees, each with its renta estimate (the profile's items added). */
export function askSummaries(ps: Payslip[], profiles: TaxProfile[]) {
  const years = byYear(ps)
  return [...years].map(([y, list]) => {
    const { last, taxIn, ...a } = annual(y, list, years.get(y + 1))
    return { ...a, estimate: taxcalc(withProfile(taxIn, profiles.find(p => p.year === y)), lawFor(y)) }
  })
}

type Renta = { profiles: TaxProfile[], save?: (p: TaxProfile) => Promise<unknown> }
/** The memories, and how one change is stored (an account's: changeMemories); without `apply`, the list here only (lite). */
type Memories = { list: Memory[], apply?: (c: MemoryChange) => Promise<Memory[]> }

export function askStream(event: H3Event, who: string, ps: Payslip[], body: { messages?: unknown, model?: string, mode?: string, ticker?: unknown }, ai?: UserAi, renta: Renta = { profiles: [] }, memories: Memories = { list: [] }) {
  const turns = (Array.isArray(body?.messages) ? body.messages.slice(-MAX_MESSAGES) : [])
    .filter((m: any) => (m?.role === 'user' || m?.role === 'assistant') && typeof m.content === 'string')
    .map((m: any) => ({ role: m.role, content: withFiles(m.content.slice(0, MAX_CHARS), m.files) }) as ChatMessage) // attachments: server/utils/chats.ts
  if (turns.at(-1)?.role !== 'user') throw createError({ statusCode: 400, statusMessage: 'Escribe una pregunta' })

  // The web app keeps the ticker in a cookie; the native app sends it with the question.
  const ticker = typeof body?.ticker === 'string' ? body.ticker.slice(0, 20) : getCookie(event, 'ticker')

  return sseStream(event, async (send, signal) => {
    const company = ticker ? await quote(ticker).catch(() => undefined) : undefined
    const system = askSystem({ who, payslips: ps, company, profiles: renta.profiles, memories: memories.list, mode: body?.mode })
    let kept = memories.list
    const remember = memoryTool(async (c) => {
      kept = memories.apply ? await memories.apply(c) : mergeMemory(kept, c)
      send('memories', kept)
      return kept
    })

    // Each tool call and the model's reasoning go to the page too, so the chat shows what it looked up and where from.
    // Long lists (a price history) go as their length: the page shows the call, not the data.
    const brief = (v: unknown) => JSON.parse(JSON.stringify(v ?? null, (_, x) => Array.isArray(x) && x.length > 20 ? `${x.length} elementos` : x))
    const onTool = (call: ToolEvent) => send('tool', { ...call, result: call.result === undefined ? undefined : brief(call.result) })
    const onReasoning = (delta: string) => send('reasoning', { delta })
    for await (const delta of llmStream([{ role: 'system', content: system }, ...turns], { model: body.model, signal, ai, tools: [...marketTools, normativaTool, rentaTool(renta.profiles, async (p) => { await renta.save?.(p); send('renta', p) }), remember], onTool, onReasoning })) send('token', { delta })
    send('done', { model: ai ? body.model : resolveModel(body.model) })
  })
}
