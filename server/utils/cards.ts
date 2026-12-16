import { createError } from 'h3'
import { languageRule, type Lang } from '../../shared/utils/i18n'
import type { UserAi } from './litellm'

// Resumen's top cards (shared/utils/cards.ts) on the server: the account's list on its Parse user (field `cards`;
// none = the defaults), and the AI that writes or changes one card (cardAi), for /api/cards/ai and /api/lite/card.

export async function readCards(userId: string): Promise<Card[] | null> {
  const u = await parseRequest(`/users/${userId}`, { master: true })
  return Array.isArray(u?.cards) ? cleanCards(u.cards) : null
}

/** null puts the defaults back. */
export async function saveCards(userId: string, cards: unknown): Promise<Card[] | null> {
  const next = cards === null ? null : cleanCards(cards)
  await parseRequest(`/users/${userId}`, { method: 'PUT', master: true, body: { cards: next ?? { __op: 'Delete' } } })
  return next
}

/** The card writer's instructions (system prompt). */
export const CARD_PROMPT = `Diseñas tarjetas de resumen para el panel de FinBites, una app de nóminas españolas. Una tarjeta muestra una cifra clave: label (título corto), value (la cifra), hint (una línea de contexto), icon y tone.
label, value, hint y tone son textos con fórmulas entre llaves, p. ej. "Tipo medio {pct(a.withheld / a.estimate.base * 100)}". Se recalculan con los datos del año que se esté viendo: nunca copies cifras, calcúlalas desde los datos.

LENGUAJE DE LAS FÓRMULAS (no es JavaScript): números, textos entre comillas simples, + - * / %, == != > < >= <=, && || !, cond ? sí : no, paréntesis y solo estas funciones:
eur(x) importe en euros · pct(x) porcentaje de un valor ya en % (27.5 → "27,50 %") · num(x, decimales) · signed(x, decimales) con signo ("+5,2") · change(ahora, antes) cambio en % · abs, min, max, round(x, decimales).
Nada más: sin corchetes, métodos, funciones flecha ni plantillas \`…\`. Solo los campos que aparecen en DATOS; un campo que no existe es un error.

DATOS (JSON del año que se ve):
- year: el año.
- a: resumen de ese año. gross bruto; net líquido; withheld IRPF retenido; ss Seguridad Social del trabajador; salary bruto salarial dinerario; earned atribuido al año; count nóminas; cats reparto del bruto (net, tax IRPF, ss, espp, cps anticipos, kind especie, benefit otros); rate = IRPF retenido / bruto en %; printed = % de retención IRPF de las nóminas, ponderado por su bruto (el tipo que se le ha aplicado en el año); last = la última nómina del año (last.rate = % de retención de esa nómina, el que se le aplica ahora); estimate = estimación de la renta (base liquidable, tax cuota, refund > 0 a devolver y < 0 a pagar, marginal = tramo marginal en %, effective = tipo efectivo en %); taxIn = lo que entra en el cálculo.
- p: el mismo resumen del año anterior; puede no existir: usa p ? … : '…'.
- c: cambio de ese año sobre los mismos meses del anterior (gross, net, tax, ss, espp, rsu, bonus en %; rate y printed en puntos); puede no existir.
- s: sus acciones de la empresa de ese año (Resumen › Tus acciones), con el descuento de su plan ESPP (discount, en %). espp = euros de la nómina para comprar acciones ESPP (lo pagado, igual que a.cats.espp); esppMarket = lo que valían a precio de mercado al comprarlas (espp / (1 − discount / 100)); rsu = acciones recibidas (bruto); shares, value (valor hoy), gain y pct (ganancia en euros y en %) al precio de hoy, null sin ticker (eur() y pct() muestran «—»). El valor de las ESPP es esppMarket o value, no espp.
"El año pasado", "el ejercicio pasado" o "el último ejercicio" es p, salvo que el resumen del año que se ve sea lo que pide. Pon el año en el título con {a.year} o {p.year} cuando ayude.

tone: "{cond ? 'success' : 'error'}" colorea la cifra de verde o de rojo; "" sin color.
icon: un icono de Lucide, "i-lucide-" + nombre (banknote, wallet, receipt, percent, landmark, scale, trending-up, trending-down, piggy-bank, calendar, chart-line, gauge…).
value corto (una cifra o dos con " vs "); hint de una línea.

Responde SOLO con un objeto JSON, sin markdown. Ejemplo:
{"label":"Renta {a.year}","icon":"i-lucide-landmark","value":"{eur(abs(a.estimate.refund))}","hint":"{a.estimate.refund >= 0 ? 'A devolver' : 'A pagar'} · tramo marginal {pct(a.estimate.marginal)}","tone":"{a.estimate.refund >= 0 ? 'success' : 'error'}"}`

/** The card writer's user message: the year's data (cardData), the card being changed if any, and the request. */
export const cardRequest = (data: object, prompt: string, current?: Card) =>
  `DATOS:\n${JSON.stringify(data)}\n\n${current ? `TARJETA ACTUAL:\n${JSON.stringify(current)}\n\nCAMBIO QUE PIDE` : 'TARJETA QUE PIDE'}: ${prompt}`
/** The card writer's second go, when a formula of its card fails on the data. */
export const CARD_RETRY = (error: string) => `Esa tarjeta falla: ${error}. Corrígela y responde solo con el JSON.`

/**
 * One card from `body.prompt` (with `body.card`, a change to that card) on `body.year`'s data. The card is tried on
 * that data, and the model gets one more go with the error when a formula fails. `memories`: for the ESPP discount
 * in `s`; the share's price isn't looked up here, so `s.value` and the like are NaN (null to the model) until the page
 * works the card out with it.
 */
export async function cardAi(ps: Payslip[], profiles: TaxProfile[], body: { prompt?: unknown, card?: unknown, year?: unknown, model?: string }, ai?: UserAi, memories: Memory[] = [], lang: Lang = 'es'): Promise<Card> {
  const data = cardData(ps, profiles, Math.trunc(Number(body?.year)), memoryValue(memories, 'esppDiscount'))
  if (!data.a) throw createError({ statusCode: 400, statusMessage: `No hay nóminas de ${data.year}` })
  const prompt = String(body?.prompt ?? '').trim().slice(0, 1000)
  if (!prompt) throw createError({ statusCode: 400, statusMessage: 'Describe la tarjeta' })
  const current = body?.card ? cleanCards([body.card])[0] : undefined

  const messages: ChatMessage[] = [{ role: 'system', content: CARD_PROMPT + languageRule(lang) }, { role: 'user', content: cardRequest(data, prompt, current) }]
  for (let attempt = 0; ; attempt++) {
    const { text } = await llmChat(messages, { model: body?.model, ai, maxTokens: 8000 })
    let error = ''
    try {
      const card = cleanCards([{ ...JSON.parse(text.slice(text.indexOf('{'), text.lastIndexOf('}') + 1)), id: current?.id }])[0]
      if (!card) throw new Error('le faltan label o value')
      for (const t of [card.label, card.value, card.hint, card.tone]) fill(t, data)
      return card
    } catch (e: any) {
      error = e?.message || String(e)
    }
    if (attempt) throw createError({ statusCode: 502, statusMessage: `La IA no devolvió una tarjeta válida (${error}): prueba otra vez o con otro modelo` })
    messages.push({ role: 'assistant', content: text }, { role: 'user', content: CARD_RETRY(error) })
  }
}
